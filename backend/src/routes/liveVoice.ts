import { Hono } from "hono";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { Prisma, type LiveVoiceRoom } from "@prisma/client";
import { getPrismaClient } from "../services/prisma.js";
import { requireDatabase } from "../services/database.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { access, roomAccess, transaction, sameStart, eligiblePair, VoiceDenied, type Access, type DB } from "../services/liveVoiceAuthorization.js";
import { compactPerson } from "../services/apiAssetURLs.js";
import { liveVoiceAudio } from "../services/liveVoiceAudio.js";
import { ablyChannel, publishAbly } from "../services/ably.js";
import type { AppEnv } from "../types/hono.js";

const router = new Hono<AppEnv>();
router.use("*", async (c, next) => { const unavailable = requireDatabase(c); if (unavailable) return unavailable; await next(); });
router.onError((error, c) => {
  if (error instanceof VoiceDenied) {
    console.info("live_voice", { operation: c.req.method, category: "access_or_limit", status: error.status });
    return c.json({ error: error.message, ...(error.code ? { code: error.code } : {}) }, error.status);
  }
  if (error instanceof Prisma.PrismaClientKnownRequestError && ["P2034", "P2002"].includes(error.code)) {
    console.info("live_voice", { operation: c.req.method, category: "concurrent_change", status: 409 });
    return c.json({ error: "Voice changed. Please retry." }, 409);
  }
  console.error("live_voice", { operation: c.req.method, category: "unexpected" });
  return c.json({ error: "Voice is unavailable." }, 500);
});

const personSelect = { id: true, displayName: true, username: true, avatarUrl: true } as const;
// Voice access never creates or joins LiveGroupParticipant/location consent.
router.get("/contexts/:kind/:id", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const payload = await transaction(async db => {
    const kind = c.req.param("kind"), contextId = c.req.param("id");
    const auth = await access(db, kind, contextId, user.id);
    const room = await db.liveVoiceRoom.upsert({ where: { scopeKey: `${kind}:${contextId}` }, create: { scopeKey: `${kind}:${contextId}`, kind, contextId, expiresAt: new Date(Math.min(auth.expiresAt.getTime(), Date.now() + 8 * 3600_000)) }, update: {} });
    if (room.expiresAt <= new Date()) throw new VoiceDenied(410);
    const leaders = await db.liveVoiceLeader.findMany({ where: { roomId: room.id } });
    const roster = [];
    for (const candidate of auth.participants) {
      if (candidate.userId === user.id || !eligiblePair(auth, user.id, candidate.userId)) continue;
      const person = await db.user.findUnique({ where: { id: candidate.userId }, select: personSelect }); if (!person) continue;
      roster.push({ ...compactPerson(person), role: candidate.role, isLeader: leaders.some(l => l.userId === candidate.userId && sameStart(l.participationStartedAt, candidate.startedAt)) });
    }
    const isHost = auth.hostId === user.id;
    const isLeader = leaders.some(l => l.userId === user.id && sameStart(l.participationStartedAt, auth.startedAt));
    return { id: room.id, kind, state: "ready", coachId: kind === "group" ? auth.hostId : null, role: auth.role, replyTargetId: kind === "group" && !isHost ? auth.hostId : null, expiresAt: room.expiresAt, isHost, canBroadcast: kind === "group" && (isHost || isLeader), participants: roster };
  });
  return c.json(payload);
});
// Recording end is independent of saved activity associations and precise-location opt-in.
router.post("/contexts/group/:id/end", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  await getPrismaClient().activityEventParticipant.updateMany({ where: { activityEventId: c.req.param("id"), userId: user.id, startedAt: { not: null }, voiceEndedAt: null }, data: { voiceEndedAt: new Date() } });
  return c.json({ ok: true });
});
router.put("/:id/leaders/:userId", zValidator("json", z.object({ enabled: z.boolean() })), async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  await transaction(async db => {
    const { room, auth } = await roomAccess(db, c.req.param("id"), user.id);
    if (room.kind !== "group" || auth.hostId !== user.id) throw new VoiceDenied(403);
    const userId = c.req.param("userId");
    if (!c.req.valid("json").enabled) { await db.liveVoiceLeader.deleteMany({ where: { roomId: room.id, userId } }); return; }
    if (!eligiblePair(auth, user.id, userId)) throw new VoiceDenied(403);
    const target = auth.participants.find(p => p.userId === userId)!; if (!target.startedAt) throw new VoiceDenied(403);
    await db.liveVoiceLeader.upsert({ where: { roomId_userId: { roomId: room.id, userId } }, create: { roomId: room.id, userId, participationStartedAt: target.startedAt }, update: { participationStartedAt: target.startedAt } });
  });
  return c.json({ ok: true });
});
const sendSchema = z.object({ clientId: z.string().uuid(), audience: z.enum(["private", "broadcast"]), recipientId: z.string().max(128).optional(), audioBase64: z.string().min(1).max(213_336), durationMs: z.number().int().min(250).max(15_000) });
router.post("/:id/messages", zValidator("json", sendSchema), async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const body = c.req.valid("json");
  const recording = liveVoiceAudio(body.audioBase64, body.durationMs);
  if (!recording) return c.json({ error: "Use an AAC recording of at most 15 seconds and 160 KB." }, 422);
  const result = await transaction(async db => {
    const { room, auth } = await roomAccess(db, c.req.param("id"), user.id);
    const existing = await db.liveVoiceSendCommand.findUnique({ where: { roomId_senderId_clientId: { roomId: room.id, senderId: user.id, clientId: body.clientId } } });
    if (existing && (existing.senderRole !== auth.role || !sameStart(existing.senderStartedAt, auth.startedAt))) throw new VoiceDenied(409, "Voice participation changed.");
    if (existing) return { id: existing.messageId, room, peerId: existing.peerId, completed: { messageIds: existing.completedMessageIds, cheerIds: existing.completedCheerIds } };
    await db.liveVoiceMessage.deleteMany({ where: { expiresAt: { lte: new Date() } } });
    if (await db.liveVoiceMessage.count({ where: { roomId: room.id } }) >= 128 || await db.liveVoiceMessage.count({ where: { roomId: room.id, senderId: user.id, createdAt: { gt: new Date(Date.now() - 60_000) } } }) >= 12) throw new VoiceDenied(429);
    let recipients: { userId: string; startedAt: Date | null; role: string }[] = [];
    if (body.audience === "broadcast") {
      if (room.kind !== "group") throw new VoiceDenied(403);
      const leader = await db.liveVoiceLeader.findUnique({ where: { roomId_userId: { roomId: room.id, userId: user.id } } });
      if (auth.hostId !== user.id && (!leader || !sameStart(leader.participationStartedAt, auth.startedAt))) throw new VoiceDenied(403);
      const cooldown = await db.liveVoiceRoom.updateMany({ where: { id: room.id, OR: [{ lastBroadcastAt: null }, { lastBroadcastAt: { lte: new Date(Date.now() - 15_000) } }] }, data: { lastBroadcastAt: new Date() } });
      if (!cooldown.count) throw new VoiceDenied(429, "Wait before broadcasting again.");
      for (const candidate of auth.participants.slice(0, 256)) if (eligiblePair(auth, user.id, candidate.userId)) recipients.push(candidate);
    } else {
      let recipientId = body.recipientId;
      if (room.kind === "cheer" && auth.hostId !== user.id) recipientId = auth.hostId;
      if (!recipientId || !eligiblePair(auth, user.id, recipientId)) throw new VoiceDenied(403);
      const target = auth.participants.find(p => p.userId === recipientId)!;
      recipients = [target];
    }
    if (!recipients.length) throw new VoiceDenied(409, "No active recipients.");
    const completedThrough = new Date();
    const message = await db.liveVoiceMessage.create({ data: { roomId: room.id, senderId: user.id, senderStartedAt: auth.startedAt, senderRole: auth.role, audience: body.audience, clientId: body.clientId, createdAt: completedThrough, audio: recording.audio, durationMs: recording.durationMs, expiresAt: new Date(Math.min(room.expiresAt.getTime(), Date.now() + 120_000)), receipts: { create: recipients.map(p => ({ userId: p.userId, participationStartedAt: p.startedAt, role: p.role })) } } });
    const peerId = body.audience === "private" ? recipients[0].userId : null;
    const receivedRows = peerId ? await db.liveVoiceReceipt.findMany({ where: { userId: user.id, role: auth.role, participationStartedAt: auth.startedAt, completedAt: null, message: { roomId: room.id, senderId: peerId, expiresAt: { gt: new Date() } } }, include: { message: true } }) : [];
    const received = [];
    for (const row of receivedRows) if (await authorizedMessage(db, room, auth, user.id, row.message, row.participationStartedAt, row.role)) received.push(row);
    const cheers = peerId && room.kind === "cheer" && auth.hostId === user.id ? await db.safetyLiveShareCheer.findMany({ where: { shareId: room.contextId, senderId: peerId, completedAt: null, createdAt: { gt: new Date(Date.now() - 120_000) } }, select: { id: true } }) : [];
    const completed = { messageIds: received.map(row => row.messageId), cheerIds: cheers.map(row => row.id) };
    if (completed.messageIds.length) await db.liveVoiceReceipt.updateMany({ where: { userId: user.id, messageId: { in: completed.messageIds }, completedAt: null }, data: { completedAt: new Date() } });
    if (completed.cheerIds.length) await db.safetyLiveShareCheer.updateMany({ where: { id: { in: completed.cheerIds }, completedAt: null }, data: { completedAt: new Date() } });
    await db.liveVoiceSendCommand.create({ data: { roomId: room.id, senderId: user.id, clientId: body.clientId, senderRole: auth.role, senderStartedAt: auth.startedAt, messageId: message.id, peerId, completedMessageIds: completed.messageIds, completedCheerIds: completed.cheerIds } });
    return { id: message.id, room, peerId, completed };
  });
  // Metadata-only wakeup. Shared publishers can spoof this signal; REST reauthorizes everything.
  void publishAbly(ablyChannel("voice_room", result.room.id), "voice.available", {}).catch(() => console.info("live_voice", { operation: "wakeup", category: "transport" }));
  return c.json({ id: result.id, completed: result.completed, peerId: result.peerId }, 201);
});
async function authorizedMessage(db: DB, room: LiveVoiceRoom, auth: Access, userId: string, message: { senderId: string; senderStartedAt: Date | null; senderRole: string; audience: string }, recipientStartedAt: Date | null, recipientRole: string) {
  if (recipientRole !== auth.role || !sameStart(recipientStartedAt, auth.startedAt) || !eligiblePair(auth, userId, message.senderId)) return false;
  const sender = auth.participants.find(p => p.userId === message.senderId)!;
  if (sender.role !== message.senderRole || !sameStart(sender.startedAt, message.senderStartedAt)) return false;
  if (message.audience === "broadcast" && auth.hostId !== message.senderId) {
    const grant = await db.liveVoiceLeader.findUnique({ where: { roomId_userId: { roomId: room.id, userId: message.senderId } } });
    if (!grant || !sameStart(grant.participationStartedAt, sender.startedAt)) return false;
  }
  return true;
}

router.get("/:id/messages", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  return c.json(await transaction(async db => {
    const { room, auth } = await roomAccess(db, c.req.param("id"), user.id);
    const senderWhere = auth.participants.filter(p => p.userId !== user.id).map(p => ({ senderId: p.userId, senderStartedAt: p.startedAt, senderRole: p.role }));
    const completedReceipts = await db.liveVoiceReceipt.findMany({ where: { userId: user.id, role: auth.role, participationStartedAt: auth.startedAt, completedAt: { not: null }, message: { roomId: room.id, expiresAt: { gt: new Date() }, OR: senderWhere } }, select: { messageId: true } });
    const completedCheers = room.kind === "cheer" && auth.hostId === user.id ? await db.safetyLiveShareCheer.findMany({ where: { shareId: room.contextId, completedAt: { not: null }, createdAt: { gt: new Date(Date.now() - 120_000) } }, select: { id: true } }) : [];
    const rows = await db.liveVoiceMessage.findMany({ where: { roomId: room.id, expiresAt: { gt: new Date() }, OR: senderWhere, receipts: { some: { userId: user.id, role: auth.role, participationStartedAt: auth.startedAt, playedAt: null, completedAt: null } } }, include: { receipts: { where: { userId: user.id } } }, orderBy: { createdAt: "asc" }, take: 128 });
    const messages = [];
    for (const row of rows) {
      if (messages.length === 32) break;
      const receipt = row.receipts[0];
      if (receipt.playedAt || !await authorizedMessage(db, room, auth, user.id, row, receipt.participationStartedAt, receipt.role)) continue;
      const sender = await db.user.findUnique({ where: { id: row.senderId }, select: personSelect }); if (!sender) continue;
      await db.liveVoiceReceipt.update({ where: { messageId_userId: { messageId: row.id, userId: user.id } }, data: { deliveredAt: receipt.deliveredAt ?? new Date() } });
      messages.push({ id: row.id, sender: compactPerson(sender), audience: row.audience, replyToCheerId: row.replyToCheerId, audioBase64: row.audio.toString("base64"), durationMs: row.durationMs, createdAt: row.createdAt, expiresAt: row.expiresAt });
    }
    const sent = await db.liveVoiceMessage.findMany({ where: { roomId: room.id, senderId: user.id, senderRole: auth.role, senderStartedAt: auth.startedAt, expiresAt: { gt: new Date() } }, orderBy: { createdAt: "desc" }, take: 10, include: { receipts: true } });
    return { messages, completed: { messageIds: completedReceipts.map(row => row.messageId), cheerIds: completedCheers.map(row => row.id) }, sent: sent.map(m => ({ id: m.id, audience: m.audience, recipients: m.receipts.filter(r => auth.participants.some(p => p.userId === r.userId && p.role === r.role && sameStart(p.startedAt, r.participationStartedAt))).map(r => ({ deliveredAt: r.deliveredAt, playedAt: r.playedAt })) })) };
  }));
});
router.post("/:id/messages/:messageId/played", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  await transaction(async db => {
    const { room, auth } = await roomAccess(db, c.req.param("id"), user.id);
    const receipt = await db.liveVoiceReceipt.findUnique({ where: { messageId_userId: { messageId: c.req.param("messageId"), userId: user.id } }, include: { message: true } });
    if (!receipt || receipt.message.roomId !== room.id || receipt.message.expiresAt <= new Date() || !receipt.deliveredAt || !await authorizedMessage(db, room, auth, user.id, receipt.message, receipt.participationStartedAt, receipt.role)) throw new VoiceDenied(404);
    await db.liveVoiceReceipt.update({ where: { messageId_userId: { messageId: receipt.messageId, userId: user.id } }, data: { playedAt: receipt.playedAt ?? new Date() } });
  });
  return c.json({ ok: true });
});
export default router;

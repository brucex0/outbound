import { Prisma, type LiveVoiceRoom } from "@prisma/client";
import { getPrismaClient } from "./prisma.js";
import { eventAudience, GroupCoachDenied } from "./groupCoachAuthorization.js";
import { hasActiveCapability } from "./entitlements.js";
export type DB = Prisma.TransactionClient;
export class VoiceDenied extends Error { constructor(public status: 403 | 404 | 409 | 410 | 429 | 402, message = "Voice is unavailable.", public code?: string) { super(message); } }
const blocked = async (db: DB, a: string, b: string) => !!await db.socialBlock.findFirst({ where: { OR: [{ blockerId: a, blockedId: b }, { blockerId: b, blockedId: a }] }, select: { id: true } });
const connected = async (db: DB, a: string, b: string) => !!await db.connection.findFirst({ where: { status: "accepted", OR: [{ requesterId: a, addresseeId: b }, { requesterId: b, addresseeId: a }] }, select: { id: true } });

export async function access(db: DB, kind: string, contextId: string, userId: string) {
  const now = new Date();
  if (kind === "cheer") {
    const share = await db.safetyLiveShare.findUnique({ where: { id: contextId }, include: { recipients: true } });
    if (!share || (share.userId !== userId && !share.recipients.some(r => r.recipientId === userId))) throw new VoiceDenied(404);
    if (share.status !== "active" || share.endedAt || share.expiresAt <= now) throw new VoiceDenied(410);
    if (!share.voiceCheerEnabled || !await hasActiveCapability(db, share.userId, "live_cheer_voice", now)) throw new VoiceDenied(402);
    if (userId !== share.userId && (await blocked(db, share.userId, userId) || !await connected(db, share.userId, userId))) throw new VoiceDenied(404);
    const targets = userId === share.userId ? share.recipients.map(r => r.recipientId) : [share.userId];
    const participants: { userId: string; startedAt: Date | null; role: string }[] = [];
    for (const target of targets) if (!await blocked(db, userId, target) && await connected(db, userId, target)) participants.push({ userId: target, startedAt: null, role: "runner" });
    return { hostId: share.userId, expiresAt: share.expiresAt, startedAt: null as Date | null, role: "runner", participants };
  }
  if (kind !== "group") throw new VoiceDenied(404);
  let audience;
  try { audience = await eventAudience(db, contextId, now); }
  catch (error) { if (error instanceof GroupCoachDenied) throw new VoiceDenied(404); throw error; }
  const { event, activeRunners, eligible, blocked: pairBlocked, coachStartedAt, roster } = audience;
  const isCoach = event.creatorId === userId;
  const self = activeRunners.find(p => p.userId === userId);
  if (!eligible(userId) || !isCoach && !self) throw new VoiceDenied(404);
  if (event.closedAt || event.status === "cancelled" || event.kind === "adhoc" && event.endsAt <= now) throw new VoiceDenied(410);
  if (!await hasActiveCapability(db, event.creatorId, "live_cheer_voice", now)) throw new VoiceDenied(402);
  const starts = roster.flatMap(p => p.startedAt ? [p.startedAt.getTime()] : []);
  if (!starts.length) throw new VoiceDenied(409, "Waiting for active runners.", "voice_waiting");
  const expiresAt = event.kind === "adhoc" ? event.endsAt : new Date(Math.min(...starts) + 8 * 3600_000);
  if (expiresAt <= now) throw new VoiceDenied(410);
  const participants = activeRunners.filter(p => p.userId !== event.creatorId).map(p => ({ userId: p.userId, startedAt: p.startedAt, role: "runner" }));
  if (eligible(event.creatorId)) participants.push({ userId: event.creatorId, startedAt: coachStartedAt, role: "coach" });
  return { hostId: event.creatorId, expiresAt, startedAt: isCoach ? coachStartedAt : self!.startedAt, role: isCoach ? "coach" : "runner", participants: participants.filter(p => !pairBlocked(userId, p.userId)) };

}
export async function roomAccess(db: DB, id: string, userId: string) {
  const room = await db.liveVoiceRoom.findUnique({ where: { id } });
  if (!room) throw new VoiceDenied(404);
  if (room.expiresAt <= new Date()) throw new VoiceDenied(410);
  return { room, auth: await access(db, room.kind, room.contextId, userId) };
}
export const transaction = <T>(fn: (db: DB) => Promise<T>) => getPrismaClient().$transaction(fn, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable, timeout: 15_000 });
export const sameStart = (a: Date | null, b: Date | null) => a?.getTime() === b?.getTime();
export type Access = Awaited<ReturnType<typeof access>>;
export function eligiblePair(auth: Access, a: string, b: string) { return a !== b && auth.participants.some(p => p.userId === b); }

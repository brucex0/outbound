import { Prisma, type LiveVoiceRoom } from "@prisma/client";
import { getPrismaClient } from "./prisma.js";
import { hasActiveCapability } from "./entitlements.js";
export type DB = Prisma.TransactionClient;
export class VoiceDenied extends Error { constructor(public status: 403 | 404 | 409 | 410 | 429 | 402, message = "Voice is unavailable.") { super(message); } }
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
    const originalSenders = userId === share.userId ? await db.safetyLiveShareCheer.findMany({ where: { shareId: share.id }, select: { senderId: true }, distinct: ["senderId"] }) : [];
    const targets = userId === share.userId ? originalSenders.map(s => s.senderId).filter(id => share.recipients.some(r => r.recipientId === id)) : [share.userId];
    const participants: { userId: string; startedAt: Date | null }[] = [];
    for (const target of targets) if (!await blocked(db, userId, target) && await connected(db, userId, target)) participants.push({ userId: target, startedAt: null });
    return { hostId: share.userId, expiresAt: share.expiresAt, startedAt: null as Date | null, participants };
  }
  if (kind !== "group") throw new VoiceDenied(404);
  const event = await db.activityEvent.findUnique({ where: { id: contextId } });
  if (!event) throw new VoiceDenied(404);
  if (event.closedAt || event.status === "cancelled" || (event.kind === "adhoc" && event.endsAt <= now)) throw new VoiceDenied(410);
  const participants = await db.activityEventParticipant.findMany({ where: { activityEventId: contextId, startedAt: { gt: new Date(Date.now() - 8 * 3600_000) }, outcome: null, resolvedAt: null, voiceEndedAt: null, status: { notIn: ["left", "declined", "cancelled"] } } });
  if (event.groupId && !await db.socialGroup.findFirst({ where: { id: event.groupId, lifecycle: { not: "archived" } }, select: { id: true } })) throw new VoiceDenied(403);
  const members = event.groupId ? await db.groupMember.findMany({ where: { groupId: event.groupId, status: "active" }, select: { userId: true } }) : null;
  const memberIds = members?.map(m => m.userId);
  const ids = [...new Set([...participants.map(p => p.userId), event.creatorId, ...(memberIds ?? [])])];
  const blocks = await db.socialBlock.findMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } }, select: { blockerId: true, blockedId: true } });
  const pairBlocked = (a: string, b: string) => blocks.some(v => (v.blockerId === a && v.blockedId === b) || (v.blockerId === b && v.blockedId === a));
  const eligible = participants.filter(p => (!memberIds || memberIds.includes(p.userId)) && !pairBlocked(p.userId, event.creatorId) && (!memberIds || !memberIds.some(id => pairBlocked(p.userId, id))));
  const self = eligible.find(p => p.userId === userId); if (!self) throw new VoiceDenied(403);
  // Same entitlement owner as invited cheering: the event host enables the room.
  if (!await hasActiveCapability(db, event.creatorId, "live_cheer_voice", now)) throw new VoiceDenied(402);
  return { hostId: event.creatorId, expiresAt: event.kind === "adhoc" ? event.endsAt : new Date(Math.min(...eligible.map(p => p.startedAt!.getTime())) + 8 * 3600_000), startedAt: self.startedAt, participants: eligible.filter(p => !pairBlocked(userId, p.userId)) };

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

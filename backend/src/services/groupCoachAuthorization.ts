import { hasActiveCapability } from "./entitlements.js";
import type { Prisma } from "@prisma/client";
import { activityEventCapabilities } from "./activityEvents.js";

export class GroupCoachDenied extends Error {
  constructor(public status: 404 | 410) { super("Coach view is unavailable."); }
}
export const coachWatchExpiry = (event: { kind: string; startsAt: Date; endsAt: Date }) =>
  event.kind === "adhoc" ? event.endsAt : new Date(event.startsAt.getTime() + 8 * 3600_000);

// Membership and blocks are evaluated against current state, independently of GPS consent.
export async function eventAudience(db: Prisma.TransactionClient, eventId: string, now = new Date(), locationUserIds: string[] = []) {
  const event = await db.activityEvent.findUnique({ where: { id: eventId } });
  if (!event) throw new GroupCoachDenied(404);
  const roster = (await db.activityEventParticipant.findMany({ where: { activityEventId: eventId, userId: { not: null } } }))
    .flatMap(participant => participant.userId === null ? [] : [{ ...participant, userId: participant.userId }]);
  const members = event.groupId ? await db.groupMember.findMany({ where: { groupId: event.groupId, status: "active" } }) : null;
  const group = event.groupId ? await db.socialGroup.findUnique({ where: { id: event.groupId }, select: { lifecycle: true } }) : null;
  const ids = [...new Set([event.creatorId, ...roster.map(p => p.userId), ...(members?.map(m => m.userId) ?? []), ...locationUserIds])];
  const blocks = await db.socialBlock.findMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } }, select: { blockerId: true, blockedId: true } });
  const blocked = (a: string, b: string) => blocks.some(v => v.blockerId === a && v.blockedId === b || v.blockerId === b && v.blockedId === a);
  const eligible = (id: string) => (!event.groupId || !!group && group.lifecycle !== "archived" && !!members?.some(m => m.userId === id))
    && !blocked(id, event.creatorId) && !(members?.some(m => blocked(id, m.userId)) ?? false);
  const activeRunners = roster.filter(p => eligible(p.userId) && p.startedAt && p.startedAt.getTime() > now.getTime() - 8 * 3600_000 && !p.outcome && !p.resolvedAt && !p.voiceEndedAt && !["left", "declined", "cancelled"].includes(p.status));
  // Rejoining a group changes this epoch; old coach messages cannot cross that lifecycle.
  const coachStartedAt = new Date(Math.max(event.createdAt.getTime(), members?.find(m => m.userId === event.creatorId)?.joinedAt.getTime() ?? 0));
  return { event, roster, activeRunners, eligible, blocked, coachStartedAt };
}

type EventAudience = Awaited<ReturnType<typeof eventAudience>>;

export async function groupLocationEligibility(db: Prisma.TransactionClient, audience: EventAudience, userIds: string[], now: Date) {
  const { event, roster, eligible } = audience;
  if (event.groupId) return eligible;

  const attendees = new Map(roster.map(person => [person.userId, person.status]));
  const allowed = new Set(roster.filter(person => !["left", "declined", "cancelled"].includes(person.status)).map(person => person.userId));
  allowed.add(event.creatorId);
  const undecided = userIds.filter(id => id !== event.creatorId && !attendees.has(id));
  if (undecided.length) {
    const [invitations, connections] = await Promise.all([
      db.invitation.findMany({ where: { activityEventId: event.id, recipientId: { in: undecided }, status: { in: ["pending", "accepted"] }, expiresAt: { gt: now } }, select: { recipientId: true } }),
      event.visibility === "connections" ? db.connection.findMany({ where: { status: "accepted", OR: [
        { requesterId: event.creatorId, addresseeId: { in: undecided } },
        { addresseeId: event.creatorId, requesterId: { in: undecided } },
      ] }, select: { requesterId: true, addresseeId: true } }) : [],
    ]);
    for (const invitation of invitations) if (invitation.recipientId) allowed.add(invitation.recipientId);
    for (const connection of connections) {
      allowed.add(connection.requesterId === event.creatorId ? connection.addresseeId : connection.requesterId);
    }
  }
  return (id: string) => eligible(id) && allowed.has(id);
}

export function hasGroupLocationConsent(participant: { status: string; locationConsentConfirmed: boolean }) {
  return participant.locationConsentConfirmed && ["active", "stale"].includes(participant.status);
}

export async function coachSnapshot(db: Prisma.TransactionClient, eventId: string, userId: string, now = new Date()) {
  const session = await db.liveGroupSession.findUnique({ where: { activityEventId: eventId }, include: { participants: true } });
  const mapUserIds = session?.participants.map(p => p.userId) ?? [];
  const audience = await eventAudience(db, eventId, now, mapUserIds);
  const { event, roster, eligible, activeRunners } = audience;
  if (event.creatorId !== userId || !eligible(userId)) throw new GroupCoachDenied(404);
  const accessExpiresAt = coachWatchExpiry(event);
  if (event.closedAt || event.status === "cancelled" || accessExpiresAt <= now) throw new GroupCoachDenied(410);
  const mapActive = session?.status === "active" && !session.endedAt && session.expiresAt > now && activityEventCapabilities(event, userId).mapJoin;
  const mayShareLocation = mapActive ? await groupLocationEligibility(db, audience, mapUserIds, now) : () => false;
  const ids = [...new Set([...roster.map(p => p.userId), ...mapUserIds])].filter(eligible);
  const voiceEnabled = await hasActiveCapability(db, event.creatorId, "live_cheer_voice", now);
  const people = await db.user.findMany({ where: { id: { in: ids } }, select: { id: true, displayName: true, username: true } });
  return {
    activityEventId: event.id, title: event.title, sport: event.activityType, status: event.status,
    serverTime: now, accessExpiresAt, sessionId: session?.id ?? null, route: null,
    participants: ids.map(id => {
      const participant = roster.find(p => p.userId === id);
      const sharing = session?.participants.find(p => p.userId === id);
      const finished = !!participant?.outcome || !!participant?.resolvedAt || sharing?.status === "finished";
      const locationActive = !finished && !["left", "declined", "cancelled"].includes(participant?.status ?? "") && !!sharing && hasGroupLocationConsent(sharing) && mayShareLocation(id);
      const person = people.find(p => p.id === id);
      return {
        id: participant?.id ?? sharing!.id, userId: id, displayName: person?.displayName || person?.username || sharing?.displayName || "",
        sharingParticipationId: sharing ? `${sharing.id}:${sharing.joinedAt.toISOString()}` : null,
        locationState: finished ? "finished" : locationActive ? "sharing" : "off",
        voiceState: voiceEnabled && activeRunners.some(p => p.userId === id) ? "available" : "unavailable",
        lastLocationAt: locationActive ? sharing?.lastLocationAt ?? null : null,
        lastLocation: locationActive ? sharing?.lastLocation ?? null : null,
        lastActivitySnapshot: locationActive ? sharing?.lastActivitySnapshot ?? null : null,
      };
    }),
  };
}

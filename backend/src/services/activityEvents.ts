import { createHash, randomBytes } from "node:crypto";
import { Prisma, type ActivityEvent, type ActivityEventParticipant } from "@prisma/client";
import { getPrismaClient } from "./prisma.js";
import { assertNoBlockedGroupMember, blockedPairWhere, GroupDomainError } from "./groups.js";
import { activityEventInviteURL } from "./appInvitationLinks.js";
import { publicWeeklyRun, GuestError } from "./weeklyRunGuests.js";
import { lockedGroup } from "./groupLock.js";
import { acceptRunClaim, isRunClaim, runClaimPreview } from "./runClaim.js";
import { compactPerson } from "./apiAssetURLs.js";
import { attendingStatuses, withdrawEventAttendance } from "./activityEventAttendance.js";

// Event policy is shared by transport and Social adapters. Timing-completed scheduled
// events retain their existing explicit map opt-in; explicit closure never reopens.
export function activityEventCapabilities(event: Pick<ActivityEvent, "kind" | "status" | "closedAt" | "creatorId" | "endsAt">, userId: string) {
  const open = !event.closedAt && event.status !== "cancelled" && (event.kind !== "adhoc" || event.endsAt > new Date());
  const owner = event.creatorId === userId;
  return {
    canInvite: owner && open && (event.kind === "adhoc" || event.status === "scheduled"),
    canClose: owner && open,
    mapJoin: open && ["scheduled", "active", "reconciling", "completed"].includes(event.status),
    directInvite: event.kind === "adhoc",
  };
}

export function hasActivityEventParticipantView({ participant, pendingDirectInvitation, organizer, activeGroupMember }: {
  participant?: Pick<ActivityEventParticipant, "status" | "startedAt"> | null;
  pendingDirectInvitation: boolean;
  organizer: boolean;
  activeGroupMember: boolean;
}) {
  return Boolean(participant?.status === "going" || participant?.startedAt || pendingDirectInvitation || organizer || activeGroupMember);
}

export async function createActivityEvent(data: Prisma.ActivityEventUncheckedCreateInput) {
  return getPrismaClient().activityEvent.create({
    data: { ...data, participants: { create: { userId: data.creatorId, status: "going" } } },
  });
}

export async function ensureAdhocActivityEvent(creatorId: string, _requestedTitle: string, activityType: string) {
  const prisma = getPrismaClient();
  // The unique open slot is the concurrency guard across all server instances.
  const existing = await prisma.activityEvent.findUnique({ where: { activeAdhocCreatorId: creatorId } });
  if (existing && !existing.closedAt && existing.endsAt > new Date()) return { event: existing, created: false };
  if (existing) await closeActivityEvent(existing.id, creatorId);
  const now = new Date();
  try {
    const event = await createActivityEvent({ creatorId, activeAdhocCreatorId: creatorId, kind: "adhoc", title: "Run together",
      activityType, startsAt: now, endsAt: new Date(now.getTime() + 4 * 60 * 60_000),
      visibility: "private", participationMode: "hybrid", status: "active" });
    return { event, created: true };
  } catch (error) {
    if (!(error instanceof Prisma.PrismaClientKnownRequestError) || error.code !== "P2002") throw error;
    return { event: await prisma.activityEvent.findUniqueOrThrow({ where: { activeAdhocCreatorId: creatorId } }), created: false };
  }
}

// One canonical filter serves explicit creation reuse and read-only redisplay.
export function reusableEventInvitationWhere(eventId: string, senderId: string): Prisma.InvitationWhereInput {
  return { activityEventId: eventId, seriesFamilyId: null, senderId, kind: "activityEvent", recipientId: null,
    shareToken: { not: null }, status: "pending", expiresAt: { gt: new Date() } };
}

export async function existingOpenRoomInvitation(userId: string, eventId?: string) {
  const prisma = getPrismaClient();
  const event = await prisma.activityEvent.findUnique({ where: eventId ? { id: eventId } : { activeAdhocCreatorId: userId } });
  if (!event || event.creatorId !== userId) return { status: "not_found" as const };
  if (event.kind !== "adhoc" || !["active", "scheduled"].includes(event.status) || !activityEventCapabilities(event, userId).canInvite) {
    return { status: "unavailable" as const };
  }
  const participant = await prisma.activityEventParticipant.findUnique({ where: { activityEventId_userId: { activityEventId: event.id, userId } } });
  if (!participant || participant.status !== "going" || participant.outcome) return { status: "unavailable" as const };
  const invitation = await prisma.invitation.findFirst({ where: { ...reusableEventInvitationWhere(event.id, userId), activityEvent: {
    creatorId: userId, kind: "adhoc", closedAt: null, status: { in: ["active", "scheduled"] }, endsAt: { gt: new Date() },
    participants: { some: { userId, status: "going", outcome: null } },
  } }, orderBy: { createdAt: "desc" } });
  return { status: "found" as const, activityEventId: event.id,
    invitationURL: invitation?.shareToken ? activityEventInviteURL(invitation.shareToken) : null };
}

export async function createEventInvitation(eventId: string, senderId: string, recipientId?: string, message?: string) {
  const prisma = getPrismaClient();
  return prisma.$transaction(async (tx) => {
    const event = await tx.activityEvent.findUnique({ where: { id: eventId } });
    if (!event || !activityEventCapabilities(event, senderId).canInvite) return null;
    if (recipientId) {
      const blocked = await tx.socialBlock.findFirst({ where: { OR: [
        { blockerId: senderId, blockedId: recipientId }, { blockerId: recipientId, blockedId: senderId },
      ] } });
      const connected = await tx.connection.findFirst({ where: { status: "accepted", OR: [
        { requesterId: senderId, addresseeId: recipientId }, { requesterId: recipientId, addresseeId: senderId },
      ] } });
      const member = event.groupId ? await tx.groupMember.findFirst({ where: { groupId: event.groupId, userId: recipientId, status: "active" } }) : null;
      if (blocked || (!connected && !member)) return null;
    }
    // Acquire the event row lock shared with close/join/transport renewal.
    const gate = await tx.activityEvent.updateMany({ where: { id: eventId, closedAt: null, status: event.status }, data: { updatedAt: new Date() } });
    if (!gate.count) return null;
    if (!recipientId) {
      const existing = await tx.invitation.findFirst({ where: reusableEventInvitationWhere(eventId, senderId), orderBy: { createdAt: "desc" } });
      if (existing?.shareToken) return { ...existing, token: existing.shareToken, url: activityEventInviteURL(existing.shareToken) };
    }
    const token = randomBytes(24).toString("base64url");
    const invitation = await tx.invitation.create({ data: { activityEventId: eventId, senderId, recipientId,
      kind: "activityEvent", tokenHash: createHash("sha256").update(token).digest("hex"),
      // Generic reusable QR tokens alone are retained for stable redisplay.
      shareToken: recipientId ? null : token, expiresAt: new Date(Date.now() + 7 * 86400000) } });
    if (recipientId && message) await tx.socialNotification.create({ data: { recipientId, actorId: senderId, type: "runInvitation", objectId: invitation.id, message } });
    return { ...invitation, token, url: activityEventInviteURL(token) };
  });
}

export async function eligibleEventInvitation(userId: string, lookup: { id: string } | { token: string }, attendanceMode?: string, prisma: Prisma.TransactionClient = getPrismaClient()) {
  const claim = "token" in lookup && isRunClaim(lookup.token);
  const invitation = claim ? await runClaimPreview(prisma, lookup.token) : await prisma.invitation.findFirst({ where: {
    ...("token" in lookup ? { tokenHash: createHash("sha256").update(lookup.token).digest("hex") } : { id: lookup.id, recipientId: userId }),
    kind: "activityEvent", status: { in: ["pending", "accepted"] }, OR: [{ expiresAt: { gt: new Date() } }, { seriesFamilyId: { not: null }, expiresAt: null }],
  }, include: { activityEvent: true } });
  if (invitation?.seriesFamilyId && "token" in lookup) {
    try { invitation.activityEvent = (await publicWeeklyRun(lookup.token)).event; }
    catch (error) { if (error instanceof GuestError) return null; throw error; }
  }
  const event = invitation?.activityEvent;
  if (!invitation || !event || event.closedAt || event.status === "cancelled" || (event.kind === "adhoc" && event.endsAt <= new Date()) || (invitation.recipientId && invitation.recipientId !== userId)) return null;
  if (attendanceMode === "virtual" && event.participationMode !== "hybrid") return null;
  const blocked = await prisma.socialBlock.findFirst({ where: { OR: [
    ...blockedPairWhere(userId, event.creatorId).OR,
    ...blockedPairWhere(userId, invitation.senderId).OR,
  ] } });
  if (blocked) return null;
  if (event.groupId) {
    if (!await prisma.groupMember.findFirst({ where: { groupId: event.groupId, userId, status: "active" } })) return null;
    try { await assertNoBlockedGroupMember(event.groupId, userId, prisma); }
    catch (error) { if (error instanceof GroupDomainError) return null; throw error; }
  }
  return invitation;
}

export function activityEventInvitationReview(userId: string, token: string) {
  return getPrismaClient().$transaction(async (db) => {
    const invitation = await eligibleEventInvitation(userId, { token }, undefined, db);
    const authorized = invitation?.activityEvent;
    if (!invitation || !authorized) return null;
    const targeted = invitation.recipientId === userId;
    const eventEnded = authorized.endsAt <= new Date();
    const participant = targeted || eventEnded ? await db.activityEventParticipant.findUnique({
      where: { activityEventId_userId: { activityEventId: authorized.id, userId } },
      select: { status: true, startedAt: true },
    }) : null;
    if (eventEnded && !participant) return null;

    const canPreviewRoster = targeted && hasActivityEventParticipantView({
      participant: participant?.status === "left" ? null : participant,
      pendingDirectInvitation: invitation.status === "pending",
      organizer: authorized.creatorId === userId,
      // Invitation eligibility already requires active membership for Group events.
      activeGroupMember: authorized.groupId !== null,
    });
    const visibleAttendees: Prisma.ActivityEventParticipantWhereInput = {
      activityEventId: authorized.id,
      status: { in: attendingStatuses },
      OR: [{ userId: null }, { user: {
        socialBlocksCreated: { none: { blockedId: userId } },
        socialBlocksReceived: { none: { blockerId: userId } },
      } }],
    };
    const person = { id: true, username: true, displayName: true, avatarUrl: true } as const;
    const [event, inviter, participantCount, attendees] = await Promise.all([
      db.activityEvent.findUniqueOrThrow({ where: { id: authorized.id }, select: {
        id: true, kind: true, title: true, activityType: true, startsAt: true, endsAt: true, locationName: true, note: true,
        group: { select: { name: true, city: true, lifecycle: true } }, creator: { select: person },
        options: { orderBy: { sortOrder: "asc" }, take: 3, select: {
          label: true, distanceMeters: true, paceMinSeconds: true, paceMaxSeconds: true,
        } },
      } }),
      db.user.findUniqueOrThrow({ where: { id: invitation.senderId }, select: person }),
      db.activityEventParticipant.count({ where: visibleAttendees }),
      canPreviewRoster ? db.activityEventParticipant.findMany({
        where: { ...visibleAttendees, userId: { not: null } },
        orderBy: [{ joinedAt: "asc" }, { userId: "asc" }],
        take: 3,
        select: { user: { select: { displayName: true } } },
      }) : [],
    ]);
    if (event.group?.lifecycle === "archived") return null;
    return { kind: event.kind, scope: invitation.seriesFamilyId ? "series" : "occurrence", review: {
      eventId: event.id,
      title: event.title,
      activityType: event.activityType,
      startsAt: event.startsAt,
      endsAt: event.endsAt,
      expiresAt: new Date(Math.min((invitation.expiresAt ?? event.endsAt).getTime(), event.endsAt.getTime())),
      groupName: event.group?.name ?? null,
      inviter: compactPerson(inviter),
      organizer: event.creator.id === inviter.id ? null : compactPerson(event.creator),
      participantCount,
      rosterPreview: attendees.flatMap(({ user }) => user ? [user.displayName] : []),
      // A reusable QR may be forwarded. Only a targeted invite exposes detailed meetup text and notes.
      meetupName: (targeted ? event.locationName : null) ?? event.group?.city ?? null,
      note: targeted ? event.note : null,
      options: event.options,
    } };
  }, { isolationLevel: Prisma.TransactionIsolationLevel.RepeatableRead });
}

export async function acceptEventInvitation(userId: string, lookup: { id: string } | { token: string }, attendanceMode?: string, expectedEventId?: string, expectedStartsAt?: string) {
  const prisma = getPrismaClient();
  if ("token" in lookup && isRunClaim(lookup.token)) return acceptRunClaim(userId, lookup.token, expectedEventId, expectedStartsAt);
  const invitation = await eligibleEventInvitation(userId, lookup, attendanceMode);
  const event = invitation?.activityEvent;
  if (!invitation || !event || (invitation.seriesFamilyId && (event.id !== expectedEventId || event.startsAt.getTime() !== new Date(expectedStartsAt ?? "").getTime()))) return null;
  return prisma.$transaction(async (tx) => {
    if (invitation.seriesFamilyId) {
      if (!event.groupId) return null;
      await lockedGroup(tx, event.groupId);
      const current = await tx.invitation.findUnique({ where: { id: invitation.id } });
      const member = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId } } });
      const group = await tx.socialGroup.findUnique({ where: { id: event.groupId } });
      const creator = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId: event.creatorId } } });
      if (current?.status !== "pending" || member?.status !== "active" || creator?.status !== "active" || group?.lifecycle !== "active" || group.trustPolicy !== "community" || !["public", "unlisted"].includes(group.visibility) || group.joinPolicy !== "open" || !group.scheduledActivitiesEnabled) return null;
      try { await assertNoBlockedGroupMember(event.groupId, userId, tx); }
      catch (error) { if (error instanceof GroupDomainError) return null; throw error; }
    }
    const gate = await tx.activityEvent.updateMany({ where: { id: event.id, closedAt: null, status: { not: "cancelled" }, ...(invitation.seriesFamilyId ? { startsAt: event.startsAt } : {}), ...(event.kind === "adhoc" ? { endsAt: { gt: new Date() } } : {}) }, data: { updatedAt: new Date() } });
    if (!gate.count) return null;
    const existing = await tx.activityEventParticipant.findUnique({ where: { activityEventId_userId: { activityEventId: event.id, userId } } });
    if (!existing && event.endsAt <= new Date()) return null;
    // A reusable QR never becomes somebody's targeted invitation.
    if (!invitation.shareToken) await tx.invitation.update({ where: { id: invitation.id }, data: { status: "accepted", recipientId: userId } });
    await tx.activityEventParticipant.upsert({
      where: { activityEventId_userId: { activityEventId: event.id, userId } },
      create: { activityEventId: event.id, userId, status: "going", attendanceMode },
      // Acceptance retries preserve recording state and resolved results.
      update: { ...(!existing?.startedAt && !existing?.outcome ? { status: "going" } : {}), ...(attendanceMode ? { attendanceMode, ...(attendanceMode === "virtual" ? { arrivedAt: null, finishedAt: null } : {}) } : {}) },
    });
    return { ...invitation, newlyJoined: !existing || (existing.status === "left" && !existing.startedAt && !existing.outcome) };
  });
}

export async function closeActivityEvent(eventId: string, userId: string) {
  const prisma = getPrismaClient();
  return prisma.$transaction(async (tx) => {
    const event = await tx.activityEvent.findUnique({ where: { id: eventId } });
    if (!event || event.creatorId !== userId) return false;
    const now = event.closedAt ?? new Date();
    await tx.activityEvent.update({ where: { id: eventId }, data: { closedAt: now, activeAdhocCreatorId: null, status: event.status === "cancelled" ? "cancelled" : "reconciling" } });
    await tx.invitation.updateMany({ where: { activityEventId: eventId, seriesFamilyId: null, status: "pending" }, data: { status: "cancelled", expiresAt: now } });
    await tx.liveGroupSession.updateMany({ where: { activityEventId: eventId }, data: { status: "ended", endedAt: now } });
    await tx.liveGroupParticipant.updateMany({ where: { session: { activityEventId: eventId } }, data: {
      status: "left", locationConsentConfirmed: false, leftAt: now, lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull,
    } });
    return true;
  });
}

export async function leaveActivityEvent(eventId: string, userId: string) {
  const prisma = getPrismaClient();
  return prisma.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT "id" FROM "ActivityEvent" WHERE "id" = ${eventId} FOR UPDATE`;
    const now = new Date();
    await withdrawEventAttendance(tx, { activityEventId: eventId, userId }, { voiceEndedAt: now });
    await tx.liveGroupParticipant.updateMany({ where: { userId, session: { activityEventId: eventId } }, data: {
      status: "left", locationConsentConfirmed: false, leftAt: now, lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull,
    } });
  });
}

// Lease expiry closes an adhoc room but never touches personal recordings/results.
export async function closeExpiredAdhocEvents() {
  const expired = await getPrismaClient().activityEvent.findMany({ where: { kind: "adhoc", closedAt: null, endsAt: { lte: new Date() } }, select: { id: true, creatorId: true }, take: 100 });
  for (const event of expired) await closeActivityEvent(event.id, event.creatorId);
}

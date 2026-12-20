import { randomBytes } from "node:crypto";
import { Prisma, type ActivityEvent, type Invitation } from "@prisma/client";
import { activityEventInviteURL } from "./appInvitationLinks.js";
import { getPrismaClient } from "./prisma.js";
import { boardBrowserDigest, boardLink, canOpenBoard, RunBoardError, selectEvent } from "./runBoard.js";
import { guestTokenHash } from "./weeklyRunGuests.js";
import { assertNoBlockedGroupMember, blockedPairWhere, GroupDomainError } from "./groups.js";

type DB = Prisma.TransactionClient;
type Version = { eventId: string; startsAt: string; revision: number };
type ClaimInvite = Invitation & { activityEvent: ActivityEvent };
export const isRunClaim = (token: string) => /^claim_[A-Za-z0-9_-]{43}$/.test(token);
const primary = (activityEventId: string, guestBrowserDigest: string) => ({
  activityEventId, guestBrowserDigest, guestIndex: 0, userId: null, status: "going", guestRunner: { not: Prisma.DbNull },
});

// A claim only authorizes a transfer after authenticated acceptance. It never
// becomes a reusable invitation, a sign-in credential or a bearer for app data.
export async function issueRunClaim(token: string, secret: string, input: Version) {
  const browserDigest = boardBrowserDigest(input.eventId, secret);
  const claim = "claim_" + randomBytes(32).toString("base64url");
  return getPrismaClient().$transaction(async db => {
    const now = new Date();
    const invite = await boardLink(db, token, now);
    const event = invite && await selectEvent(db, invite, now);
    if (!invite || !event || !await canOpenBoard(db, invite, event, now)) throw new RunBoardError(404, "Run unavailable.");
    if (event.id !== input.eventId || event.startsAt.toISOString() !== input.startsAt) throw new RunBoardError(409, "Run changed.");
    const guest = await db.activityEventParticipant.findFirst({ where: primary(event.id, browserDigest), select: { id: true } });
    if (!guest) throw new RunBoardError(403, "Sign up in this browser first.");
    const expiresAt = new Date(Math.min(+now + 600_000, +event.endsAt, +(invite.expiresAt ?? event.endsAt)));
    const result = await db.runBoardSignup.updateMany({
      where: { activityEventId: event.id, browserDigest, revision: input.revision, revokedAt: null },
      data: { claimHash: guestTokenHash(claim), claimInvitationId: invite.id, claimStartsAt: event.startsAt, claimExpiresAt: expiresAt },
    });
    if (result.count !== 1) throw new RunBoardError(409, "Signup changed.");
    return { url: activityEventInviteURL(claim), expiresAt };
  });
}

async function resolveClaim(db: DB, token: string, now: Date) {
  const session = await db.runBoardSignup.findUnique({ where: { claimHash: guestTokenHash(token) } });
  if (!session?.claimInvitationId || session.revokedAt || !session.claimExpiresAt || session.claimExpiresAt <= now) return null;
  const source = await db.invitation.findUnique({ where: { id: session.claimInvitationId }, select: { shareToken: true } });
  const invite = source?.shareToken && await boardLink(db, source.shareToken, now);
  if (!invite || invite.id !== session.claimInvitationId) return null;
  const event = await selectEvent(db, invite, now);
  if (!event || event.id !== session.activityEventId || +event.startsAt !== session.claimStartsAt?.getTime()
    || !await canOpenBoard(db, invite, event, now)) return null;
  const guest = await db.activityEventParticipant.findFirst({ where: primary(event.id, session.browserDigest) });
  if (!guest) return null;
  const invitation: ClaimInvite = { ...invite, seriesFamilyId: null, activityEventId: event.id,
    activityEvent: event, shareToken: null, tokenHash: null, expiresAt: session.claimExpiresAt };
  return { session, invitation, guest };
}

export async function runClaimPreview(db: DB, token: string) {
  return (await resolveClaim(db, token, new Date()))?.invitation ?? null;
}

export async function acceptRunClaim(userId: string, token: string, eventId?: string, startsAt?: string) {
  if (!eventId || !startsAt) return null;
  return getPrismaClient().$transaction(async db => {
    const before = await resolveClaim(db, token, new Date());
    const event = before?.invitation.activityEvent;
    if (!before || !event || event.id !== eventId || +event.startsAt !== Date.parse(startsAt)) return null;
    if (event.groupId) {
      await db.$queryRaw`SELECT "id" FROM "SocialGroup" WHERE "id" = ${event.groupId} FOR UPDATE`;
      await db.$queryRaw`SELECT "id" FROM "GroupMember" WHERE "groupId" = ${event.groupId} AND "userId" IN (${userId}, ${event.creatorId}) FOR SHARE`;
    }
    await db.$queryRaw`SELECT "id" FROM "ActivityEvent" WHERE "id" = ${event.id} FOR UPDATE`;
    await db.$queryRaw`SELECT "id" FROM "Invitation" WHERE "id" = ${before.invitation.id} FOR SHARE`;
    await db.$queryRaw`SELECT "id" FROM "RunBoardSignup" WHERE "id" = ${before.session.id} FOR UPDATE`;
    const now = new Date();
    const current = await resolveClaim(db, token, now);
    if (!current || current.invitation.activityEvent.groupId !== event.groupId ||
        current.invitation.activityEvent.creatorId !== event.creatorId || current.invitation.id !== before.invitation.id) return null;
    const { guest, session, invitation } = current;
    if (await db.socialBlock.findFirst({ where: { OR: [
      ...blockedPairWhere(userId, event.creatorId).OR, ...blockedPairWhere(userId, invitation.senderId).OR,
    ] } })) return null;
    if (event.groupId) {
      if (!await db.groupMember.findFirst({ where: { groupId: event.groupId, userId, status: "active" } })) return null;
      try { await assertNoBlockedGroupMember(event.groupId, userId, db); }
      catch (error) { if (error instanceof GroupDomainError) return null; throw error; }
    }
    const mine = await db.activityEventParticipant.findUnique({
      where: { activityEventId_userId: { activityEventId: event.id, userId } },
    });
    if (mine) {
      // A previous app RSVP or recording owns its row and all workout fields.
      await db.activityEventParticipant.update({ where: { id: mine.id }, data: {
        status: mine.status === "participating" ? mine.status : "going", attendanceMode: "in_person",
        arrivedAt: mine.arrivedAt ?? guest.arrivedAt, finishedAt: mine.finishedAt ?? guest.finishedAt,
      } });
      await db.activityEventParticipant.delete({ where: { id: guest.id } });
    } else {
      await db.activityEventParticipant.update({ where: { id: guest.id }, data: {
        userId, guestBrowserDigest: null, guestIndex: null, guestRunner: Prisma.DbNull,
      } });
    }
    await db.runBoardSignup.update({ where: { id: session.id }, data: {
      revokedAt: now, revision: { increment: 1 }, claimHash: null, claimExpiresAt: null,
      claimInvitationId: null, claimStartsAt: null,
    } });
    return { ...invitation, newlyJoined: false };
  });
}

import { Prisma, type Invitation, type ActivityEventParticipant } from "@prisma/client";
import type { RunBoardRunner, RunBoardState } from "../runBoardPage.js";
import { activityEventInviteURL, runBoardOrigin } from "./appInvitationLinks.js";
import { isRetryableGroupTransaction } from "./groupLock.js";
import { attendanceWindowIsOpen, attendingStatuses, changeEventAttendance, saveEventAttendance, withdrawEventAttendance } from "./activityEventAttendance.js";
import { getPrismaClient } from "./prisma.js";
import {
  GuestError, eligibleGuestEvent, eligibleGuestRun, guestEventCreatorIsActive, guestRunIsOpen,
  guestTokenHash, materializeWeeklyRun, seriesInvitationWhere, weeklyRunOccurrences,
} from "./weeklyRunGuests.js";

type DB = Prisma.TransactionClient;
export type BoardEvent = NonNullable<Awaited<ReturnType<typeof selectEvent>>>;
const maxBrowserSignups = 500;
const emptyCounts: RunBoardState["counts"] = { going: 0, arrived: 0, finished: 0 };

export type RunBoardAction = {
  eventId: string;
  startsAt: string;
  revision: number;
} & (
  { action: "save"; runners: RunBoardRunner[]; share: true } |
  { action: "withdraw" | "arrive" | "undoArrival" | "finish" | "undoFinish" }
);

export type RunBoardErrorStatus = 403 | 404 | 409 | 422 | 429;
export class RunBoardError extends Error {
  constructor(public status: RunBoardErrorStatus, message: string) { super(message); }
}
const unavailable = () => new RunBoardError(404, "This run board is unavailable.");
const stale = () => new RunBoardError(409, "This run board changed. Refresh and try again.");

export function boardBrowserDigest(eventId: string, secret: string) {
  return guestTokenHash(`${eventId}:${secret}`);
}

export async function boardLink(db: DB, token: string, now: Date) {
  if (!/^[A-Za-z0-9_-]{16,128}$/.test(token)) return null;
  return db.invitation.findFirst({ where: {
    kind: "activityEvent", recipientId: null, tokenHash: guestTokenHash(token), shareToken: { not: null },
    OR: [
      { seriesFamilyId: null, activityEventId: { not: null }, status: "pending", expiresAt: { gt: now } },
      seriesInvitationWhere(token, now),
    ],
  } });
}

export async function selectEvent(db: DB, invite: Invitation, now: Date) {
  if (invite.seriesFamilyId) return (await weeklyRunOccurrences(db, invite.seriesFamilyId, now))[0] ?? null;
  if (!invite.activityEventId) return null;
  return db.activityEvent.findUnique({ where: { id: invite.activityEventId }, include: { group: true } });
}

export async function canOpenBoard(db: DB, invite: Invitation, event: BoardEvent, now: Date) {
  return eligibleGuestRun(event) && guestRunIsOpen(event, now)
    && (invite.seriesFamilyId ? eligibleGuestEvent(event) : invite.senderId === event.creatorId)
    && await guestEventCreatorIsActive(db, event);
}

const signupWhere = (eventId: string, browserDigest: string) => ({ activityEventId_browserDigest: { activityEventId: eventId, browserDigest } });
const browserRunners = (eventId: string) => ({
  activityEventId: eventId, status: "going", userId: null, guestBrowserDigest: { not: null }, guestRunner: { not: Prisma.DbNull },
});
const runnerSnapshot = (p: Pick<ActivityEventParticipant, "guestRunner">) => p.guestRunner as RunBoardRunner;
const clearClaim = { claimHash: null, claimExpiresAt: null, claimInvitationId: null, claimStartsAt: null };

async function boardTimeZone(db: DB, event: BoardEvent) {
  const series = event.seriesId ? await db.groupActivitySeries.findUnique({ where: { id: event.seriesId }, select: { timeZone: true } }) : null;
  const creator = !event.groupId ? await db.user.findUnique({ where: { id: event.creatorId }, select: { calendarTimeZone: true } }) : null;
  const timeZone = series?.timeZone || event.group?.timeZone || creator?.calendarTimeZone || "UTC";
  try {
    new Intl.DateTimeFormat("en", { timeZone });
    return timeZone;
  } catch (error) {
    if (!(error instanceof RangeError)) throw error;
    console.warn("[runBoard] invalid run time zone");
    return "UTC";
  }
}

async function boardState(db: DB, token: string, invite: Invitation, event: BoardEvent, digest: string | undefined, now: Date): Promise<RunBoardState> {
  const appUrl = activityEventInviteURL(token);
  const ownSignup = digest ? await db.runBoardSignup.findUnique({ where: signupWhere(event.id, digest) }) : null;
  const ownRunners = ownSignup && !ownSignup.revokedAt ? await db.activityEventParticipant.findMany({
    where: { ...browserRunners(event.id), guestBrowserDigest: ownSignup.browserDigest },
    orderBy: { guestIndex: "asc" },
    select: { id: true, guestRunner: true, guestIndex: true, arrivedAt: true, finishedAt: true },
  }) : [];
  const primary = ownRunners[0]?.guestIndex === 0 ? ownRunners[0] : null;
  const mine = primary ? { runners: ownRunners.map(runnerSnapshot), arrived: !!primary.arrivedAt, finished: !!primary.finishedAt } : null;
  const [aggregate] = await db.$queryRaw<RunBoardState["counts"][]>`
    SELECT COUNT(*)::integer AS going, COUNT("arrivedAt")::integer AS arrived, COUNT("finishedAt")::integer AS finished
    FROM "ActivityEventParticipant" WHERE "activityEventId" = ${event.id} AND "status" IN (${Prisma.join(attendingStatuses)})
  `;
  let roster: RunBoardState["roster"] = null;
  if (primary) {
    const runners = await db.$queryRaw<Pick<ActivityEventParticipant, "id" | "guestRunner" | "arrivedAt" | "finishedAt">[]>`
      SELECT p."id", p."guestRunner", p."arrivedAt", p."finishedAt"
      FROM "ActivityEventParticipant" p
      JOIN "RunBoardSignup" s ON s."activityEventId" = p."activityEventId" AND s."browserDigest" = p."guestBrowserDigest"
      WHERE p."activityEventId" = ${event.id} AND p."userId" IS NULL AND p."status" = 'going' AND p."guestRunner" IS NOT NULL
      ORDER BY s."createdAt", s."id", p."guestIndex"
    `;
    roster = runners.map(p => ({
      ...runnerSnapshot(p),
      self: p.id === primary.id,
      status: p.finishedAt ? "finished" : p.arrivedAt ? "arrived" : "going",
    }));
  }
  const attendanceWindow = attendanceWindowIsOpen(event, now);
  return {
    eventId: event.id, startsAt: event.startsAt.toISOString(), endsAt: event.endsAt.toISOString(), timeZone: await boardTimeZone(db, event),
    title: event.title, groupName: event.group?.name ?? null, city: event.group?.city ?? null, meetup: mine ? event.locationName : null,
    appUrl, boardUrl: new URL(`/rsvp/${encodeURIComponent(token)}`, runBoardOrigin).href,
    emailUrl: invite.seriesFamilyId ? `/runs/${encodeURIComponent(token)}?email=1` : null,
    canArrive: attendanceWindow && mine !== null && !mine.finished,
    canFinish: attendanceWindow && mine?.arrived === true,
    linked: Boolean(ownSignup?.revokedAt),
    remainingCompanions: ownSignup?.revokedAt ? await db.activityEventParticipant.count({
      where: { ...browserRunners(event.id), guestBrowserDigest: ownSignup.browserDigest, guestIndex: { gt: 0 } },
    }) : 0,
    counts: aggregate ?? emptyCounts, roster, mine, revision: ownSignup?.revision ?? 0,
  };
}

export async function readRunBoard(token: string, browserSecret: (eventId: string) => string | undefined) {
  const db = getPrismaClient();
  const read = () => db.$transaction(async tx => {
    const now = new Date();
    const invite = await boardLink(tx, token, now);
    if (!invite) return { state: null };
    const event = await selectEvent(tx, invite, now);
    if (!event) return { state: null, familyId: invite.seriesFamilyId };
    if (!await canOpenBoard(tx, invite, event, now)) return { state: null };
    const secret = browserSecret(event.id);
    return { state: await boardState(tx, token, invite, event, secret ? boardBrowserDigest(event.id, secret) : undefined, now) };
  }, { isolationLevel: Prisma.TransactionIsolationLevel.RepeatableRead });
  const initial = await read();
  if (!initial.familyId) return initial.state;
  try { await materializeWeeklyRun(initial.familyId); }
  catch (error) { if (error instanceof GuestError && error.status === 404) return null; throw error; }
  return (await read()).state;
}

export async function changeRunBoard(token: string, secret: string, action: RunBoardAction) {
  const db = getPrismaClient();
  const initialTime = new Date();
  const initialLink = await boardLink(db, token, initialTime);
  if (!initialLink) throw unavailable();
  const initialEvent = await selectEvent(db, initialLink, initialTime);
  if (!initialEvent || !await canOpenBoard(db, initialLink, initialEvent, initialTime)) throw unavailable();
  if (initialEvent.id !== action.eventId) throw stale();
  const digest = boardBrowserDigest(initialEvent.id, secret);
  try {
    return await db.$transaction(async tx => {
      // Match the existing Group -> event -> invitation lock order. The membership row also
      // locks against creator removal/leave, which may update membership without the Group lock.
      if (initialEvent.groupId) {
        await tx.$queryRaw`SELECT "id" FROM "SocialGroup" WHERE "id" = ${initialEvent.groupId} FOR SHARE`;
        await tx.$queryRaw`SELECT "id" FROM "GroupMember" WHERE "groupId" = ${initialEvent.groupId} AND "userId" = ${initialEvent.creatorId} FOR SHARE`;
      }
      await tx.$queryRaw`SELECT "id" FROM "ActivityEvent" WHERE "id" = ${initialEvent.id} FOR UPDATE`;
      await tx.$queryRaw`SELECT "id" FROM "Invitation" WHERE "id" = ${initialLink.id} FOR SHARE`;
      const now = new Date();
      const invite = await boardLink(tx, token, now);
      if (!invite || invite.id !== initialLink.id) throw unavailable();
      const event = await selectEvent(tx, invite, now);
      if (!event) throw unavailable();
      if (event.id !== initialEvent.id || event.groupId !== initialEvent.groupId || event.creatorId !== initialEvent.creatorId) throw stale();
      if (!await canOpenBoard(tx, invite, event, now)) throw unavailable();
      if (event.startsAt.getTime() !== Date.parse(action.startsAt)) throw stale();
      const where = signupWhere(event.id, digest);
      const existing = await tx.runBoardSignup.findUnique({ where });
      if (action.revision !== (existing?.revision ?? 0)) throw stale();
      if (existing?.revokedAt) {
        // After linking, this browser retains only the ability to remove its own companions.
        if (action.action !== "withdraw") throw stale();
        const removed = await withdrawEventAttendance(tx, {
          ...browserRunners(event.id), guestBrowserDigest: digest, guestIndex: { gt: 0 },
        }, { guest: true });
        if (!removed.count) throw stale();
        await tx.runBoardSignup.update({ where, data: { revision: { increment: 1 } } });
        return boardState(tx, token, invite, event, digest, now);
      }
      const primary = await tx.activityEventParticipant.findFirst({
        where: { ...browserRunners(event.id), guestBrowserDigest: digest, guestIndex: 0 },
      });
      if (action.action === "save") {
        if (!primary && await tx.activityEventParticipant.count({ where: { ...browserRunners(event.id), guestIndex: 0 } }) >= maxBrowserSignups) {
          throw new RunBoardError(429, "This run board is full.");
        }
        for (const [guestIndex, runner] of action.runners.entries()) {
          const identity = { activityEventId: event.id, guestBrowserDigest: digest, guestIndex };
          await saveEventAttendance(tx, { activityEventId_guestBrowserDigest_guestIndex: identity }, identity, "in_person", runner);
        }
        await tx.activityEventParticipant.deleteMany({
          where: { activityEventId: event.id, guestBrowserDigest: digest, userId: null, guestIndex: { gte: action.runners.length } },
        });
      } else {
        if (!primary) throw new RunBoardError(409, "Sign up before changing attendance.");
        if (action.action === "withdraw") {
          await withdrawEventAttendance(tx, { activityEventId: event.id, guestBrowserDigest: digest, userId: null }, { guest: true });
        } else {
          const change = action.action === "arrive" || action.action === "undoArrival"
            ? { arrived: action.action === "arrive" }
            : { finished: action.action === "finish" };
          const result = await changeEventAttendance(tx, event, primary, change, now, true);
          if (result === "unavailable") throw new RunBoardError(409, "Attendance changes are available from 30 minutes before the start until the scheduled end.");
          if (result !== "updated") throw stale();
        }
      }
      await tx.runBoardSignup.upsert({ where,
        create: { activityEventId: event.id, browserDigest: digest, revision: 1 },
        update: { revision: { increment: 1 }, ...clearClaim },
      });
      return boardState(tx, token, invite, event, digest, now);
    });
  } catch (error) {
    if (isRetryableGroupTransaction(error)) throw stale();
    throw error;
  }
}

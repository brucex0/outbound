import { createHash, randomBytes } from "node:crypto";
import { Prisma, type ActivityEvent, type SocialGroup } from "@prisma/client";
import { getPrismaClient } from "./prisma.js";
import { ensureGroupActivityOccurrences } from "./groupActivitySeries.js";
import { activityEventInviteURL, runBoardOrigin } from "./appInvitationLinks.js";
import { lockedGroup } from "./groupLock.js";
import { rsvpIsOpen, saveEventAttendance, withdrawEventAttendance } from "./activityEventAttendance.js";

type DB = Prisma.TransactionClient;
type Event = ActivityEvent & { group: SocialGroup | null };
export class GuestError extends Error {
  constructor(public status: 404 | 409 | 422 | 429 | 503, message: string) { super(message); }
}
export const guestTokenHash = (token: string) => createHash("sha256").update(token).digest("hex");
export const weeklyRunURL = activityEventInviteURL;
const unexpiredSeriesInvitation = (now: Date): Prisma.InvitationWhereInput => ({
  kind: "activityEvent", recipientId: null, activityEventId: null, seriesFamilyId: { not: null }, status: "pending",
  OR: [{ expiresAt: null }, { expiresAt: { gt: now } }],
});
export const seriesInvitationWhere = (token: string, now = new Date()): Prisma.InvitationWhereInput => ({ ...unexpiredSeriesInvitation(now), tokenHash: guestTokenHash(token) });
export async function seriesInvitation(token: string, db: DB = getPrismaClient()) {
  return db.invitation.findFirst({ where: seriesInvitationWhere(token) });
}
function eligibleGuestGroup(group: SocialGroup | null) {
  return Boolean(group && group.trustPolicy === "community" && ["public", "unlisted"].includes(group.visibility)
    && group.joinPolicy === "open" && group.lifecycle === "active" && group.scheduledActivitiesEnabled);
}
export function eligibleGuestRun(event: Event | null): event is Event {
  return Boolean(event && event.kind === "scheduled" && event.activityType === "running" && event.visibility !== "private"
    && (event.groupId ? eligibleGuestGroup(event.group) : !event.seriesFamilyId && event.visibility === "public"));
}
export function eligibleGuestEvent(event: Event | null): event is Event & { group: SocialGroup; groupId: string; seriesFamilyId: string } {
  return eligibleGuestRun(event) && Boolean(event.groupId && event.seriesFamilyId);
}
export function guestRunIsOpen(event: ActivityEvent, now: Date) {
  return rsvpIsOpen(event, now);
}
export async function guestEventCreatorIsActive(db: DB, event: Event) {
  if (!event.groupId) return true;
  const creator = await db.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId: event.creatorId } }, select: { status: true } });
  return creator?.status === "active";
}
async function eligibleEvent(db: DB, id: string) {
  const event = await db.activityEvent.findUnique({ where: { id }, include: { group: true, series: { select: { timeZone: true } } } });
  if (!eligibleGuestEvent(event)) throw new GuestError(404, "Guest RSVPs are unavailable for this run.");
  if (!await guestEventCreatorIsActive(db, event)) throw new GuestError(404, "Guest RSVPs are unavailable for this run.");
  return event;
}
async function managerEvent(db: DB, eventId: string, userId: string) {
  const event = await eligibleEvent(db, eventId);
  const member = await db.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId } } });
  if (member?.status !== "active" || (event.creatorId !== userId && !["owner", "admin"].includes(member.role))) throw new GuestError(404, "Run not found.");
  return event;
}
export async function guestCaptainProjection(eventId: string, userId: string, db: DB = getPrismaClient()) {
  const event = await db.activityEvent.findUnique({ where: { id: eventId }, include: { group: true } });
  if (!eligibleGuestRun(event) || !await guestEventCreatorIsActive(db, event)) return null;
  if (event.groupId) {
    const member = await db.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId } } });
    if (member?.status !== "active" || (event.creatorId !== userId && !["owner", "admin"].includes(member.role))) return null;
  } else if (event.creatorId !== userId) return null;
  const weekly = eligibleGuestEvent(event);
  const now = new Date();
  const seriesEligible = weekly && guestRunIsOpen(event, now);
  const [link, guests] = await Promise.all([
    seriesEligible ? db.invitation.findFirst({ where: { ...unexpiredSeriesInvitation(now), seriesFamilyId: event.seriesFamilyId, shareToken: { not: null } }, orderBy: { createdAt: "desc" } }) : null,
    weekly ? db.weeklyRunGuest.findMany({ where: {
      activityEventId: event.id, participant: { status: "going" },
    }, orderBy: { confirmedAt: "asc" }, select: { id: true, name: true } }) : [],
  ]);
  return { weeklyGuests: seriesEligible || guests.length ? {
    invitationURL: link?.shareToken ? weeklyRunURL(link.shareToken) : null, seriesEligible, guests, guestCount: guests.length,
  } : null };
}

export async function guestCaptainState(eventId: string, userId: string, db: DB = getPrismaClient()) {
  return (await guestCaptainProjection(eventId, userId, db))?.weeklyGuests ?? null;
}
export async function setGuestLink(eventId: string, userId: string, enabled: boolean) {
  const db = getPrismaClient();
  return db.$transaction(async tx => {
    const initial = await managerEvent(tx, eventId, userId);
    await lockedGroup(tx, initial.groupId);
    const event = await managerEvent(tx, eventId, userId);
    if (enabled) {
      const now = new Date();
      if (!guestRunIsOpen(event, now)) throw new GuestError(404, "Guest RSVPs are unavailable for this run.");
      const existing = await tx.invitation.findFirst({ where: { ...unexpiredSeriesInvitation(now), seriesFamilyId: event.seriesFamilyId, shareToken: { not: null } } });
      if (!existing) {
        const token = randomBytes(24).toString("base64url");
        await tx.invitation.create({ data: { senderId: userId, kind: "activityEvent", seriesFamilyId: event.seriesFamilyId, tokenHash: guestTokenHash(token), shareToken: token } });
      }
    } else await tx.invitation.updateMany({ where: { seriesFamilyId: event.seriesFamilyId, recipientId: null, status: "pending" }, data: { status: "cancelled" } });
    guestAnalytics(enabled ? "enabled" : "revoked");
    return await guestCaptainState(eventId, userId, tx) ?? { invitationURL: null, seriesEligible: false, guests: [], guestCount: 0 };
  });
}
export async function materializeWeeklyRun(familyId: string) {
  const series = await getPrismaClient().groupActivitySeries.findFirst({ where: { familyId }, orderBy: { createdAt: "desc" }, include: { group: true } });
  if (!series || !eligibleGuestGroup(series.group)) throw new GuestError(404, "This run is unavailable.");
  // Reuse canonical zone/DST/exception-aware materialization rather than inventing dates.
  await ensureGroupActivityOccurrences(series.creatorId, series.groupId, familyId);
}
export function weeklyRunOccurrences(db: DB, familyId: string, now: Date) {
  return db.activityEvent.findMany({ where: { seriesFamilyId: familyId, endsAt: { gt: now } }, orderBy: [{ startsAt: "asc" }, { id: "asc" }], take: 2, include: { group: true } });
}
export async function publicWeeklyRun(linkId: string, now = new Date()) {
  const db = getPrismaClient();
  const link = await seriesInvitation(linkId, db);
  if (!link) throw new GuestError(404, "This guest RSVP link is unavailable.");
  await materializeWeeklyRun(link.seriesFamilyId!);
  const events = await weeklyRunOccurrences(db, link.seriesFamilyId!, now);
  if (!events[0]) throw new GuestError(404, "There are no upcoming runs on this link.");
  const event = await eligibleEvent(db, events[0].id);
  return { event, next: events[1] ?? null, timeZone: event.series?.timeZone || event.group.timeZone };
}
function assertSignup(event: Event, startsAt: string, now = new Date()) {
  if (!guestRunIsOpen(event, now) || event.startsAt.toISOString() !== startsAt)
    throw new GuestError(409, "This run has changed or is unavailable. Reopen the weekly link to choose the current date.");
}
export async function requestGuestRSVP(linkId: string, eventId: string, startsAt: string, name: string, email: string) {
  const db = getPrismaClient();
  const token = randomBytes(32).toString("hex");
  // Opportunistic retention: requests remove expired verification attempts and old guest records.
  await db.weeklyRunGuestAttempt.deleteMany({ where: { consumedAt: null, expiresAt: { lt: new Date() } } });
  await db.weeklyRunGuest.deleteMany({ where: { activityEvent: { endsAt: { lt: new Date(Date.now() - 30 * 86_400_000) } } } });
  await db.$transaction(async tx => {
    const initial = await eligibleEvent(tx, eventId);
    await lockedGroup(tx, initial.groupId);
    const event = await eligibleEvent(tx, eventId);
    const link = await seriesInvitation(linkId, tx);
    if (!link || event.seriesFamilyId !== link.seriesFamilyId!) throw new GuestError(404, "This guest RSVP link is unavailable.");
    assertSignup(event, startsAt);
    // Persisted, global destination cooldown survives process restarts and replicas.
    await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${`guest-email:${email}`}))`;
    const recent = await tx.weeklyRunGuestAttempt.count({ where: { email, createdAt: { gt: new Date(Date.now() - 3_600_000) } } });
    const cooldown = await tx.weeklyRunGuestAttempt.count({ where: { email, createdAt: { gt: new Date(Date.now() - 60_000) } } });
    const capacity = await tx.activityEventParticipant.count({ where: { activityEventId: eventId, weeklyGuestId: { not: null }, status: "going" } });
    if (recent >= 5 || cooldown || capacity >= 500) throw new GuestError(429, "Please wait before trying again.");
    return tx.weeklyRunGuestAttempt.create({ data: { linkId, activityEventId: eventId, startsAt: event.startsAt, name, email, tokenHash: guestTokenHash(token), expiresAt: new Date(Date.now() + 86_400_000) } });
  });
  // Keep the throttle row even on ambiguous provider failures; a delivered email may still arrive.
  await sendGuestVerification(email, `${runBoardOrigin}/runs/${encodeURIComponent(linkId)}/verify/${token}`);
  guestAnalytics("verification_sent");
}
async function sendGuestVerification(email: string, url: string) {
  const key = process.env.RESEND_API_KEY, from = process.env.GUEST_RSVP_EMAIL_FROM || process.env.FEEDBACK_EMAIL_FROM;
  if (!key || !from) { console.error("[weeklyRunGuests] email configuration unavailable"); throw new GuestError(503, "Email confirmation is temporarily unavailable."); }
  let response: Response;
  try { response = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" }, body: JSON.stringify({ from, to: [email], subject: "Confirm your Plainstride run RSVP", text: `Confirm your RSVP for the date you selected. Open this private link, then choose Confirm RSVP:\n${url}\n\nThis link expires in 24 hours. You do not need an app or a Group membership. If you did not request this, ignore this email.` }) }); }
  catch { console.error("[weeklyRunGuests] email delivery network failure"); throw new GuestError(503, "Could not send confirmation. Please try again."); }
  if (!response.ok) { console.error("[weeklyRunGuests] email delivery failed", { status: response.status }); throw new GuestError(503, "Could not send confirmation. Please try again."); }
}
export async function guestAttempt(token: string, db: DB = getPrismaClient()) {
  if (!/^[a-f0-9]{64}$/.test(token)) throw new GuestError(404, "This private link is unavailable.");
  const attempt = await db.weeklyRunGuestAttempt.findUnique({ where: { tokenHash: guestTokenHash(token) }, include: { activityEvent: { include: { group: true, series: { select: { timeZone: true } } } }, guest: true } });
  if (!attempt || (!attempt.consumedAt && attempt.expiresAt <= new Date()) || (attempt.consumedAt && attempt.activityEvent.endsAt.getTime() + 7 * 86_400_000 <= Date.now())) throw new GuestError(404, "This private link has expired. Request another RSVP from the weekly link.");
  const creator = attempt.activityEvent.groupId ? await db.groupMember.findUnique({ where: { groupId_userId: { groupId: attempt.activityEvent.groupId, userId: attempt.activityEvent.creatorId } }, select: { status: true } }) : null;
  const link = !attempt.consumedAt ? await seriesInvitation(attempt.linkId, db) : null;
  return { ...attempt, disclosureAllowed: eligibleGuestEvent(attempt.activityEvent) && creator?.status === "active", confirmationAllowed: Boolean(link && link.seriesFamilyId! === attempt.activityEvent.seriesFamilyId) };
}
export async function confirmGuest(token: string) {
  return getPrismaClient().$transaction(async tx => {
    const initial = await guestAttempt(token, tx);
    if (!initial.activityEvent.groupId) throw new GuestError(404, "Run unavailable.");
    await lockedGroup(tx, initial.activityEvent.groupId);
    const attempt = await guestAttempt(token, tx);
    if (attempt.consumedAt) return; // Retries never resurrect a withdrawn RSVP.
    const event = await eligibleEvent(tx, attempt.activityEventId);
    const link = await seriesInvitation(attempt.linkId, tx);
    if (!link || link.seriesFamilyId! !== event.seriesFamilyId) throw new GuestError(409, "New guest RSVPs have stopped. This request was not confirmed.");
    assertSignup(event, attempt.startsAt.toISOString());
    const existing = await tx.weeklyRunGuest.findUnique({ where: { activityEventId_email: { activityEventId: event.id, email: attempt.email } } });
    if ((!existing || existing.withdrawnAt) && await tx.activityEventParticipant.count({ where: { activityEventId: event.id, weeklyGuestId: { not: null }, status: "going" } }) >= 500) throw new GuestError(429, "This run is no longer accepting guest RSVPs.");
    const guest = await tx.weeklyRunGuest.upsert({ where: { activityEventId_email: { activityEventId: event.id, email: attempt.email } }, create: { activityEventId: event.id, email: attempt.email, name: attempt.name }, update: { name: attempt.name, withdrawnAt: null, confirmedAt: new Date() } });
    await saveEventAttendance(tx, { weeklyGuestId: guest.id }, { activityEventId: event.id, weeklyGuestId: guest.id }, "in_person");
    await tx.weeklyRunGuestAttempt.update({ where: { id: attempt.id }, data: { consumedAt: new Date(), guestId: guest.id } });
    guestAnalytics("confirmed");
  });
}
export async function withdrawGuest(token: string) {
  await getPrismaClient().$transaction(async tx => {
    const attempt = await guestAttempt(token, tx);
    if (!attempt.consumedAt || !attempt.guestId) throw new GuestError(409, "Confirm this RSVP first.");
    await tx.weeklyRunGuest.update({ where: { id: attempt.guestId }, data: { withdrawnAt: new Date() } });
    await withdrawEventAttendance(tx, { weeklyGuestId: attempt.guestId });
  });
  guestAnalytics("withdrawn");
}
// Bounded lifecycle-only events. Never include guest identity, email, URL or tokens.
export function guestAnalytics(result: string) { console.info("[analytics] weekly_run_guest_rsvp", { result }); }

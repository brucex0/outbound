import { createHash, randomBytes } from "node:crypto";
import { Prisma, type ActivityEvent, type SocialGroup } from "@prisma/client";
import { getPrismaClient } from "./prisma.js";
import { ensureGroupActivityOccurrences } from "./groupActivitySeries.js";
import { activityEventInviteURL } from "./appInvitationLinks.js";
import { lockedGroup } from "./groupLock.js";

type DB = Prisma.TransactionClient;
type Event = ActivityEvent & { group: SocialGroup | null };
export class GuestError extends Error {
  constructor(public status: 404 | 409 | 422 | 429 | 503, message: string) { super(message); }
}
export const guestTokenHash = (token: string) => createHash("sha256").update(token).digest("hex");
export const weeklyRunURL = activityEventInviteURL;
export const seriesInvitationWhere = (token: string): Prisma.InvitationWhereInput => ({ kind: "activityEvent", recipientId: null, seriesFamilyId: { not: null }, tokenHash: guestTokenHash(token), status: "pending" });
export async function seriesInvitation(token: string, db: DB = getPrismaClient()) {
  return db.invitation.findFirst({ where: seriesInvitationWhere(token) });
}
export function eligibleGuestEvent(event: Event | null): event is Event & { group: SocialGroup; groupId: string; seriesFamilyId: string } {
  return Boolean(event && event.kind === "scheduled" && event.activityType === "running" && event.seriesFamilyId && event.groupId
    && event.group?.trustPolicy === "community" && ["public", "unlisted"].includes(event.group.visibility)
    && event.group.joinPolicy === "open" && event.group.lifecycle === "active" && event.group.scheduledActivitiesEnabled);
}
async function eligibleEvent(db: DB, id: string) {
  const event = await db.activityEvent.findUnique({ where: { id }, include: { group: true, series: { select: { timeZone: true } } } });
  if (!eligibleGuestEvent(event)) throw new GuestError(404, "Guest RSVPs are unavailable for this run.");
  const creator = await db.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId: event.creatorId } } });
  if (creator?.status !== "active") throw new GuestError(404, "Guest RSVPs are unavailable for this run.");
  return event;
}
async function managerEvent(db: DB, eventId: string, userId: string) {
  const event = await eligibleEvent(db, eventId);
  const member = await db.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId } } });
  if (member?.status !== "active" || (event.creatorId !== userId && !["owner", "admin"].includes(member.role))) throw new GuestError(404, "Run not found.");
  return event;
}
export async function guestCaptainState(eventId: string, userId: string, db: DB = getPrismaClient()) {
  let event;
  try { event = await managerEvent(db, eventId, userId); }
  catch (error) { if (error instanceof GuestError && error.status === 404) return null; throw error; }
  const [link, guests] = await Promise.all([
    db.invitation.findFirst({ where: { seriesFamilyId: event.seriesFamilyId, kind: "activityEvent", recipientId: null, status: "pending", shareToken: { not: null } }, orderBy: { createdAt: "desc" } }),
    db.weeklyRunGuest.findMany({ where: { activityEventId: event.id, withdrawnAt: null }, orderBy: { confirmedAt: "asc" }, select: { id: true, name: true } }),
  ]);
  return { invitationURL: link?.shareToken ? weeklyRunURL(link.shareToken) : null, guests, guestCount: guests.length };
}
export async function setGuestLink(eventId: string, userId: string, enabled: boolean) {
  const db = getPrismaClient();
  return db.$transaction(async tx => {
    const initial = await managerEvent(tx, eventId, userId);
    await lockedGroup(tx, initial.groupId);
    const event = await managerEvent(tx, eventId, userId);
    if (enabled) {
      const existing = await tx.invitation.findFirst({ where: { seriesFamilyId: event.seriesFamilyId, kind: "activityEvent", recipientId: null, status: "pending" } });
      if (!existing) {
        const token = randomBytes(24).toString("base64url");
        await tx.invitation.create({ data: { senderId: userId, kind: "activityEvent", seriesFamilyId: event.seriesFamilyId, tokenHash: guestTokenHash(token), shareToken: token } });
      }
    } else await tx.invitation.updateMany({ where: { seriesFamilyId: event.seriesFamilyId, recipientId: null, status: "pending" }, data: { status: "cancelled" } });
    guestAnalytics(enabled ? "enabled" : "revoked");
    return guestCaptainState(eventId, userId, tx);
  });
}
export async function publicWeeklyRun(linkId: string, now = new Date()) {
  const db = getPrismaClient();
  const link = await seriesInvitation(linkId, db);
  if (!link) throw new GuestError(404, "This guest RSVP link is unavailable.");
  const series = await db.groupActivitySeries.findFirst({ where: { familyId: link.seriesFamilyId! }, orderBy: { createdAt: "desc" } });
  if (!series) throw new GuestError(404, "This run is unavailable.");
  // Reuse canonical zone/DST/exception-aware materialization rather than inventing dates.
  await ensureGroupActivityOccurrences(series.creatorId, series.groupId, link.seriesFamilyId!);
  const events = await db.activityEvent.findMany({ where: { seriesFamilyId: link.seriesFamilyId!, endsAt: { gt: now } }, orderBy: { startsAt: "asc" }, take: 2, include: { group: true } });
  if (!events[0]) throw new GuestError(404, "There are no upcoming runs on this link.");
  const event = await eligibleEvent(db, events[0].id);
  return { event, next: events[1] ?? null, timeZone: event.series?.timeZone || event.group.timeZone };
}
function assertSignup(event: Event, startsAt: string, now = new Date()) {
  if (!["scheduled", "active"].includes(event.status) || event.closedAt || event.startsAt.toISOString() !== startsAt || event.endsAt <= now)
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
    const capacity = await tx.weeklyRunGuest.count({ where: { activityEventId: eventId, withdrawnAt: null } });
    if (recent >= 5 || cooldown || capacity >= 500) throw new GuestError(429, "Please wait before trying again.");
    return tx.weeklyRunGuestAttempt.create({ data: { linkId, activityEventId: eventId, startsAt: event.startsAt, name, email, tokenHash: guestTokenHash(token), expiresAt: new Date(Date.now() + 86_400_000) } });
  });
  // Keep the throttle row even on ambiguous provider failures; a delivered email may still arrive.
  await sendGuestVerification(email, `${(process.env.PUBLIC_WEB_BASE_URL?.trim() || "https://plainstride.ai").replace(/\/$/, "")}/runs/${encodeURIComponent(linkId)}/verify/${token}`);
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
    if ((!existing || existing.withdrawnAt) && await tx.weeklyRunGuest.count({ where: { activityEventId: event.id, withdrawnAt: null } }) >= 500) throw new GuestError(429, "This run is no longer accepting guest RSVPs.");
    const guest = await tx.weeklyRunGuest.upsert({ where: { activityEventId_email: { activityEventId: event.id, email: attempt.email } }, create: { activityEventId: event.id, email: attempt.email, name: attempt.name }, update: { name: attempt.name, withdrawnAt: null, confirmedAt: new Date() } });
    await tx.weeklyRunGuestAttempt.update({ where: { id: attempt.id }, data: { consumedAt: new Date(), guestId: guest.id } });
    guestAnalytics("confirmed");
  });
}
export async function withdrawGuest(token: string) {
  const db = getPrismaClient();
  const attempt = await guestAttempt(token);
  if (!attempt.consumedAt || !attempt.guestId) throw new GuestError(409, "Confirm this RSVP first.");
  await db.weeklyRunGuest.update({ where: { id: attempt.guestId }, data: { withdrawnAt: new Date() } });
  guestAnalytics("withdrawn");
}
// Bounded lifecycle-only events. Never include guest identity, email, URL or tokens.
export function guestAnalytics(result: string) { console.info("[analytics] weekly_run_guest_rsvp", { result }); }

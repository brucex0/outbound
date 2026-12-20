import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { z } from "zod";
import type { AppEnv } from "../types/hono.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { activityEventInviteURL } from "../services/appInvitationLinks.js";
import { rateLimit } from "../middleware/rateLimit.js";
import { GuestError, publicWeeklyRun, seriesInvitation, guestTokenHash, requestGuestRSVP, guestAttempt, confirmGuest, withdrawGuest, setGuestLink, eligibleGuestEvent, guestAnalytics } from "../services/weeklyRunGuests.js";

export const guestPublic = new Hono<AppEnv>();
export const guestCaptain = new Hono<AppEnv>();
const escape = (value: string) => value.replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
export function guestPage(title: string, content: string, appURL?: string) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow">${appURL ? `<meta name="apple-itunes-app" content="app-id=6800191455, app-argument=${escape(appURL)}">` : ""}<title>${escape(title)} · Plainstride</title><style>body{font:1rem/1.55 system-ui;background:#f2f1ec;color:#171714;margin:0;padding:1rem}main{max-width:32rem;margin:2rem auto;padding:clamp(1rem,4vw,2rem);background:white;border-radius:1.5rem}h1{line-height:1.2;overflow-wrap:anywhere}label{display:block;margin-top:1rem;font-weight:600}input{box-sizing:border-box;width:100%;padding:.75rem;font:inherit;border:1px solid #777;border-radius:.5rem}button{font:inherit;font-weight:650;background:#e5bd49;color:#171714;border:0;padding:.85rem 1.2rem;border-radius:2rem;margin:1.4rem 0 .4rem;cursor:pointer;min-height:44px}a{color:#394800;display:inline-block;padding:.5rem 0;margin-right:1rem}small{display:block;color:#555}hr{border:0;border-top:1px solid #ddd;margin:1.5rem 0}</style></head><body><main><small>PLAINSTRIDE · RUN TOGETHER</small><h1>${escape(title)}</h1>${content}</main></body></html>`;
}
const stores = `<hr><p>Optional: get Plainstride for future runs.</p><a rel="noreferrer" href="https://apps.apple.com/app/id6800191455">App Store</a><a rel="noreferrer" href="https://play.google.com/store/apps/details?id=com.plainstride.outbound">Google Play</a>`;
const date = (value: Date, zone?: string) => escape(new Intl.DateTimeFormat("en", { timeZone: zone || "UTC", dateStyle: "full", timeStyle: "short" }).format(value)) + ` (${escape(zone || "UTC")})`;
const buttonForm = (action: string, label: string) => `<form method="post" action="${escape(action)}"><button type="submit">${escape(label)}</button></form>`;
for (const router of [guestPublic, guestCaptain]) {
  router.use("*", async (c, next) => {
    c.header("Cache-Control", "no-store"); c.header("Referrer-Policy", "no-referrer");
    c.header("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'");
    c.header("X-Content-Type-Options", "nosniff");
    await next();
  });
  router.onError((error, c) => {
    if (error instanceof GuestError) {
      if (error.status >= 500) console.error("[weeklyRunGuests] request failed", { status: error.status });
      return c.html(guestPage("RSVP unavailable", `<p role="alert">${escape(error.message)}</p>`), error.status);
    }
    console.error("[weeklyRunGuests] unexpected request failure", { operation: c.req.method, errorClass: error.name, ...(typeof (error as { code?: unknown }).code === "string" && /^P\d{4}$/.test((error as unknown as { code: string }).code) ? { databaseCode: (error as unknown as { code: string }).code } : {}) });
    return c.html(guestPage("Please try again", "<p>We could not complete this request. Please try again shortly.</p>"), 503);
  });
}
guestPublic.use("*", bodyLimit({ maxSize: 4096 }));
guestPublic.use("*", rateLimit({ name: "weekly-run-public", limit: 60, windowMs: 60_000, key: "ip" }));
guestPublic.post("/:linkId/rsvp", rateLimit({ name: "weekly-run-email", limit: 5, windowMs: 3_600_000, key: "ip" }));
for (const path of ["/:linkId", "/:linkId/review"]) guestPublic.get(path, async c => {
  const token = c.req.param("linkId")!, canonical = activityEventInviteURL(token) + (c.req.path.endsWith("/review") ? "/review" : "");
  if (!await seriesInvitation(token)) {
    const invite = await getPrismaClient().invitation.findFirst({ where: { tokenHash: guestTokenHash(token), kind: "activityEvent", status: { in: ["pending", "accepted"] }, expiresAt: { gt: new Date() } }, include: { activityEvent: { include: { group: true } } } });
    const event = invite?.activityEvent;
    if (!event || event.closedAt || event.status === "cancelled" || event.endsAt <= new Date()) throw new GuestError(404, "This activity invitation is unavailable.");
    // Protected/targeted links reveal no event, Group, meetup, participant or sender details.
    const safe = !invite.recipientId && invite.shareToken && invite.senderId === event.creatorId && (!event.groupId && event.visibility === "public");
    return c.html(guestPage(safe ? event.title : "Activity invitation", `${safe ? `<p>${date(event.startsAt)}</p><p>${escape(event.activityType || "Activity")}</p>` : "<p>You have been invited to an activity. Open Plainstride to review the invitation securely.</p>"}<p>Opening this invitation does not RSVP or share your location.</p><a href="${escape(canonical)}">Open in Plainstride</a><p>Use OPEN in the app banner, or return to the original message after installing.</p>${stores}`, canonical));
  }
  const { event, next, timeZone } = await publicWeeklyRun(token);
  guestAnalytics("previewed");
  const openApp = `<a href="${escape(canonical)}">Open in Plainstride</a><p>Prefer the browser? RSVP below without installing or joining the Group.</p>`;
  const when = `<p>${escape(event.group.name)}${event.group.city ? ` · ${escape(event.group.city)}` : ""}</p><p><strong>${date(event.startsAt, timeZone)}</strong></p><p>${Math.round((event.endsAt.getTime() - event.startsAt.getTime()) / 60_000)} minutes · Running</p>`;
  if (event.status === "cancelled" || event.closedAt) return c.html(guestPage(event.title, `${when}${openApp}<h2>This run is cancelled</h2><p>No RSVPs are being accepted for this date.</p>${next ? `<p>Following run: ${date(next.startsAt, timeZone)}. Return to this weekly link after this date for its RSVP form.</p>` : ""}${stores}`, canonical));
  if (!["scheduled", "active"].includes(event.status)) throw new GuestError(409, "This run is unavailable.");
  return c.html(guestPage(event.title, `${when}${openApp}<p>Join this date as a guest. No app or Group membership required.</p><form method="post" action="/runs/${escape(token)}/rsvp"><input type="hidden" name="eventId" value="${escape(event.id)}"><input type="hidden" name="startsAt" value="${event.startsAt.toISOString()}"><label for="name">Your name</label><input id="name" name="name" autocomplete="name" maxlength="60" required><label for="email">Email</label><input id="email" name="email" type="email" autocomplete="email" maxlength="254" required><small>We will email a private confirmation link. Your name appears only on the captain’s roster. Your email is used to verify and manage this RSVP.</small><button type="submit">Email my confirmation</button></form><p>Meetup details are available after you confirm.</p>${stores}`, canonical));
});
const formSchema = z.object({ eventId: z.string().min(1).max(100), startsAt: z.string().datetime(), name: z.string().trim().min(1).max(60).regex(/^[^\p{Cc}]*$/u), email: z.string().trim().toLowerCase().email().max(254) });
guestPublic.post("/:linkId/rsvp", async c => {
  const parsed = formSchema.safeParse(await c.req.parseBody());
  if (!parsed.success) throw new GuestError(422, "Enter your name and a valid email address.");
  const { eventId, startsAt, name, email } = parsed.data;
  await requestGuestRSVP(c.req.param("linkId"), eventId, startsAt, name, email);
  return c.html(guestPage("Check your email", "<p>Open your private confirmation link and choose Confirm RSVP to reserve your place for the selected date. The link expires in 24 hours.</p><p>You have not joined the run yet.</p>"));
});
// Email link GET is intentionally read-only. Link scanners cannot confirm or withdraw.
guestPublic.get("/:linkId/verify/:token", async c => {
  const attempt = await guestAttempt(c.req.param("token"));
  if (attempt.linkId !== c.req.param("linkId")) throw new GuestError(404, "Private link unavailable.");
  const event = attempt.activityEvent;
  const policyEligible = attempt.disclosureAllowed;
  const when = `<p>${date(event.startsAt, event.series?.timeZone || event.group?.timeZone)}</p>`;
  if (!policyEligible) return c.html(guestPage("Guest RSVP unavailable", `<p>This run is no longer available to guests.</p>${attempt.consumedAt && !attempt.guest?.withdrawnAt ? buttonForm(c.req.path + "/withdraw", "Withdraw RSVP") : ""}`));
  if (!attempt.consumedAt) {
    if (!attempt.confirmationAllowed) return c.html(guestPage("Guest RSVPs have stopped", "<p>This RSVP request can no longer be confirmed. Ask the captain for the current weekly link.</p>"));
    const changed = event.startsAt.getTime() !== attempt.startsAt.getTime();
    const unavailable = changed || !["scheduled", "active"].includes(event.status) || event.endsAt <= new Date();
    return c.html(guestPage(event.title, `${when}${unavailable ? "<p>This run changed or is unavailable. This request has not been confirmed. Reopen the weekly link to choose a date.</p>" : `<p>Confirm your RSVP for this date.</p>${buttonForm(c.req.path + "/confirm", "Confirm RSVP")}`}<a href="/runs/${escape(attempt.linkId)}">View weekly run</a>`));
  }
  const withdrawn = Boolean(attempt.guest?.withdrawnAt);
  const cancelled = event.status === "cancelled" || Boolean(event.closedAt);
  // A later group privacy/policy change fails closed for meetup disclosure.
  const meetup = !withdrawn && !cancelled && event.endsAt.getTime() + 86_400_000 > Date.now() && eligibleGuestEvent(event) ? `${event.locationName ? `<p>Meet at: ${escape(event.locationName)}</p>` : ""}${event.latitude != null && event.longitude != null ? `<a rel="noreferrer" href="https://www.google.com/maps/search/?api=1&amp;query=${event.latitude},${event.longitude}">Directions</a>` : ""}` : "";
  return c.html(guestPage(withdrawn ? "RSVP withdrawn" : cancelled ? "This run is cancelled" : "You’re confirmed", `<h2>${escape(event.title)}</h2>${when}${event.startsAt.getTime() !== attempt.startsAt.getTime() ? "<p>The captain has changed this run’s time. Your RSVP is still for this occurrence.</p>" : ""}${withdrawn ? "<p>You are no longer on the guest roster.</p>" : cancelled ? "<p>Your RSVP stays attached to this date. It does not move to another run.</p>" : "<p>Your place is confirmed for this date. Keep this private link to manage your RSVP.</p>"}${meetup}${!withdrawn ? buttonForm(c.req.path + "/withdraw", "Withdraw RSVP") : ""}<hr><p>Optional: get Plainstride for future runs.</p><a rel="noreferrer" href="https://apps.apple.com/app/id6800191455">App Store</a><a rel="noreferrer" href="https://play.google.com/store/apps/details?id=com.plainstride.outbound">Google Play</a>`));
});
for (const action of ["confirm", "withdraw"] as const) guestPublic.post(`/:linkId/verify/:token/${action}`, async c => {
  const token = c.req.param("token"), attempt = await guestAttempt(token);
  if (attempt.linkId !== c.req.param("linkId")) throw new GuestError(404, "Private link unavailable.");
  if (action === "confirm") await confirmGuest(token); else await withdrawGuest(token);
  return c.redirect(`/runs/${encodeURIComponent(attempt.linkId)}/verify/${encodeURIComponent(token)}`, 303);
});
guestCaptain.post("/:id/guest-link", async c => {
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication required." }, 401);
  return c.json(await setGuestLink(c.req.param("id"), user.id, true));
});
guestCaptain.delete("/:id/guest-link", async c => {
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication required." }, 401);
  return c.json(await setGuestLink(c.req.param("id"), user.id, false));
});

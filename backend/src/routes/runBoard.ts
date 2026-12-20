import { randomBytes } from "node:crypto";
import { Hono, type Context } from "hono";
import { bodyLimit } from "hono/body-limit";
import { getCookie, setCookie } from "hono/cookie";
import { z } from "zod";
import { rateLimit } from "../middleware/rateLimit.js";
import { runBoardPage, type RunBoardState } from "../runBoardPage.js";
import { RunBoardError, changeRunBoard, readRunBoard } from "../services/runBoard.js";
import { issueRunClaim, isRunClaim } from "../services/runClaim.js";
import { activityEventInviteURL, runBoardOrigin } from "../services/appInvitationLinks.js";
import { guestTokenHash, seriesInvitation } from "../services/weeklyRunGuests.js";
import type { AppEnv } from "../types/hono.js";

export const runBoard = new Hono<AppEnv>();
const readLimit = rateLimit({ name: "run-board-read", limit: 120, windowMs: 60_000, key: "ip" });
const writeLimit = rateLimit({ name: "run-board-write", limit: 24, windowMs: 60_000, key: "ip" });
const runner = z.object({
  name: z.string().trim().min(1).refine(value => [...value].length <= 24 && !/\p{Cc}/u.test(value)),
  distance: z.string().max(7).refine(value => value === "" || (/^(?:\d+(?:\.\d+)?|\.\d+)$/.test(value) && Number(value) > 0)),
  pace: z.string().refine(value => value === "" || (/^\d{1,2}:[0-5]\d$/.test(value) && Number(value.replace(":", "")) > 0)),
  unit: z.enum(["mi", "km"]),
}).strict();
const revisionFields = {
  eventId: z.string().min(1).max(100), startsAt: z.string().datetime(),
  revision: z.number().int().min(0).max(2_147_483_646),
};
const mutation = z.union([
  z.object({ ...revisionFields, action: z.literal("save"), runners: z.array(runner).min(1).max(6), share: z.literal(true) }).strict(),
  z.object({ ...revisionFields, action: z.enum(["withdraw", "arrive", "undoArrival", "finish", "undoFinish"]) }).strict(),
]);

function logResult(result: "claim_requested" | "opened" | "save" | "withdraw" | "arrive" | "undoArrival" | "finish" | "undoFinish") {
  console.info("[analytics] run_board", { schemaVersion: 1, result });
}

function securityHeaders(c: Context<AppEnv>, nonce?: string) {
  c.header("Cache-Control", "private, no-store");
  c.header("Referrer-Policy", "no-referrer");
  c.header("X-Content-Type-Options", "nosniff");
  c.header("X-Robots-Tag", "noindex, nofollow");
  const inline = nonce ? `; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'` : "";
  c.header("Content-Security-Policy", `default-src 'none'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'${inline}`);
}

function cookieName(eventId: string) {
  return `__Host-ps-rsvp-${guestTokenHash(eventId).slice(0, 24)}`;
}

function browserSecret(c: Context<AppEnv>, eventId: string) {
  const secret = getCookie(c, cookieName(eventId));
  return secret && /^[A-Za-z0-9_-]{43}$/.test(secret) ? secret : undefined;
}

function ensureBrowserCookie(c: Context<AppEnv>, state: RunBoardState) {
  if (browserSecret(c, state.eventId)) return;
  setCookie(c, cookieName(state.eventId), randomBytes(32).toString("base64url"), {
    secure: true, httpOnly: true, sameSite: "Lax", path: "/", expires: new Date(state.endsAt),
  });
}

function requireBoardRequest(c: Context<AppEnv>, write: boolean) {
  const origin = c.req.header("Origin");
  const fetchSite = c.req.header("Sec-Fetch-Site");
  if (c.req.header("X-Plainstride-RSVP") !== "1" || ((write || origin !== undefined) && origin !== runBoardOrigin)
      || (fetchSite !== undefined && fetchSite !== "same-origin" && fetchSite !== "none")) {
    throw new RunBoardError(403, "Open this run board in your browser and try again.");
  }
}

runBoard.onError((error, c) => {
  securityHeaders(c);
  if (error instanceof RunBoardError) {
    if (error.status !== 404) console.info("[runBoard] request rejected", { method: c.req.method, status: error.status });
    return c.json({ error: error.message }, error.status);
  }
  const code = (error as { code?: unknown }).code;
  console.error("[runBoard] request failed", { method: c.req.method, ...(typeof code === "string" && /^P\d{4}$/.test(code) ? { databaseCode: code } : {}) });
  return c.json({ error: "Could not load the run board. Please try again." }, 503);
});

runBoard.use("/rsvp/*", async (c, next) => {
  securityHeaders(c);
  await next();
});

// Native sharing appends /review to QR and copied invitations. Browser GETs
// must apply the same eligibility and cookie scope for either link form.
for (const path of ["/rsvp/:token", "/invite/activity/:token", "/invite/activity/:token/review", "/runs/:token", "/runs/:token/review"]) {
  runBoard.get(path, async (c, next) => {
    c.header("Cache-Control", "private, no-store");
    await next();
  }, readLimit, async (c, next) => {
    const token = c.req.param("token")!;
    if (isRunClaim(token)) {
      const appURL = activityEventInviteURL(token);
      securityHeaders(c);
      return c.html(`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="apple-itunes-app" content="app-id=6800191455, app-argument=${appURL}"><title>Plainstride</title><main><h1>Open in Plainstride</h1><p><a rel="noreferrer" href="${appURL}/review">Review in Plainstride · 在应用中确认</a></p><p>Sign in to the app and open your personal link from the signup page to review this run. If you’re in WeChat, try opening the link in your phone’s browser. This link expires in 10 minutes.</p><p lang="zh-Hans">请先登录 Plainstride，再从报名页打开个人链接并确认。如果在微信里无法打开，请尝试用手机浏览器打开。链接 10 分钟内有效。</p></main></html>`);
    }
    const legacy = !c.req.path.startsWith("/rsvp/");
    if (legacy && c.req.query("email") === "1") return next();
    const state = await readRunBoard(c.req.param("token")!, eventId => browserSecret(c, eventId));
    if (!state && legacy) return next();
    if (!state) {
      securityHeaders(c);
      // Preserve the weekly cancellation notice and the next occurrence when available.
      if (/^[A-Za-z0-9_-]{16,128}$/.test(token) && await seriesInvitation(token)) {
        return c.redirect(`/runs/${token}?email=1`, 302);
      }
      return c.html(`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Plainstride</title><main><h1>This run is unavailable</h1><p>Check with the organizer for a current invitation.</p><p lang="zh-Hans">本次活动暂时无法报名，请向组织者索取最新链接。</p></main></html>`, 404);
    }
    // App-associated links can open in a webview. Never create a second management
    // cookie there. Only the canonical browser host receives the signup.
    if (c.req.path.startsWith("/invite/activity/")) {
      securityHeaders(c);
      return c.redirect(state.boardUrl, 302);
    }
    const nonce = randomBytes(24).toString("base64");
    securityHeaders(c, nonce);
    const html = runBoardPage(state, nonce);
    ensureBrowserCookie(c, state);
    logResult("opened");
    return c.html(html);
  });
}

runBoard.get("/rsvp/:token/state", readLimit, async c => {
  requireBoardRequest(c, false);
  const state = await readRunBoard(c.req.param("token"), eventId => browserSecret(c, eventId));
  if (!state) throw new RunBoardError(404, "This run board is unavailable.");
  ensureBrowserCookie(c, state);
  return c.json(state);
});
const limitGuestBody = bodyLimit({ maxSize: 4096, onError: () => {
  throw new RunBoardError(422, "The run board signup is too large.");
} });

async function readGuestBody(c: Context<AppEnv>) {
  requireBoardRequest(c, true);
  const contentType = c.req.header("Content-Type")?.split(";", 1)[0].trim().toLowerCase();
  if (contentType !== "application/json") throw new RunBoardError(422, "Send a JSON run board action.");
  let body: unknown;
  try { body = await c.req.json(); }
  catch (error) {
    if (!(error instanceof SyntaxError)) throw error;
    throw new RunBoardError(422, "Send a valid JSON run board action.");
  }
  return body;
}

runBoard.post("/rsvp/:token/claim", writeLimit, limitGuestBody, async c => {
  const input = z.object(revisionFields).strict().safeParse(await readGuestBody(c));
  if (!input.success) throw new RunBoardError(422, "Check the signup.");
  const secret = browserSecret(c, input.data.eventId);
  if (!secret) throw new RunBoardError(403, "Reopen the signup in the original browser.");
  const result = await issueRunClaim(c.req.param("token"), secret, input.data);
  logResult("claim_requested");
  return c.json(result);
});

// The app's normal handlers retain bearer authentication. A browser can only
// enter the narrowly scoped guest branch with its invitation and browser cookie.
const eventBase = "/v1/social/activity-events/:eventId";
const operations = [
  ["POST", "rsvp", ["save"]], ["DELETE", "rsvp", ["withdraw"]],
  ["POST", "arrival", ["arrive", "undoArrival"]], ["POST", "finish", ["finish", "undoFinish"]],
] as const;
for (const [method, suffix, actions] of operations) {
  const route = `${eventBase}/${suffix}`;
  runBoard.on(method, route, async (c, next) => {
    if (!c.req.header("X-Plainstride-RSVP") && !c.req.header("X-Plainstride-Invitation")) return next();
    securityHeaders(c);
    if (c.req.header("Authorization") || c.get("auth")) throw new RunBoardError(403, "Choose one sign-in method.");
    return writeLimit(c, async () => {
      await limitGuestBody(c, async () => {
        c.res = await guestMutation(c, actions);
      });
    });
  });
}

async function guestMutation(c: Context<AppEnv>, allowed: readonly string[]) {
  const token = c.req.header("X-Plainstride-Invitation");
  if (!token || !/^[A-Za-z0-9_-]{16,128}$/.test(token)) throw new RunBoardError(403, "Reopen the run link.");
  const body = await readGuestBody(c);
  if (body && typeof body === "object" && "action" in body && body.action === "save" && (!("share" in body) || body.share !== true)) {
    throw new RunBoardError(403, "Select consent to share your signup on this run board.");
  }
  const action = mutation.safeParse(body);
  if (!action.success || !allowed.includes(action.data.action) || c.req.param("eventId") !== action.data.eventId) throw new RunBoardError(422, "Check the run board action and runner details.");
  const secret = browserSecret(c, action.data.eventId);
  if (!secret) throw new RunBoardError(403, "Open the run board with cookies enabled and try again.");
  const state = await changeRunBoard(token, secret, action.data);
  logResult(action.data.action);
  return c.json(state);
}

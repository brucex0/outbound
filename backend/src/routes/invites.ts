import { Hono, type Context } from "hono";
import { createHash } from "node:crypto";
import { authMiddleware } from "../middleware/auth.js";
import { getPrismaClient } from "../services/prisma.js";
import { requireDatabase } from "../services/database.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { assertAcceptedConnection, assertNoBlockedGroupMember, groupPayload, GroupDomainError } from "../services/groups.js";
import type { AppEnv } from "../types/hono.js";

import { communitySharePreview, loadCommunityShare } from "../services/communitySharing.js";
import { requestCommunityMembership } from "../services/groupMembership.js";

import { readGroupImage } from "../services/groupImageStorage.js";

import { guestPublic } from "./weeklyRunGuests.js";

const router = new Hono<AppEnv>();

// Only recipient API operations belong under /v1; public landings remain at root.
export const communityInvites = new Hono<AppEnv>();
communityInvites.get("/:token/preview", communityPreviewHandler);
communityInvites.post("/:token/join", communityJoinHandler);

const APPLE_TEAM_ID = "WT54K7D7VH";
const IOS_BUNDLE_ID = "plainstride.outbound";
const IOS_APP_STORE_ID = "6800191455";
const DEFAULT_IOS_STORE_URL = "https://apps.apple.com/us/app/plainstride/id6800191455";
const DEFAULT_ANDROID_STORE_URL = "https://play.google.com/store/search?q=Plainstride&c=apps";

router.get("/.well-known/apple-app-site-association", (c) => {
  return c.json({
    applinks: {
      apps: [],
      details: [
        {
          // Modern AASA format pairs appIDs (array) with components.
          appIDs: [`${APPLE_TEAM_ID}.${IOS_BUNDLE_ID}`],
          components: [
            { "/": "/invite", comment: "Plainstride app invitation" },
            { "/": "/invite/*", comment: "Plainstride run invitations" },
            { "/": "/connect/*", comment: "Plainstride connection links" },
          ],
        },
      ],
    },
  });
});

router.get("/apple-app-site-association", (c) => {
  return c.redirect("/.well-known/apple-app-site-association", 308);
});

router.get("/.well-known/assetlinks.json", (c) => {
  const packageName = process.env.ANDROID_PACKAGE_NAME?.trim();
  const fingerprints = process.env.ANDROID_SHA256_CERT_FINGERPRINTS
    ?.split(",")
    .map((value) => value.trim())
    .filter(Boolean) ?? [];
  if (!packageName || fingerprints.length === 0) return c.json([]);
  return c.json([{
    relation: ["delegate_permission/common.handle_all_urls"],
    target: {
      namespace: "android_app",
      package_name: packageName,
      sha256_cert_fingerprints: fingerprints,
    },
  }]);
});

router.get("/invite", inviteLanding);
router.get("/invite/group/:token", groupInvitePreview);
router.post("/invite/group/:token/consume", groupInviteConsume);
router.get("/invite/community/:token/image", async c => {
  c.header("Cache-Control", "no-store"); c.header("Referrer-Policy", "no-referrer");
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  try {
    const link = await loadCommunityShare(c.req.param("token"));
    if (!link.group.imageStorageKey) return c.notFound();
    c.header("Content-Type", "image/jpeg"); c.header("X-Content-Type-Options", "nosniff");
    return c.body(new Uint8Array(await readGroupImage(link.groupId)));
  } catch (error) { return communityShareError(c, error); }
});
router.use("/invite/community/:token/preview", authMiddleware);
router.get("/invite/community/:token/preview", communityPreviewHandler);
async function communityPreviewHandler(c: Context<AppEnv>) {
  c.header("Cache-Control", "no-store");
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  try {
    const token = c.req.param("token") ?? "";
    const preview = await communitySharePreview(token);
    const user = await getAuthenticatedAppUser(c);
    if (!user) return c.json(preview);
    await assertNoBlockedGroupMember(preview.groupId, user.id);
    const db = getPrismaClient();
    const [member, request] = await Promise.all([
      db.groupMember.findUnique({ where: { groupId_userId: { groupId: preview.groupId, userId: user.id } }, select: { status: true } }),
      db.groupJoinRequest.findUnique({ where: { groupId_requesterId: { groupId: preview.groupId, requesterId: user.id } }, select: { status: true } }),
    ]);
    const membershipStatus = member?.status === "active" ? "joined" : request?.status === "pending" ? "pending" : null;
    return c.json({ ...preview, membershipStatus });
  }
  catch (error) { return communityShareError(c, error); }
}
router.get("/invite/community/:token", async c => {
  c.header("Cache-Control", "no-store");
  c.header("Referrer-Policy", "no-referrer");
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  try {
    const preview = await communitySharePreview(c.req.param("token"));
    const link = await loadCommunityShare(c.req.param("token"));
    const eventTime = preview.nextEvent ? new Intl.DateTimeFormat("en-US", {
      dateStyle: "medium", timeStyle: "short", timeZone: link.group.timeZone,
    }).format(preview.nextEvent.startsAt) + ` (${link.group.timeZone})` : "";
    const canonical = `https://plainstride.ai/invite/community/${encodeURIComponent(c.req.param("token"))}`;
    return c.html(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="apple-itunes-app" content="app-id=${IOS_APP_STORE_ID}, app-argument=${escapeHTML(canonical)}"><title>${escapeHTML(preview.name)} · Plainstride</title><style>body{font-family:system-ui;background:#f2f1ec;color:#171714;margin:0;padding:2rem}main{max-width:32rem;margin:3rem auto;padding:2rem;background:white;border-radius:1.5rem}p{line-height:1.5}a{display:inline-block;margin:.4rem .7rem .4rem 0;color:#394800}img{max-width:100%;border-radius:1rem}</style></head><body><main>${preview.imageUrl ? `<img src="${escapeHTML(preview.imageUrl)}" alt="">` : ""}<h1>${escapeHTML(preview.name)}</h1>${preview.city ? `<p>${escapeHTML(preview.city)}</p>` : ""}${preview.description ? `<p>${escapeHTML(preview.description)}</p>` : ""}${preview.nextEvent ? `<h2>Next activity</h2><p>${escapeHTML(preview.nextEvent.title)} · ${escapeHTML(eventTime)} · ${preview.nextEvent.durationMinutes} min</p>` : ""}<p>${preview.joinPolicy === "request" ? "Request to join in Plainstride. A group organizer will review your request." : "Open Plainstride to review and join this group."}</p><p>Already installed? Tap OPEN in the Plainstride app banner when it appears, or open the original invitation from your message.</p><p>Need the app? Install Plainstride, then return to the original invitation message and tap the same link again.</p><a href="${escapeHTML(process.env.IOS_APP_STORE_URL?.trim() || DEFAULT_IOS_STORE_URL)}">App Store</a><a href="${escapeHTML(process.env.ANDROID_PLAY_STORE_URL?.trim() || DEFAULT_ANDROID_STORE_URL)}">Google Play</a></main></body></html>`);
  } catch (error) { return communityShareError(c, error); }
});
router.use("/invite/community/:token/join", authMiddleware);
router.post("/invite/community/:token/join", communityJoinHandler);
async function communityJoinHandler(c: Context<AppEnv>) {
  c.header("Cache-Control", "no-store");
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  try {
    const token = c.req.param("token") ?? "";
    const link = await loadCommunityShare(token);
    const result = await requestCommunityMembership(link.groupId, user, c.req.header("Idempotency-Key"), tx => loadCommunityShare(token, tx));
    return result.request ? c.json({ status: "pending" }) : c.json({ status: "joined", group: await groupPayload(result.groupId, user.id, true) });
  } catch (error) { return communityShareError(c, error); }
}
router.route("/invite/activity", guestPublic);
router.get("/invite/*", inviteLanding);
router.get("/connect/:token", inviteLanding);

async function inviteLanding(c: Context<AppEnv>) {
  const iosStoreURL = process.env.IOS_APP_STORE_URL?.trim() || DEFAULT_IOS_STORE_URL;
  const androidStoreURL = process.env.ANDROID_PLAY_STORE_URL?.trim() || DEFAULT_ANDROID_STORE_URL;
  const iosBetaURL = process.env.IOS_BETA_URL?.trim();
  const androidBetaURL = process.env.ANDROID_BETA_URL?.trim();
  const userAgent = c.req.header("user-agent") ?? "";
  const requestedURL = new URL(c.req.url);
  const referralCode = referralCodeFromPath(requestedURL.pathname);
  if (referralCode && process.env.DATABASE_URL) {
    try {
      await getPrismaClient().referralLink.updateMany({
        where: { code: referralCode },
        data: { clickCount: { increment: 1 }, lastClickedAt: new Date() },
      });
    } catch (error) {
      console.error("Plainstride referral click tracking failed; continuing to destination.", error);
    }
  }

  const canonicalURL = `https://plainstride.ai${requestedURL.pathname}`;
  const escapedCanonicalURL = escapeHTML(canonicalURL);
  const isApple = /iPhone|iPad|iPod|Macintosh/i.test(userAgent);
  const isAndroid = /Android/i.test(userAgent);
  // Landing copy/store links vary by platform; never cache one platform's
  // response for another or force an installed user back into the App Store.
  c.header("Cache-Control", "no-store");
  c.header("Vary", "User-Agent");
  const productionLinks = isAndroid
    ? [{ label: "Get it on Google Play", url: androidStoreURL }]
    : isApple
      ? [{ label: "Download on the App Store", url: iosStoreURL }]
      : [
          { label: "Download on the App Store", url: iosStoreURL },
          { label: "Get it on Google Play", url: androidStoreURL },
        ];
  const betaLinks = isAndroid
    ? (androidBetaURL ? [{ label: "Join the Android beta", url: androidBetaURL }] : [])
    : isApple
      ? (iosBetaURL ? [{ label: "Join the iOS beta", url: iosBetaURL }] : [])
      : [
          ...(iosBetaURL ? [{ label: "Join the iOS beta", url: iosBetaURL }] : []),
          ...(androidBetaURL ? [{ label: "Join the Android beta", url: androidBetaURL }] : []),
        ];
  const isAppleSafari = (/iPhone|iPad|iPod/i.test(userAgent)
    || (/Macintosh/i.test(userAgent) && /Mobile/i.test(userAgent)))
    && /Safari/i.test(userAgent)
    && !/CriOS|FxiOS|EdgiOS|OPiOS|Chrome|Chromium|Edg\//i.test(userAgent);
  const openingHelp = isAppleSafari
    ? "Already installed? Tap OPEN in the Plainstride app banner above when it appears."
    : "Already installed? Open the original invitation from your message to continue in Plainstride.";
  const storeButtons = productionLinks
    .map(({ label, url }) => `<a class="button" href="${escapeHTML(url)}">${escapeHTML(label)}</a>`)
    .join("");
  const betaButtons = betaLinks.length > 0
    ? `<div class="beta"><span>Testing Plainstride?</span>${betaLinks
        .map(({ label, url }) => `<a class="beta-link" href="${escapeHTML(url)}">${escapeHTML(label)}</a>`)
        .join("")}</div>`
    : "";

  return c.html(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="apple-itunes-app" content="app-id=${IOS_APP_STORE_ID}, app-argument=${escapedCanonicalURL}">
  <title>Join me on Plainstride</title>
  <meta name="description" content="Run together with Plainstride.">
  <meta property="og:title" content="Join me on Plainstride">
  <meta property="og:description" content="Run together with Plainstride.">
  <meta property="og:url" content="${escapedCanonicalURL}">
  <style>
    :root { color-scheme: light dark; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
    body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #f2f1ec; color: #171714; }
    main { width: min(30rem, calc(100% - 3rem)); padding: 2.5rem; border-radius: 2rem; background: #fff; box-shadow: 0 1.5rem 5rem #29291f1a; text-align: center; }
    .mark { margin: 0 auto 1.25rem; width: 4rem; height: 4rem; display: grid; place-items: center; border-radius: 1.25rem; background: #e5ef9a; font-size: 2rem; }
    h1 { margin: 0; font-size: 2rem; letter-spacing: -.04em; }
    p { margin: .8rem 0 1.25rem; color: #66665e; line-height: 1.5; }
    ol { margin: 0 0 1.8rem; padding-left: 1.4rem; color: #4f4f48; line-height: 1.5; text-align: left; }
    li + li { margin-top: .65rem; }
    .stores { display: flex; flex-wrap: wrap; justify-content: center; gap: .7rem; }
    a.button { display: inline-block; padding: .9rem 1.3rem; border-radius: 999px; background: #171714; color: #fff; font-weight: 650; text-decoration: none; }
    .beta { margin-top: 1.5rem; display: grid; gap: .55rem; }
    .beta span { color: #85857b; font-size: .85rem; }
    .beta-link { color: #394800; font-weight: 650; text-underline-offset: .2rem; }
    small { display: block; margin-top: 1.25rem; color: #85857b; }
  </style>
</head>
<body>
  <main>
    <div class="mark" aria-hidden="true">🏃</div>
    <h1>Open your Plainstride invitation.</h1>
    <p>${escapeHTML(openingHelp)}</p>
    <ol>
      <li>If you need the app, download Plainstride for your device.</li>
      <li>After installing, return to the original invitation message and tap the same link again to continue in Plainstride.</li>
    </ol>
    <div class="stores">${storeButtons}</div>
    ${betaButtons}
    <small>This same invitation works after you install or update the app.</small>
  </main>
</body>
</html>`);
}

async function groupInvitePreview(c: Context<AppEnv>) {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;
  const digest = createHash("sha256").update(c.req.param("token") ?? "").digest("hex");
  const link = await getPrismaClient().groupInviteLink.findUnique({ where: { tokenDigest: digest }, include: { group: { select: { id: true, name: true, description: true, city: true, trustPolicy: true, visibility: true, joinPolicy: true, lifecycle: true, featured: true, organizationVerificationState: true, _count: { select: { members: true } } } } } });
  if (!link || link.purpose !== "direct_invite" || link.revokedAt || (link.expiresAt && link.expiresAt <= new Date()) || (link.maxUses != null && link.useCount >= link.maxUses) || link.group.lifecycle === "archived") return c.json({ error: "This Group invitation is no longer available." }, 404);
  return c.json({ group: { ...link.group, joinPolicy: link.group.trustPolicy === "community" && link.group.joinPolicy === "invite_only" ? "request" : link.group.joinPolicy, memberCount: link.group._count.members, _count: undefined }, expiresAt: link.expiresAt });
}

async function groupInviteConsume(c: Context<AppEnv>) {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required.", code: "authentication_required" }, 401);
  const digest = createHash("sha256").update(c.req.param("token") ?? "").digest("hex");
  const prisma = getPrismaClient();
  const link = await prisma.groupInviteLink.findUnique({ where: { tokenDigest: digest }, include: { group: true } });
  if (!link || link.purpose !== "direct_invite" || link.revokedAt || (link.expiresAt && link.expiresAt <= new Date()) || (link.maxUses != null && link.useCount >= link.maxUses) || link.group.lifecycle === "archived") return c.json({ error: "This Group invitation is no longer available." }, 404);
  try {
    await assertNoBlockedGroupMember(link.groupId, user.id);
    if (link.group.trustPolicy === "trusted_private") await assertAcceptedConnection(user.id, link.group.ownerId ?? "");
    const current = await prisma.groupMember.findUnique({ where: { groupId_userId: { groupId: link.groupId, userId: user.id } } });
    if (!current || current.status !== "active") {
      const count = await prisma.groupMember.count({ where: { groupId: link.groupId, status: "active" } });
      if (count >= link.group.memberLimit) return c.json({ error: "This Group is full." }, 409);
      await prisma.groupMember.upsert({ where: { groupId_userId: { groupId: link.groupId, userId: user.id } }, create: { groupId: link.groupId, userId: user.id, role: "member", status: "active", displayNameSnapshot: user.displayName, avatarUrlSnapshot: user.avatarUrl }, update: { status: "active", joinedAt: new Date(), displayNameSnapshot: user.displayName, avatarUrlSnapshot: user.avatarUrl } });
      await prisma.groupJoinRequest.updateMany({ where: { groupId: link.groupId, requesterId: user.id, status: "pending" }, data: { status: "approved", decisionAt: new Date() } });
      await prisma.groupInvitation.updateMany({ where: { groupId: link.groupId, recipientId: user.id, status: "awaiting_approval" }, data: { status: "accepted" } });
      await prisma.socialNotification.deleteMany({ where: { type: "groupJoinRequest", objectId: link.groupId, actorId: user.id } });
    }
    await prisma.groupInviteLink.update({ where: { id: link.id }, data: { useCount: { increment: 1 }, consumedAt: new Date() } });
    return c.json({ status: "joined", group: await groupPayload(link.groupId, user.id, true) });
  } catch (error) {
    return c.json({ error: error instanceof Error ? error.message : "This Group invitation is unavailable." }, 403);
  }
}

function communityShareError(c: Context<AppEnv>, error: unknown) {
  const code = error instanceof GroupDomainError ? error.code : "internal";
  const status = code === "invitation_unavailable" ? 404 : error instanceof GroupDomainError ? 409 : 500;
  console.warn("[communityShare] operation failed", { operation: `${c.req.method} ${c.req.routePath}`, status, code });
  return c.json({ error: error instanceof GroupDomainError ? error.message : "Group invitation unavailable.", code }, status);
}

function referralCodeFromPath(pathname: string) {
  const match = pathname.match(/^\/invite\/r\/([a-z0-9]{8})$/i);
  return match?.[1]?.toLowerCase() ?? null;
}

function escapeHTML(value: string) {
  return value.replace(/[&<>'"]/g, (character) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    "'": "&#39;",
    '"': "&quot;",
  })[character] ?? character);
}

export default router;

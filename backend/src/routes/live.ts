import { Prisma } from "@prisma/client";
import { Hono, type Context } from "hono";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { requireDatabase } from "../services/database.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import type { AppEnv } from "../types/hono.js";
import { activityEventCapabilities } from "../services/activityEvents.js";
import { coachSnapshot, eventAudience, GroupCoachDenied, groupLocationEligibility, hasGroupLocationConsent } from "../services/groupCoachAuthorization.js";

const router = new Hono<AppEnv>();
router.use("/group-runs/*", async (c, next) => {
  c.header("Cache-Control", "private, no-store");
  await next();
});

router.get("/group-runs/activity-events/:activityEventId/coach-view", async c => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  try {
    const payload = await getPrismaClient().$transaction(db => coachSnapshot(db, c.req.param("activityEventId"), user.id), { isolationLevel: Prisma.TransactionIsolationLevel.RepeatableRead });
    return c.json(payload);
  } catch (error) {
    if (error instanceof GroupCoachDenied) {
      console.info("group_coach_view", { result: "denied", status: error.status });
      return c.json({ error: error.message }, error.status);
    }
    console.error("group_coach_view", { result: "failed", category: "snapshot_unavailable" });
    return c.json({ error: "Coach view is unavailable." }, 503);
  }
});

const groupRunInclude = { participants: true, activityEvent: true } satisfies Prisma.LiveGroupSessionInclude;
type GroupRun = Prisma.LiveGroupSessionGetPayload<{ include: typeof groupRunInclude }>;
const readIsolation = { isolationLevel: Prisma.TransactionIsolationLevel.RepeatableRead };
const liveMapDurationMs = 4 * 60 * 60_000;
const clearLocation = { lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull };
const explicitJoinSchema = z.object({ explicitLocationConsent: z.literal(true) });

router.post("/group-runs/activity-events/:activityEventId", zValidator("json", explicitJoinSchema), async (c) => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const activityEventId = c.req.param("activityEventId");
  const prisma = getPrismaClient();

  const result = await prisma.$transaction(async tx => {
    const event = await tx.activityEvent.findUnique({ where: { id: activityEventId } });
    if (!event) return { denied: 403 as const };
    if (!activityEventCapabilities(event, user.id).mapJoin) return { denied: 410 as const };

    // Serialize renewal with event closure and other joins.
    const gate = await tx.activityEvent.updateMany({
      where: { id: activityEventId, closedAt: null, status: { not: "cancelled" }, ...(event.kind === "adhoc" ? { endsAt: { gt: new Date() } } : {}) },
      data: { updatedAt: new Date() },
    });
    if (!gate.count) return { denied: 410 as const };
    const now = new Date();
    const existing = await tx.liveGroupSession.findUnique({ where: { activityEventId }, include: groupRunInclude });
    const access = await locationAccess(tx, activityEventId, user.id, existing?.participants ?? [], now);
    if (!access.eligible(user.id)) return { denied: 403 as const };

    const expiresAt = new Date(now.getTime() + liveMapDurationMs);
    const session = existing ?? await tx.liveGroupSession.create({ data: { activityEventId, startedAt: now, expiresAt } });
    if (session.status !== "active" || session.endedAt || session.expiresAt <= now) {
      await tx.liveGroupParticipant.updateMany({ where: { sessionId: session.id }, data: {
        status: "left", locationConsentConfirmed: false, leftAt: now, ...clearLocation,
      } });
      await tx.liveGroupSession.update({ where: { id: session.id }, data: {
        status: "active", endedAt: null, startedAt: now, expiresAt,
      } });
    }
    const displayName = user.displayName || user.username;
    await tx.liveGroupParticipant.upsert({
      where: { sessionId_userId: { sessionId: session.id, userId: user.id } },
      update: { status: "active", locationConsentConfirmed: true, joinedAt: now, leftAt: null, displayName, ...clearLocation },
      create: { sessionId: session.id, userId: user.id, displayName, joinedAt: now, locationConsentConfirmed: true },
    });
    const run = await tx.liveGroupSession.findUniqueOrThrow({ where: { id: session.id }, include: groupRunInclude });
    return { payload: groupRunPayload(run, user.id, access, now), phase: run.activityEvent.status };
  });
  if (result.denied) {
    console.warn("group_live_map_join", { result: "rejected", reason: result.denied === 403 ? "ineligible" : "event_closed", status: result.denied });
    return c.json({ error: "Activity live map is unavailable." }, result.denied);
  }
  console.info("group_live_map_join", {
    result: "joined", phase: result.phase, kind: result.payload.activityEventKind,
  });
  return c.json(result.payload);
});

const liveLocationSchema = z.object({
  recordedAt: z.string().datetime({ offset: true }),
  sharingStartedAt: z.string().datetime({ offset: true }),
  latitude: z.number().finite().min(-90).max(90),
  longitude: z.number().finite().min(-180).max(180),
  altitudeM: z.number().finite().optional().nullable(),
  accuracyM: z.number().finite().min(0).optional().nullable(),
  elapsedSeconds: z.number().int().min(0),
  distanceM: z.number().finite().min(0),
  paceSecondsPerKM: z.number().finite().optional().nullable(),
});

router.get("/group-runs/:id", async (c) => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const id = c.req.param("id");

  const payload = await readGroupRun(id, user.id);

  if (!payload) return c.json({ error: "Live group not found." }, 404);
  return c.json(payload);
});

router.patch("/group-runs/:id/participants/me/location", zValidator("json", liveLocationSchema), async (c) => {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const id = c.req.param("id");
  const { sharingStartedAt, recordedAt: timestamp, latitude, longitude, altitudeM, accuracyM, elapsedSeconds, distanceM, paceSecondsPerKM } = c.req.valid("json");
  const recordedAt = new Date(timestamp);
  const joinedAt = new Date(sharingStartedAt);
  const now = new Date();

  if (recordedAt.getTime() > now.getTime() + 5_000 || recordedAt.getTime() < now.getTime() - 120_000) {
    console.info("group_live_location_update", { result: "rejected", reason: "measurement_age", status: 422 });
    return c.json({ error: "Location measurement is outside the live window." }, 422);
  }

  const prisma = getPrismaClient();
  const result = await prisma.$transaction(async tx => {
    const run = await findParticipantRun(tx, id, user.id);
    if (!run) return { denied: 404 as const };
    const access = await locationAccess(tx, run.activityEventId, user.id, run.participants, now);
    if (!access.eligible(user.id)) return { denied: 404 as const };
    if (!isMapOpen(run, now)) return { denied: 410 as const };

    // Leave and rejoin win over delayed writes. An old fix cannot cross the consent boundary.
    const checkpoint = await tx.liveGroupParticipant.updateMany({
      where: {
        sessionId: id, userId: user.id, status: { in: ["active", "stale"] },
        locationConsentConfirmed: true, joinedAt: { equals: joinedAt, lte: recordedAt },
        OR: [{ lastLocationAt: null }, { lastLocationAt: { lt: recordedAt } }],
        session: { status: "active", endedAt: null, expiresAt: { gt: new Date() }, activityEvent: {
          closedAt: null, status: { not: "cancelled" },
          OR: [{ kind: { not: "adhoc" } }, { endsAt: { gt: new Date() } }],
        } },
      },
      data: {
        status: "active", lastLocationAt: recordedAt,
        lastLocation: { latitude, longitude, altitudeM: altitudeM ?? null, accuracyM: accuracyM ?? null },
        lastActivitySnapshot: { elapsedSeconds, distanceM, paceSecondsPerKM: paceSecondsPerKM ?? null },
      },
    });
    if (!checkpoint.count) {
      const current = await tx.liveGroupParticipant.findUnique({ where: { sessionId_userId: { sessionId: id, userId: user.id } } });
      // Older checkpoints are successful no-ops within the same current consent.
      if (!current || !hasGroupLocationConsent(current) || current.joinedAt.getTime() !== joinedAt.getTime()
        || recordedAt < joinedAt || !current.lastLocationAt || current.lastLocationAt < recordedAt) return { denied: 409 as const };
    }
    return { updated: true as const };
  });

  if (result.denied) {
    console.info("group_live_location_update", { result: "rejected", reason: "sharing_inactive", status: result.denied });
    return c.json({ error: "Location sharing is off or unavailable." }, result.denied);
  }

  // Resolve the response using a fresh authorization snapshot after the write.
  const payload = await readGroupRun(id, user.id);
  if (!payload) return c.json({ error: "Live group not found." }, 404);
  return c.json(payload);
});

router.post("/group-runs/:id/participants/me/leave", c => stopSharing(c, c.req.param("id"), "left"));
router.post("/group-runs/:id/participants/me/finish", c => stopSharing(c, c.req.param("id"), "finished"));

async function stopSharing(c: Context<AppEnv>, id: string, status: "left" | "finished") {
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const prisma = getPrismaClient();
  const now = new Date();

  // A runner can erase their fix even after losing event access.
  const changed = await prisma.liveGroupParticipant.updateMany({
    where: { sessionId: id, userId: user.id },
    data: { status, locationConsentConfirmed: false, leftAt: now, ...clearLocation },
  });
  if (!changed.count) return c.json({ error: "Live group not found." }, 404);

  const payload = await prisma.$transaction(async tx => {
    const run = await findParticipantRun(tx, id, user.id);
    if (!run) return null;
    const access = await locationAccess(tx, run.activityEventId, user.id, run.participants, now);
    return groupRunPayload(run, user.id, access, now, false);
  }, readIsolation);
  if (!payload) return c.json({ error: "Live group not found." }, 404);
  return c.json(payload);
}

function readGroupRun(id: string, viewerId: string) {
  return getPrismaClient().$transaction(async tx => {
    const run = await findParticipantRun(tx, id, viewerId);
    if (!run) return null;
    const now = new Date();
    const access = await locationAccess(tx, run.activityEventId, viewerId, run.participants, now);
    return access.eligible(viewerId) ? groupRunPayload(run, viewerId, access, now) : null;
  }, readIsolation);
}

function findParticipantRun(db: Prisma.TransactionClient, id: string, userId: string) {
  return db.liveGroupSession.findFirst({
    where: { id, participants: { some: { userId } } },
    include: groupRunInclude,
  });
}

async function locationAccess(db: Prisma.TransactionClient, eventId: string, viewerId: string, participants: GroupRun["participants"], now: Date) {
  const userIds = [...new Set([viewerId, ...participants.map(p => p.userId)])];
  const audience = await eventAudience(db, eventId, now, userIds);
  return { eligible: await groupLocationEligibility(db, audience, userIds, now), blocked: audience.blocked };
}

function isMapOpen(run: GroupRun, now: Date) {
  return run.status === "active" && !run.endedAt && run.expiresAt > now
    && activityEventCapabilities(run.activityEvent, run.activityEvent.creatorId).mapJoin;
}

function groupRunPayload(
  run: GroupRun,
  viewerId: string,
  access: Awaited<ReturnType<typeof locationAccess>>,
  now: Date,
  mayReadLocations = true
) {
  const viewerEligible = access.eligible(viewerId);
  const mapOpen = isMapOpen(run, now);
  const viewer = run.participants.find(p => p.userId === viewerId);
  const mayView = mayReadLocations && mapOpen && viewerEligible && !!viewer && hasGroupLocationConsent(viewer);
  const endedStatus = run.expiresAt <= now ? "expired" : "ended";
  return {
    id: run.id,
    locationAuthorizationVersion: 1,
    activityEventId: run.activityEventId,
    activityEventKind: run.activityEvent.kind,
    eventClosedAt: run.activityEvent.closedAt,
    capabilities: activityEventCapabilities(run.activityEvent, viewerId),
    status: mapOpen ? "active" : run.status === "active" ? endedStatus : run.status,
    title: run.activityEvent.title,
    sport: run.activityEvent.activityType,
    creatorUserId: run.activityEvent.creatorId,
    currentUserId: viewerId,
    startedAt: run.startedAt,
    expiresAt: run.expiresAt,
    endedAt: run.endedAt ?? (mapOpen ? null : run.expiresAt <= now ? run.expiresAt : now),
    participants: run.participants
      .filter(person => person.userId === viewerId || (viewerEligible && access.eligible(person.userId) && !access.blocked(viewerId, person.userId)))
      .map(person => {
        const consent = mapOpen && access.eligible(person.userId) && hasGroupLocationConsent(person);
        const visible = mayView && consent;
        const stale = person.lastLocationAt && now.getTime() - person.lastLocationAt.getTime() > 60_000;
        const status = consent ? (visible && stale ? "stale" : "active") : person.status === "finished" ? "finished" : "left";
        return {
          id: person.id,
          userId: person.userId,
          displayName: person.displayName,
          status,
          joinedAt: person.joinedAt,
          leftAt: person.leftAt,
          lastLocationAt: visible ? person.lastLocationAt : null,
          lastLocation: visible ? person.lastLocation : null,
          lastActivitySnapshot: visible ? person.lastActivitySnapshot : null,
        };
      }),
  };
}

export default router;

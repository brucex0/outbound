import { Prisma } from "@prisma/client";
import { Hono } from "hono";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { requireDatabase } from "../services/database.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import type { AppEnv } from "../types/hono.js";
import { ablyChannel, publishAbly } from "../services/ably.js";

import { eligibleActivityEvent } from "../services/activityEventParticipation.js";
import { activityEventCapabilities } from "../services/activityEvents.js";

import { coachSnapshot, GroupCoachDenied } from "../services/groupCoachAuthorization.js";

const router = new Hono<AppEnv>();
router.get("/group-runs/activity-events/:activityEventId/coach-view", async c => {
  c.header("Cache-Control", "private, no-store");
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

router.post("/group-runs/activity-events/:activityEventId", async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);

  const prisma = getPrismaClient();
  const activityEventId = c.req.param("activityEventId");
  const event = await eligibleActivityEvent(user.id, activityEventId);
  if (!event) {
    console.warn("group_live_map_join", { result: "rejected", reason: "ineligible", status: 403 });
    return c.json({ error: "Activity live map is unavailable." }, 403);
  }
  if (!activityEventCapabilities(event, user.id).mapJoin) {
    console.warn("group_live_map_join", { result: "rejected", reason: "event_closed", status: 410 });
    return c.json({ error: "This Group live map has ended." }, 410);
  }
  const updated = await prisma.$transaction(async (tx) => {
    const gate = await tx.activityEvent.updateMany({ where: { id: activityEventId, closedAt: null, status: { not: "cancelled" }, ...(event.kind === "adhoc" ? { endsAt: { gt: new Date() } } : {}) }, data: { updatedAt: new Date() } });
    if (!gate.count) return null;
    const now = new Date();
    let session = await tx.liveGroupSession.findUnique({ where: { activityEventId } });
    if (!session) session = await tx.liveGroupSession.create({ data: { activityEventId, startedAt: now, expiresAt: new Date(now.getTime() + 4 * 60 * 60_000) } });
    if (session.status !== "active" || session.endedAt || session.expiresAt <= now) {
      await tx.liveGroupParticipant.updateMany({ where: { sessionId: session.id }, data: {
        status: "left", leftAt: now, lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull,
      } });
      await tx.liveGroupSession.update({ where: { id: session.id }, data: {
        status: "active", endedAt: null, startedAt: now, expiresAt: new Date(now.getTime() + 4 * 60 * 60_000),
      } });
    }
    await tx.liveGroupParticipant.upsert({
      where: { sessionId_userId: { sessionId: session.id, userId: user.id } },
      update: { status: "active", joinedAt: now, leftAt: null, displayName: user.displayName || user.username, lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull },
      create: { sessionId: session.id, userId: user.id, displayName: user.displayName || user.username },
    });
    return tx.liveGroupSession.findUniqueOrThrow({ where: { id: session.id }, include: { participants: true, activityEvent: true } });
  });
  if (!updated) return c.json({ error: "This Group live map has ended." }, 410);
  void publishAbly(ablyChannel("group_run", updated.id), "participant.changed", {}).catch(() => false);
  console.info("group_live_map_join", {
    result: "joined", phase: event.status, kind: event.kind,
  });
  return c.json(groupRunPayload(updated, user.id));
});

const liveLocationSchema = z.object({
  recordedAt: z.string().datetime({ offset: true }),
  sharingStartedAt: z.string().datetime({ offset: true }).optional(),
  latitude: z.number().finite().min(-90).max(90),
  longitude: z.number().finite().min(-180).max(180),
  altitudeM: z.number().finite().optional().nullable(),
  accuracyM: z.number().finite().min(0).optional().nullable(),
  elapsedSeconds: z.number().int().min(0),
  distanceM: z.number().finite().min(0),
  paceSecondsPerKM: z.number().finite().optional().nullable(),
});

router.get("/group-runs/:id", async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);

  const session = await requireParticipantSession(c.req.param("id"), user.id);
  if (!session) return c.json({ error: "Live group not found." }, 404);

  const refreshedSession = await refreshSessionStatus(session.id);
  return c.json(groupRunPayload(refreshedSession ?? session, user.id));
});

router.patch(
  "/group-runs/:id/participants/me/location",
  zValidator("json", liveLocationSchema),
  async (c) => {
    const unavailable = requireDatabase(c);
    if (unavailable) return unavailable;

    const user = await getAuthenticatedAppUser(c);
    if (!user) return c.json({ error: "Authentication is required." }, 401);

    const session = await requireParticipantSession(c.req.param("id"), user.id);
    if (!session) return c.json({ error: "Live group not found." }, 404);

    const activeSession = await requireActiveSession(session.id);
    if (!activeSession) return c.json({ error: "Live group has ended." }, 410);

    const body = c.req.valid("json");
    const recordedAt = new Date(body.recordedAt);
    if (recordedAt.getTime() > Date.now() + 5_000 || recordedAt.getTime() < Date.now() - 120_000) {
      console.info("group_live_location_update", { result: "rejected", reason: "measurement_age", status: 422 });
      return c.json({ error: "Location measurement is outside the live window." }, 422);
    }
    const location = {
      latitude: body.latitude,
      longitude: body.longitude,
      altitudeM: body.altitudeM ?? null,
      accuracyM: body.accuracyM ?? null,
    };
    const activitySnapshot = {
      elapsedSeconds: body.elapsedSeconds,
      distanceM: body.distanceM,
      paceSecondsPerKM: body.paceSecondsPerKM ?? null,
    };

    // Consent is owned by join/leave, never by a delayed location checkpoint.
    // The predicate and write must be atomic with concurrent leave/finish.
    const checkpoint = await getPrismaClient().liveGroupParticipant.updateMany({
      where: { sessionId: session.id, userId: user.id, status: { in: ["active", "stale"] }, ...(body.sharingStartedAt ? { joinedAt: new Date(body.sharingStartedAt) } : { joinedAt: { lte: recordedAt } }), OR: [{ lastLocationAt: null }, { lastLocationAt: { lt: recordedAt } }], session: { status: "active", endedAt: null, expiresAt: { gt: new Date() }, activityEvent: { closedAt: null, status: { not: "cancelled" }, OR: [{ kind: { not: "adhoc" } }, { endsAt: { gt: new Date() } }] } } },
      data: {
        status: "active",
        leftAt: null,
        lastLocationAt: recordedAt,
        lastLocation: location,
        lastActivitySnapshot: activitySnapshot,
      },
    });

    if (checkpoint.count === 0) {
      const current = await getPrismaClient().liveGroupParticipant.findUnique({ where: { sessionId_userId: { sessionId: session.id, userId: user.id } } });
      // Duplicate and out-of-order checkpoints are successful no-ops within the same consent.
      if (current && ["active", "stale"].includes(current.status) && current.lastLocationAt && current.lastLocationAt >= recordedAt
        && (body.sharingStartedAt ? current.joinedAt.getTime() === new Date(body.sharingStartedAt).getTime() : current.joinedAt <= recordedAt)) {
        const updated = await getPrismaClient().liveGroupSession.findUniqueOrThrow({ where: { id: session.id }, include: { participants: true, activityEvent: true } });
        return c.json(groupRunPayload(updated, user.id));
      }
      console.info("group_live_location_update", { result: "rejected", reason: "not_sharing", status: 409 });
      return c.json({ error: "Location sharing is off." }, 409);
    }

    const updated = await getPrismaClient().liveGroupSession.findUniqueOrThrow({
      where: { id: session.id },
      include: { participants: true, activityEvent: true },
    });

    return c.json(groupRunPayload(updated, user.id));
  }
);

router.post("/group-runs/:id/participants/me/leave", async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);

  const session = await requireParticipantSession(c.req.param("id"), user.id);
  if (!session) return c.json({ error: "Live group not found." }, 404);

  await getPrismaClient().liveGroupParticipant.update({
    where: { sessionId_userId: { sessionId: session.id, userId: user.id } },
    data: {
      status: "left",
      leftAt: new Date(),
      lastLocationAt: null,
      lastLocation: Prisma.DbNull,
      lastActivitySnapshot: Prisma.DbNull,
    },
  });

  // Leaving an event live map opts out only this attendee. Keep the
  // event-scoped session open so a going attendee can opt back in later.
  const updated = (await refreshSessionStatus(session.id)) ?? session;

  void publishAbly(ablyChannel("group_run", session.id), "participant.changed", {}).catch(() => false);
  return c.json(groupRunPayload(updated, user.id));
});

router.post("/group-runs/:id/participants/me/finish", async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);

  const session = await requireParticipantSession(c.req.param("id"), user.id);
  if (!session) return c.json({ error: "Live group not found." }, 404);

  await getPrismaClient().liveGroupParticipant.update({
    where: { sessionId_userId: { sessionId: session.id, userId: user.id } },
    data: {
      status: "finished",
      leftAt: new Date(),
      lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull,
    },
  });

  const updated = (await refreshSessionStatus(session.id)) ?? session;

  void publishAbly(ablyChannel("group_run", session.id), "participant.changed", {}).catch(() => false);
  return c.json(groupRunPayload(updated, user.id));
});

async function requireParticipantSession(sessionId: string, userId: string) {
  const prisma = getPrismaClient();
  const session = await prisma.liveGroupSession.findFirst({
    where: { id: sessionId, participants: { some: { userId } } },
    include: { participants: true, activityEvent: true },
  });
  if (!session) return null;
  if (await eligibleActivityEvent(userId, session.activityEventId)) return session;
  // Parent authorization is authoritative even after an earlier transport opt-in.
  await prisma.liveGroupParticipant.updateMany({ where: { sessionId, userId }, data: {
    status: "left", leftAt: new Date(), lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull,
  } });
  console.info("group_live_access", { result: "revoked", reason: "event_ineligible", status: 404 });
  return null;
}

async function refreshSessionStatus(sessionId: string) {
  const prisma = getPrismaClient();
  const session = await prisma.liveGroupSession.findUnique({
    where: { id: sessionId },
    include: { participants: true, activityEvent: true },
  });
  if (!session) return null;
  if (session.status !== "active" || session.endedAt) return session;
  if (session.expiresAt > new Date()) return session;

  const now = new Date();
  await prisma.$transaction(async (transaction) => {
    // An older in-flight read must not expire a session another join renewed.
    const expired = await transaction.liveGroupSession.updateMany({
      where: { id: session.id, status: "active", endedAt: null, expiresAt: session.expiresAt },
      data: { status: "expired", endedAt: now },
    });
    if (expired.count > 0) {
      await transaction.liveGroupParticipant.updateMany({
        where: { sessionId: session.id, status: "active" },
        data: { status: "finished", leftAt: now },
      });
    }
  });
  return prisma.liveGroupSession.findUnique({
    where: { id: session.id },
    include: { participants: true, activityEvent: true },
  });
}

async function requireActiveSession(sessionId: string) {
  const session = await refreshSessionStatus(sessionId);
  if (!session || session.status !== "active" || session.endedAt || !activityEventCapabilities(session.activityEvent, session.activityEvent.creatorId).mapJoin) return null;
  return session;
}

function groupRunPayload(
  session: {
    id: string;
    activityEventId: string;
    activityEvent: { title: string; activityType: string | null; creatorId: string; kind: string; closedAt: Date | null; status: string; endsAt: Date };
    status: string;
    startedAt: Date;
    expiresAt: Date;
    endedAt: Date | null;
    participants: Array<{
      id: string;
      userId: string;
      displayName: string;
      status: string;
      joinedAt: Date;
      leftAt: Date | null;
      lastLocationAt: Date | null;
      lastLocation: unknown;
      lastActivitySnapshot: unknown;
    }>;
  },
  currentUserId: string
) {
  const now = Date.now();
  return {
    id: session.id,
    activityEventId: session.activityEventId,
    activityEventKind: session.activityEvent.kind,
    eventClosedAt: session.activityEvent.closedAt,
    capabilities: activityEventCapabilities(session.activityEvent, currentUserId),
    status: session.status,
    title: session.activityEvent.title,
    sport: session.activityEvent.activityType,
    creatorUserId: session.activityEvent.creatorId,
    currentUserId,
    startedAt: session.startedAt,
    expiresAt: session.expiresAt,
    endedAt: session.endedAt,
    participants: session.participants.map((participant) => {
      const lastLocationAt = participant.lastLocationAt;
      const stale =
        participant.status === "active" &&
        Boolean(lastLocationAt) &&
        now - (lastLocationAt?.getTime() ?? 0) > 60_000;
      return {
        id: participant.id,
        userId: participant.userId,
        displayName: participant.displayName,
        status: stale ? "stale" : participant.status,
        joinedAt: participant.joinedAt,
        leftAt: participant.leftAt,
        lastLocationAt,
        lastLocation: participant.lastLocation,
        lastActivitySnapshot: participant.lastActivitySnapshot,
      };
    }),
  };
}

export default router;

import { newSocialIndoorArea } from "../services/socialIndoorArea.js";
import { garminClientCanReadActivities } from "../services/garmin/rollout.js";
import { acceptsIndoorCorrections, retainedIndoorElevation, validIndoorElevation } from "../services/indoorCorrections.js";
import equipmentScan from "./equipmentScan.js";
import { orderedActivityPhotos } from "../services/activityPhotoOrder.js";
import { reconcileUploadedWorkout } from "../services/planning/workoutCompletion.js";
import { PerformedWorkoutConflictError } from "../services/planning/workoutIssuance.js";
import { lockPlanningUser } from "../services/planning/persistence.js";
import { eligibleActivityEvent, startEventParticipation } from "../services/activityEventParticipation.js";
import { Hono, type Context } from "hono";
import { bodyLimit } from "hono/body-limit";
import { rebuildGuideProfile } from "../services/guideProfile.js";
import { completeActivity } from "../services/activityCompletion.js";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { requireDatabase } from "../services/database.js";
import { getPrismaClient } from "../services/prisma.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { activityJournalSelect, saveActivityJournal } from "../services/activityJournal.js";
import { enqueueActivityCompletedEvent } from "../services/planning/planningService.js";
import { qualifyReferralFromActivity } from "../services/entitlements.js";
import type { AppEnv } from "../types/hono.js";
import { Prisma } from "@prisma/client";
import { deleteActivityPhotos } from "../services/activityPhotoStorage.js";
import { backfillActivityRecognitions } from "../services/recognition.js";
import { reconcileActivityToGroups } from "../services/groups.js";
import { decodeStoredActivityRoute, encodeActivityRoute, legacyGeoJSONToRoute } from "../services/activityRouteCodec.js";

import { activityFact, identityColumns } from "../services/statistics/facts.js";
import { aiEligibleActivityWhere, isDirectGarminActivity } from "../services/aiActivityPrivacy.js";
import { ActivityDogOwnershipError, activityDogs, activityDogSelect, activityDogSnapshots, saveActivityDogs } from "../services/activityDogs.js";

// Filter in SQL before pagination, including ID hydration and changed tombstones.
// The shared predicate recognizes both canonical import keys and JSON provenance.
function activityReadCompatibility(userId: string, capability: string | undefined): Prisma.ActivityWhereInput {
  return garminClientCanReadActivities(userId, capability) ? {} : aiEligibleActivityWhere();
}

const router = new Hono<AppEnv>();
router.route("/equipment-scan", equipmentScan);
const activityTypes = ["running", "cycling", "hiking", "walking", "swimming", "strength", "mobility"] as const;
const companionTypes = ["dog"] as const;
const MAX_ACTIVITY_ROUTE_POINTS = 100_000;
const ownerCacheControl = "private, no-store";

const safeJournalText = (maxLength: number) => z.string().max(maxLength).refine(
  // PostgreSQL text rejects NUL. A Unicode match also rejects unpaired surrogates.
  value => !/[\u0000\uD800-\uDFFF]/u.test(value),
);
const journalMutationSchema = z.object({
  baseRevision: z.number().int().min(0).max(2_147_483_646),
  mutationId: z.string().uuid().toLowerCase(),
  note: safeJournalText(50_000),
  tags: z.array(safeJournalText(500)).max(200),
}).strict();

function journalRejection(c: Context<AppEnv>, status: 400 | 401 | 404, error: string) {
  console.warn("activity_journal_request_rejected", { operation: "save", status });
  return c.json({ error }, status);
}

router.put("/:id/journal", bodyLimit({
  // Allow the maximum note and tag content even when JSON uses six-byte Unicode escapes.
  maxSize: 1_000_000,
  onError: c => {
    c.header("Cache-Control", ownerCacheControl);
    return journalRejection(c, 400, "Invalid activity journal.");
  },
}), async c => {
  c.header("Cache-Control", ownerCacheControl);
  const unavailable = requireDatabase(c);
  if (unavailable) {
    console.warn("activity_journal_request_rejected", { operation: "save", status: 503 });
    return unavailable;
  }

  try {
    const user = await getAuthenticatedAppUser(c);
    if (!user) return journalRejection(c, 401, "Authentication is required.");
    const input = journalMutationSchema.safeParse(await c.req.json<unknown>().catch(() => undefined));
    if (!input.success) return journalRejection(c, 400, "Invalid activity journal.");

    const activityId = c.req.param("id");
    const compatibility = activityReadCompatibility(user.id, c.req.header("X-Plainstride-Garmin-Capability"));
    const saved = await saveActivityJournal(getPrismaClient(), user.id, activityId, compatibility, input.data);
    if (!saved) return journalRejection(c, 404, "Not found");
    if (saved.changed) console.info("activity_journal_mutated", { schema_version: 1, operation: "save" });
    return c.json({ result: saved.result, journal: saved.journal });
  } catch (error) {
    console.error("activity_journal_request_failed", { operation: "save", status: 503,
      code: error instanceof Prisma.PrismaClientKnownRequestError ? error.code : "unexpected" });
    return c.json({ error: "Activity journal is temporarily unavailable." }, 503);
  }
});

router.get("/", async (c) => {
  c.header("Cache-Control", ownerCacheControl);
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const prisma = getPrismaClient();
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const query = z.object({
    limit: z.coerce.number().int().min(1).max(200).default(100),
    offset: z.coerce.number().int().min(0).default(0),
    cursor: z.string().max(512).optional(),
    ids: z.string().max(26_000).optional(),
    includeRoute: z.enum(["true", "false"]).default("true"),
  }).safeParse(c.req.query());
  if (!query.success) {
    console.warn("[activities] list rejected reason=invalid_pagination status=400");
    return c.json({ error: "Invalid activity pagination." }, 400);
  }
  const { limit, offset, cursor } = query.data;
  const selectedIDs = query.data.ids?.split(",");
  if (selectedIDs && (selectedIDs.length > 200 || selectedIDs.some(id => !id || id.length > 128))) {
    console.warn("[activities] list rejected reason=invalid_ids status=400");
    return c.json({ error: "Invalid activity IDs." }, 400);
  }
  let boundary: { startedAt: Date; id: string } | undefined;
  if (cursor) {
    try {
      const decoded = z.object({ startedAt: z.string().datetime(), id: z.string().min(1).max(128) })
        .parse(JSON.parse(Buffer.from(cursor, "base64url").toString("utf8")));
      boundary = { startedAt: new Date(decoded.startedAt), id: decoded.id };
    } catch {
      console.warn("[activities] list rejected reason=invalid_cursor status=400");
      return c.json({ error: "Invalid activity cursor." }, 400);
    }
  }
  const rows = await prisma.activity.findMany({
    where: {
      userId: user.id,
      ...activityReadCompatibility(user.id, c.req.header("X-Plainstride-Garmin-Capability")),
      ...(selectedIDs ? { id: { in: selectedIDs } } : {}),
      ...(boundary && !selectedIDs ? { OR: [
        { startedAt: { lt: boundary.startedAt } },
        { startedAt: boundary.startedAt, id: { lt: boundary.id } },
      ] } : {}),
    },
    include: { photos: { orderBy: { takenAt: "asc" } }, dogLinks: activityDogSelect, journal: { select: activityJournalSelect }, workoutCompletions: { include: { plannedWorkout: true, prescriptionRevision: true } } },
    orderBy: [{ startedAt: "desc" }, { id: "desc" }],
    take: limit + 1,
    skip: boundary ? 0 : offset,
  });
  const activities = rows.slice(0, limit);
  const last = activities.at(-1);
  return c.json({
    activities: activities.map(activity => serializeActivity(activity, query.data.includeRoute === "false")),
    hasMore: rows.length > limit,
    nextCursor: rows.length > limit && last
      ? Buffer.from(JSON.stringify({ startedAt: last.startedAt.toISOString(), id: last.id })).toString("base64url")
      : null,
  });
});

function serializeActivity(activity: Prisma.ActivityGetPayload<{ include: { photos: true; dogLinks: typeof activityDogSelect; journal: { select: typeof activityJournalSelect } } }> & {
  workoutCompletions?: { prescriptionRevision?: { snapshot: Prisma.JsonValue } | null; plannedWorkoutId: string; plannedWorkout: { planVersionId: string; status: string; durationSeconds: number } }[]
}, metadataOnly = false) {
  const completion = activity.workoutCompletions?.[0];
  const snapshot = completion?.prescriptionRevision?.snapshot as Record<string, unknown> | undefined;
  const effective = snapshot?.effectiveWorkout as { targetDurationSeconds?: number; steps?: { durationSeconds: number }[] } | undefined;
  const retainedDuration = typeof snapshot?.durationSeconds === "number" ? snapshot.durationSeconds
    : effective?.targetDurationSeconds ?? effective?.steps?.reduce((total, step) => total + step.durationSeconds, 0);
  return {
      id: activity.id,
      clientActivityId: activity.clientActivityId,
      completionPolicyVersion: "manual-completion-v1",
      completion: completion ? { activityId: activity.id, plannedWorkoutId: completion.plannedWorkoutId,
        planVersionId: completion.plannedWorkout.planVersionId, status: completion.plannedWorkout.status,
        prescribedDurationSeconds: retainedDuration && retainedDuration > 0 ? retainedDuration : completion.plannedWorkout.durationSeconds } : null,
      clientData: activity.clientData ?? emptyClientExtras(),
      journal: activity.deletedAt ? null : activity.journal,
      activityType: activity.type,
      title: activity.title ?? "Restored Run",
      reflection: activity.reflection,
      companionType: activity.companionType,
      dogs: activityDogSnapshots(activity.companionType, activity.dogLinks),
      startedAt: activity.startedAt,
      endedAt: activity.endedAt ?? new Date(activity.startedAt.getTime() + (activity.durationSecs ?? 1) * 1000),
      durationSecs: activity.durationSecs ?? 0,
      distanceM: activity.distanceM ?? 0,
      avgPace: activity.avgPace,
      elevationGainM: activity.elevationM,
      route: metadataOnly ? null : decodeStoredActivityRoute(activity.routeBlob, activity.routeMetadata),
      clientUpdatedAt: activity.clientUpdatedAt,
      deletedAt: activity.deletedAt,
      createdAt: activity.createdAt,
      updatedAt: activity.updatedAt,
      photos: orderedActivityPhotos(activity.photos, activity.clientData).map((photo) => ({
        id: photo.id,
        clientPhotoId: photo.clientPhotoId,
        thumbnailUrl: `/media/activity-photos/${photo.id}/thumbnail`,
        takenAt: photo.takenAt,
        paceAtShot: photo.paceAtShot,
        hrAtShot: photo.hrAtShot,
        distAtShot: photo.distAtShot,
        latitude: photo.lat,
        longitude: photo.lng,
        captureContext: photo.captureContext,
        byteSize: photo.byteSize,
        sha256: photo.sha256,
        createdAt: photo.createdAt,
        updatedAt: photo.updatedAt,
      })),

  };
}

router.post("/cached-changes", zValidator("json", z.object({ records: z.array(z.object({ id: z.string().max(128), updatedAt: z.string().datetime().nullable().optional() })).max(200) })), async c => {
  c.header("Cache-Control", ownerCacheControl);
  const unavailable = requireDatabase(c); if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const records = c.req.valid("json").records;
  if (!records.length) return c.json({ activities: [], hasMore: false, nextCursor: null });
  const activities = await getPrismaClient().activity.findMany({ where: { userId: user.id, ...activityReadCompatibility(user.id, c.req.header("X-Plainstride-Garmin-Capability")), OR: records.map(record => ({ id: record.id, ...(record.updatedAt ? { updatedAt: { gt: new Date(record.updatedAt) } } : {}) })) }, include: { photos: true, dogLinks: activityDogSelect, journal: { select: activityJournalSelect }, workoutCompletions: { include: { plannedWorkout: true, prescriptionRevision: true } } }, take: 200 });
  return c.json({ activities: activities.map(activity => serializeActivity(activity, true)), hasMore: false, nextCursor: null });
});

router.get("/:id", async (c) => {
  c.header("Cache-Control", ownerCacheControl);
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const prisma = getPrismaClient();
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const activity = await prisma.activity.findFirst({
    where: { id: c.req.param("id"), userId: user.id, deletedAt: null, ...activityReadCompatibility(user.id, c.req.header("X-Plainstride-Garmin-Capability")) },
    include: { photos: true, posts: true, dogLinks: activityDogSelect, journal: { select: activityJournalSelect } },
  });
  if (!activity) return c.json({ error: "Not found" }, 404);
  const { routeBlob, routeMetadata, dogLinks, ...activityWithoutRouteBlob } = activity;
  return c.json({
    ...activityWithoutRouteBlob,
    dogs: activityDogSnapshots(activity.companionType, dogLinks),
    photos: orderedActivityPhotos(activity.photos, activity.clientData),
    route: decodeStoredActivityRoute(routeBlob, routeMetadata),
  });
});

function emptyClientExtras() {
  return {
    guideNudge: "",
    walkingStepCount: null,
    healthMetrics: null,
    goal: null,
    energyKilocalories: null,
    source: { kind: "outbound", displayName: "Plainstride", deviceName: null, externalID: null, importedAt: null },
    gear: null,
    manualEdits: null,
    indoor: null,
    cadence: null,
    heartRateZones: null,
    recordingSession: null,
    activityEventID: null,
    followedRoute: null,
    recognitionBadgeIDs: [],
  };
}

function legacyClientData(activity: {
  clientActivityId: string | null;
  type: string;
  title: string | null;
  startedAt: Date;
  endedAt: Date | null;
  durationSecs: number | null;
  distanceM: number | null;
  elevationM: number | null;
  avgPace: number | null;
  avgHeartRate: number | null;
  companionType: string | null;
  routeBlob: Uint8Array | null;
  routeMetadata: unknown;
  reflection: unknown;
  createdAt: Date;
}) {
  if (!activity.clientActivityId) return null;
  const durationSecs = activity.durationSecs ?? 1;
  const decodedRoute = decodeStoredActivityRoute(activity.routeBlob, activity.routeMetadata);
  const routePoints = decodedRoute?.points ?? [];
  return {
    id: activity.clientActivityId,
    activityType: activity.type,
    title: activity.title ?? "Restored Run",
    guideNudge: "",
    reflection: activity.reflection,
    companionType: activity.companionType,
    createdAt: activity.createdAt,
    startedAt: activity.startedAt,
    endedAt: activity.endedAt ?? new Date(activity.startedAt.getTime() + durationSecs * 1000),
    durationSecs,
    distanceM: activity.distanceM ?? 0,
    avgPace: activity.avgPace,
    elevationGainM: activity.elevationM,
    healthMetrics: activity.avgHeartRate == null ? null : {
      averageHeartRateBPM: activity.avgHeartRate,
      maxHeartRateBPM: null,
      heartRateSampleCount: 0,
    },
    source: { kind: "outbound", displayName: "Plainstride" },
    route: routePoints.length < 2 ? null : {
      points: routePoints,
      elevationMetadata: decodedRoute?.elevationMetadata ?? null,
      visibility: decodedRoute?.visibility ?? "private",
    },
    photos: [],
  };
}

const createSchema = z.object({
  clientActivityId: z.string().min(1).max(128).optional(),
  syncSource: z.string().min(1).max(64).optional(),
  type: z.enum(activityTypes).default("running"),
  title: z.string().optional(),
  startedAt: z.string(),
  endedAt: z.string().optional(),
  durationSecs: z.number().optional(),
  distanceM: z.number().optional(),
  elevationM: z.number().optional(),
  avgPace: z.number().optional(),
  avgHeartRate: z.number().optional(),
  activityEventId: z.string().min(1).optional(),
  followedRouteId: z.string().min(1).max(128).optional(),
  followedRouteCompleted: z.boolean().optional(),
  energyKilocalories: z.number().int().nonnegative().optional(),
  companionType: z.enum(companionTypes).optional().nullable(),
  dogs: activityDogs.optional(),
  route: z
    .object({
      points: z
        .array(
          z.object({
            timestamp: z.string(),
            latitude: z.number().finite().min(-90).max(90),
            longitude: z.number().finite().min(-180).max(180),
            altitude: z.number().finite().optional().nullable(),
            verticalAccuracy: z.number().finite().optional().nullable(),
            startsNewSegment: z.boolean().optional(),
          })
        )
        .max(MAX_ACTIVITY_ROUTE_POINTS),
      visibility: z.string().optional().nullable(),
      elevationMetadata: z.object({
        algorithmVersion: z.string().min(1).max(64),
        provider: z.string().min(1).max(100),
        attributionText: z.string().min(1).max(200),
        attributionURL: z.string().url().max(500),
        modified: z.boolean(),
      }).optional().nullable(),
    })
    .optional()
    .nullable(),
  splits: z.any().optional(),
  reflection: z
    .object({
      title: z.string(),
      body: z.string(),
      highlight: z.string(),
      progressNote: z.string().optional().nullable(),
    })
    .optional()
    .nullable(),
  clientData: z.object({ photoOrder: z.array(z.string().uuid()).max(1000).optional(), performedWorkoutReference: z.unknown().optional(), plannedWorkoutCompletionQuality: z.enum(["completed", "feltEasy", "tooHard", "cutShort", "notCompleted"]).optional(), sessionEffortRating: z.number().int().min(1).max(10).nullable().optional() }).passthrough().transform(({ journal: _journal, ...clientData }) => clientData).optional(),
  clientUpdatedAt: z.string().datetime().optional(),
  recognitionContext: z.object({
    timeZoneIdentifier: z.string().trim().max(100),
    firstWeekday: z.number().int().min(1).max(7),
  }).optional(),
}).superRefine((body, context) => {
  if (body.dogs?.length && body.companionType !== "dog") {
    context.addIssue({ code: z.ZodIssueCode.custom, path: ["dogs"],
      message: "The outing must use dog companion context to link dogs." });
  }
  if (!validIndoorElevation(body.clientData, body)) {
    context.addIssue({ code: z.ZodIssueCode.custom, path: ["clientData", "indoor", "correctedTotals", "elevation"],
      message: "Indoor elevation correction must be a valid manual edit matching the canonical elevation total." });
  }
  if (body.followedRouteCompleted && !body.followedRouteId) {
    context.addIssue({
      code: z.ZodIssueCode.custom,
      path: ["followedRouteId"],
      message: "A followed route ID is required to record route completion.",
    });
  }
  if (body.followedRouteCompleted && !body.clientActivityId) {
    context.addIssue({
      code: z.ZodIssueCode.custom,
      path: ["clientActivityId"],
      message: "A client activity ID is required to record route completion idempotently.",
    });
  }
});

type ActivityRoutePayload = NonNullable<z.infer<typeof createSchema>["route"]>;

function normalizeRoute(route: ActivityRoutePayload | null | undefined) {
  // Older clients persist an empty SavedRoute for activities without usable
  // GPS (for example Apple Health imports and manual entries). Treat a route
  // with fewer than two points as absent instead of rejecting the activity.
  if (!route || route.points.length < 2) return undefined;

  return {
    type: "Feature",
    geometry: {
      type: "LineString",
      coordinates: route.points.map((point) => {
        if (point.altitude == null) {
          return [point.longitude, point.latitude];
        }
        return [point.longitude, point.latitude, point.altitude];
      }),
    },
    properties: {
      visibility: route.visibility ?? "private",
      timestamps: route.points.map((point) => point.timestamp),
      verticalAccuracy: route.points.map((point) => point.verticalAccuracy ?? null),
      segmentStarts: route.points.map((point) => point.startsNewSegment ?? false),
      elevationMetadata: route.elevationMetadata ?? null,
    },
  };
}

router.post("/", zValidator("json", createSchema), async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const prisma = getPrismaClient();
  const body = c.req.valid("json");
  const authenticatedUser = await getAuthenticatedAppUser(c);
  const resolvedUserId = authenticatedUser?.id;

  if (!resolvedUserId) {
    return c.json({ error: "Authentication is required." }, 401);
  }

  let resolvedFollowedRouteId: string | undefined;
  if (body.followedRouteId) {
    const followedRoute = await prisma.route.findFirst({
      where: {
        id: body.followedRouteId,
        OR: [{ visibility: "public" }, { ownerId: resolvedUserId }],
      },
      select: { id: true },
    });
    resolvedFollowedRouteId = followedRoute?.id;
  }

  const activityData = {
    clientActivityId: body.clientActivityId,
    syncSource: body.syncSource,
    type: body.type,
    title: body.title,
    startedAt: new Date(body.startedAt),
    endedAt: body.endedAt ? new Date(body.endedAt) : undefined,
    durationSecs: body.durationSecs,
    distanceM: body.distanceM,
    elevationM: body.elevationM,
    avgPace: body.avgPace,
    avgHeartRate: body.avgHeartRate,
    energyKilocalories: body.energyKilocalories,
    companionType: body.companionType,
    followedRouteId: resolvedFollowedRouteId,
    routeBlob: body.route ? encodeActivityRoute(body.route.points) : undefined,
    routeMetadata: body.route ? {
      visibility: body.route.visibility ?? "private",
      elevationMetadata: body.route.elevationMetadata ?? null,
    } as Prisma.InputJsonValue : undefined,
    splits: body.splits,
    reflection: body.reflection ?? undefined,
    clientData: body.clientData as Prisma.InputJsonValue | undefined,
    clientUpdatedAt: body.clientUpdatedAt ? new Date(body.clientUpdatedAt) : undefined,
    deletedAt: null,
    userId: resolvedUserId,
  };
  const dogSnapshots = body.companionType === null ? [] : body.dogs;

  const recording = body.clientData?.recordingSession as { sessionUUID?: unknown } | undefined;
  const sessionUUID = typeof recording?.sessionUUID === "string"
    && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(recording.sessionUUID)
    ? recording.sessionUUID.toLowerCase() : null;

  let activity;
  let wasCreated = false;
  let routeCompletionRecorded = false;
  let performedPlanId: string | undefined;
  let performedAssociationChanged = false;
  let reconciliation: { planningRevision: number; statisticsRevision: number; completion: {
    activityId: string; plannedWorkoutId: string; planVersionId: string; status: string; prescribedDurationSeconds: number;
  } | null } | undefined;
  const reconcilePerformed = async (transaction: Prisma.TransactionClient, saved: Prisma.ActivityGetPayload<{}>) => {
    const directGarmin = isDirectGarminActivity(saved);
    const result = directGarmin ? null : await reconcileUploadedWorkout(transaction, resolvedUserId, saved, body.clientData?.performedWorkoutReference);
    if (result) { performedPlanId = result.planId; performedAssociationChanged ||= result.changed; }
    // Capture acceptance and its exact association before this transaction commits.
    // A later live query could accidentally acknowledge a different concurrent state.
    const watermark = directGarmin
      ? await transaction.user.findUniqueOrThrow({ where: { id: resolvedUserId }, select: { planningStateRevision: true, statisticsRevision: true } })
      : await transaction.user.update({ where: { id: resolvedUserId },
        data: { planningStateRevision: { increment: 1 } }, select: { planningStateRevision: true, statisticsRevision: true } });
    const completion = directGarmin ? null : await transaction.workoutCompletion.findUnique({ where: { activityId: saved.id },
      include: { plannedWorkout: true, prescriptionRevision: true } });
    const snapshot = completion?.prescriptionRevision?.snapshot as Record<string, unknown> | undefined;
    const effective = snapshot?.effectiveWorkout as { targetDurationSeconds?: number; steps?: { durationSeconds: number }[] } | undefined;
    const retainedDuration = typeof snapshot?.durationSeconds === "number" ? snapshot.durationSeconds
      : effective?.targetDurationSeconds ?? effective?.steps?.reduce((total, step) => total + step.durationSeconds, 0);
    reconciliation = { planningRevision: watermark.planningStateRevision, statisticsRevision: watermark.statisticsRevision,
      completion: completion ? { activityId: saved.id, plannedWorkoutId: completion.plannedWorkoutId,
        planVersionId: completion.plannedWorkout.planVersionId, status: completion.plannedWorkout.status,
        prescribedDurationSeconds: retainedDuration && retainedDuration > 0 ? retainedDuration : completion.plannedWorkout.durationSeconds } : null };
    return transaction.activity.findUniqueOrThrow({ where: { id: saved.id } });
  };
  const createActivityWithSocialPost = () =>
    prisma.$transaction(async (transaction) => {
      // Lock order is user planning lock, then recording/import identity, then activity rows.
      await lockPlanningUser(transaction, resolvedUserId);
      const persist = async () => {
      const source = body.clientData?.source as { kind?: unknown; externalID?: unknown } | undefined;
      // Persisted provenance wins over client labels and recording identities.
      // Garmin imports and ordinary edits share this account planning lock.
      const byClientID = body.clientActivityId ? await transaction.activity.findUnique({
        where: { userId_clientActivityId: { userId: resolvedUserId, clientActivityId: body.clientActivityId } },
      }) : null;
      if (byClientID && isDirectGarminActivity(byClientID)) {
        return { ...await updateExistingActivity(byClientID.id, transaction), created: false };
      }
      if (source?.kind === "garmin") {
        const canonical = typeof source.externalID === "string" ? await transaction.activity.findFirst({
          where: { userId: resolvedUserId, importSourceKey: `garmin:${source.externalID}` },
        }) : null;
        if (!canonical || byClientID && byClientID.id !== canonical.id) throw new GarminUploadConflictError();
        return { ...await updateExistingActivity(canonical.id, transaction), created: false };
      }
      if (typeof source?.kind === "string" && typeof source.externalID === "string" && ["strava", "appleHealth", "garminViaHealth", "health_connect", "importedFile"].includes(source.kind)) {
        const sourceKey = `${source.kind}:${source.externalID}`;
        // Serialize same-source imports even when two offline devices chose different client IDs.
        await transaction.$queryRaw`SELECT 1::int AS locked FROM pg_advisory_xact_lock(hashtextextended(${resolvedUserId + ":" + sourceKey}, 0))`;
        const canonical = await transaction.activity.findFirst({ where: { userId: resolvedUserId, deletedAt: null, OR: [
          { importSourceKey: sourceKey },
          { AND: [{ clientData: { path: ["source", "kind"], equals: source.kind } }, { clientData: { path: ["source", "externalID"], equals: source.externalID } }] },
        ] }, orderBy: { createdAt: "asc" } });
        if (canonical) return { activity: canonical, routeCompletionRecorded: false, created: false };
      }
      if ((body.clientData?.source as { kind?: unknown } | undefined)?.kind === "outbound" && sessionUUID) {
        // Recovery or another save surface can choose a new local activity UUID
        // for an already-saved recording. Serialize by the recording identity.
        await transaction.$queryRaw`SELECT 1::int AS locked FROM pg_advisory_xact_lock(hashtextextended(${resolvedUserId + ":recording:" + sessionUUID}, 0))`;
        const canonical = await transaction.activity.findFirst({
          where: { userId: resolvedUserId, deletedAt: null, OR: [
            { recordingSessionID: sessionUUID },
            { clientData: { path: ["recordingSession", "sessionUUID"], equals: sessionUUID } },
            { clientData: { path: ["recordingSession", "sessionUUID"], equals: sessionUUID.toUpperCase() } },
          ] },
          orderBy: [
            { durationSecs: { sort: "desc", nulls: "last" } },
            { distanceM: { sort: "desc", nulls: "last" } },
            { createdAt: "asc" },
          ],
        });
        if (canonical) {
          if (body.clientActivityId && canonical.clientActivityId === body.clientActivityId) {
            const updated = await updateExistingActivity(canonical.id, transaction);
            return { ...updated, created: false };
          }
          const extras = canonical.clientData as Record<string, unknown> | null;
          const newer = !canonical.clientUpdatedAt || !body.clientUpdatedAt
            || new Date(body.clientUpdatedAt) >= canonical.clientUpdatedAt;
          const fuller = (body.durationSecs ?? 0) >= (canonical.durationSecs ?? 0)
            && (body.distanceM ?? 0) >= (canonical.distanceM ?? 0)
            && ((body.durationSecs ?? 0) > (canonical.durationSecs ?? 0)
              || (body.distanceM ?? 0) > (canonical.distanceM ?? 0));
          let resolved = canonical;
          if (canonical.followedRouteId && resolvedFollowedRouteId
            && canonical.followedRouteId !== resolvedFollowedRouteId) {
            throw new RouteAssociationConflictError("A saved activity cannot be reassigned to a different followed route.");
          }
          const hasAuthoritativeCorrection = acceptsIndoorCorrections(body.clientData, extras, body, canonical);
          if (newer && (hasAuthoritativeCorrection || fuller && !extras?.manualEdits)) {
            let acceptedData: Prisma.ActivityUncheckedUpdateInput;
            if (hasAuthoritativeCorrection) {
              // A correction is not a replacement recording: preserve richer Watch
              // timestamps, raw health, route, session and every unselected total.
              const incomingManual = body.clientData!.manualEdits as { editedAt: string; editedFields: string[] };
              const fields = new Set(incomingManual.editedFields);
              const incomingIndoor = body.clientData!.indoor as Record<string, unknown>;
              const priorIndoor = extras?.indoor && typeof extras.indoor === "object" ? extras.indoor as Record<string, unknown> : {};
              const priorCorrections = priorIndoor.correctedTotals && typeof priorIndoor.correctedTotals === "object" ? priorIndoor.correctedTotals as Record<string, unknown> : {};
              const incomingCorrections = incomingIndoor.correctedTotals as Record<string, unknown>;
              const corrections = { ...priorCorrections,
                originalDistanceM: priorCorrections.originalDistanceM ?? canonical.distanceM,
                originalElevationGainM: priorCorrections.originalElevationGainM ?? canonical.elevationM,
                originalDurationSecs: priorCorrections.originalDurationSecs ?? canonical.durationSecs,
                originalEnergyKilocalories: priorCorrections.originalEnergyKilocalories ?? canonical.energyKilocalories,
                ...Object.fromEntries([...fields].map(field => [field, incomingCorrections[field]])),
              };
              const priorFields = (extras?.manualEdits as { editedFields?: string[] } | undefined)?.editedFields ?? [];
              const distanceM = fields.has("distance") ? body.distanceM! : canonical.distanceM;
              const durationSecs = fields.has("duration") ? body.durationSecs! : canonical.durationSecs;
              acceptedData = {
                ...(fields.has("distance") ? { distanceM } : {}), ...(fields.has("duration") ? { durationSecs } : {}),
                ...(fields.has("calories") ? { energyKilocalories: body.energyKilocalories } : {}),
                ...(fields.has("elevation") ? { elevationM: body.elevationM } : {}),
                ...(fields.has("distance") || fields.has("duration") ? { avgPace: distanceM && durationSecs ? durationSecs * 1000 / distanceM : null } : {}),
                clientUpdatedAt: activityData.clientUpdatedAt,
                clientData: { ...extras, indoor: { ...incomingIndoor, ...priorIndoor, isIndoor: true,
                  workoutLocation: priorIndoor.workoutLocation ?? incomingIndoor.workoutLocation ?? null, correctedTotals: corrections },
                  manualEdits: { editedAt: incomingManual.editedAt, editedFields: [...new Set([...priorFields, ...fields])] } } as Prisma.InputJsonValue,
              };
            } else {
              acceptedData = { ...activityData, clientActivityId: canonical.clientActivityId,
                followedRouteId: canonical.followedRouteId ?? resolvedFollowedRouteId };
            }
            resolved = await transaction.activity.update({ where: { id: canonical.id }, data: acceptedData });
            if (!hasAuthoritativeCorrection) await saveActivityDogs(transaction, resolvedUserId, resolved.id, dogSnapshots);
            const facts = activityFact(resolved);
            await transaction.activity.update({ where: { id: resolved.id }, data: {
              statisticsFacts: facts as unknown as Prisma.InputJsonValue,
              ...identityColumns(facts), updatedAt: resolved.updatedAt,
            } });
            await transaction.user.update({ where: { id: resolvedUserId }, data: { statisticsRevision: { increment: 1 } } });
          }
          const extended = resolved !== canonical;
          if (resolvedFollowedRouteId && !resolved.followedRouteId) {
            resolved = await transaction.activity.update({ where: { id: resolved.id }, data: { followedRouteId: resolvedFollowedRouteId } });
          }
          if (body.followedRouteCompleted && resolvedFollowedRouteId) {
            await recordRouteCompletion(transaction, resolved.id, resolvedFollowedRouteId);
          }
          console.info("activity_recording_identity", { result: extended ? "extended" : "reused" });
          return {
            activity: resolved, created: false,
            routeCompletionRecorded: body.followedRouteCompleted === true && resolvedFollowedRouteId != null,
          };
        }
      }
      const createdActivity = await transaction.activity.create({
        data: activityData,
      });
      await saveActivityDogs(transaction, resolvedUserId, createdActivity.id, dogSnapshots);
      const createdFacts = activityFact(createdActivity);
      await transaction.activity.update({ where: { id: createdActivity.id }, data: { statisticsFacts: createdFacts as unknown as Prisma.InputJsonValue, ...identityColumns(createdFacts), updatedAt: createdActivity.updatedAt } });
      await transaction.user.update({ where: { id: resolvedUserId }, data: { statisticsRevision: { increment: 1 } } });
      await transaction.post.create({
        data: {
          userId: resolvedUserId,
          activityId: createdActivity.id,
          indoorArea: newSocialIndoorArea(createdActivity.clientData),
          visibility: "connections",
        },
      });
      if (body.followedRouteCompleted && resolvedFollowedRouteId) {
        await recordRouteCompletion(transaction, createdActivity.id, resolvedFollowedRouteId);
      }
      return {
        activity: createdActivity,
        created: true,
        routeCompletionRecorded: body.followedRouteCompleted === true && resolvedFollowedRouteId != null,
      };
      };
      const result = await persist();
      return { ...result, activity: isDirectGarminActivity(result.activity) ? result.activity : await reconcilePerformed(transaction, result.activity) };
    });

  const updateExistingActivity = (existingActivityId: string, transaction?: Prisma.TransactionClient) => {
    const update = async (transaction: Prisma.TransactionClient) => {
      await lockPlanningUser(transaction, resolvedUserId);
      const existing = await transaction.activity.findUniqueOrThrow({
        where: { id: existingActivityId },
      });
      if (isDirectGarminActivity(existing)) {
        // History edits may not change importer-owned identity or resurrect a
        // tombstone. Equal/older (or unversioned) retries retain accepted data.
        const incomingUpdatedAt = activityData.clientUpdatedAt;
        let saved = existing;
        if (!existing.deletedAt && (!existing.clientUpdatedAt || incomingUpdatedAt && incomingUpdatedAt > existing.clientUpdatedAt)) {
          const prior = existing.clientData as Record<string, unknown> | null;
          const extras = { ...prior };
          for (const key of ["gear", "manualEdits", "photoOrder"]) {
            if (body.clientData && key in body.clientData) extras[key] = body.clientData[key];
          }
          const trustedSource = prior?.source as { kind?: unknown } | undefined;
          extras.source = trustedSource?.kind === "garmin" ? trustedSource : {
            kind: "garmin", displayName: "Garmin Connect", externalID: existing.importSourceKey?.slice("garmin:".length),
            deviceName: null, importedAt: existing.createdAt.toISOString(),
          };
          extras.guideNudge = typeof prior?.guideNudge === "string" ? prior.guideNudge : "";
          extras.recognitionBadgeIDs = [];
          for (const key of ["performedWorkoutReference", "plannedWorkoutCompletionQuality", "recordingSession", "activityEventID", "followedRoute"]) extras[key] = null;
          saved = await transaction.activity.update({ where: { id: existing.id }, data: {
            title: activityData.title, startedAt: activityData.startedAt, endedAt: activityData.endedAt,
            durationSecs: activityData.durationSecs, distanceM: activityData.distanceM,
            elevationM: activityData.elevationM, avgPace: activityData.avgPace, reflection: activityData.reflection,
            clientUpdatedAt: incomingUpdatedAt, clientData: extras as Prisma.InputJsonValue,
          } });
          const facts = activityFact(saved);
          await transaction.activity.update({ where: { id: saved.id }, data: {
            statisticsFacts: facts as unknown as Prisma.InputJsonValue, updatedAt: saved.updatedAt,
          } });
          await transaction.user.update({ where: { id: resolvedUserId }, data: { statisticsRevision: { increment: 1 } } });
        }
        console.info("garmin_activity_edit_result", { schema_version: 1, result: saved === existing ? "retained" : "updated" });
        return { activity: await reconcilePerformed(transaction, saved), routeCompletionRecorded: false };
      }
      if ((body.clientData?.source as { kind?: unknown } | undefined)?.kind === "garmin") throw new GarminUploadConflictError();
      if (
        existing.followedRouteId
        && resolvedFollowedRouteId
        && existing.followedRouteId !== resolvedFollowedRouteId
      ) {
        throw new RouteAssociationConflictError("A saved activity cannot be reassigned to a different followed route.");
      }

      const incomingUpdatedAt = body.clientUpdatedAt ? new Date(body.clientUpdatedAt) : null;
      const isIncomingOlder = existing.clientUpdatedAt
        && incomingUpdatedAt
        && existing.clientUpdatedAt > incomingUpdatedAt;
      const retainedElevation = retainedIndoorElevation(body.clientData, existing.clientData, body, existing);
      const updatedData = retainedElevation ? { ...activityData, ...retainedElevation.totals,
        clientData: retainedElevation.clientData as Prisma.InputJsonValue } : activityData;
      let updatedActivity = existing;
      if (isIncomingOlder) {
        if (resolvedFollowedRouteId && !existing.followedRouteId) {
          const associated = await transaction.activity.updateMany({
            where: {
              id: existing.id,
              followedRouteId: null,
            },
            data: { followedRouteId: resolvedFollowedRouteId },
          });
          if (associated.count === 0) {
            throw new RouteAssociationConflictError("A saved activity cannot be reassigned to a different followed route.");
          }
          updatedActivity = await transaction.activity.findUniqueOrThrow({ where: { id: existing.id } });
        }
      } else if (!resolvedFollowedRouteId) {
        updatedActivity = await transaction.activity.update({
          where: { id: existing.id },
          data: updatedData,
        });
      } else {
        const updated = await transaction.activity.updateMany({
          where: {
            id: existing.id,
            OR: [{ followedRouteId: null }, { followedRouteId: resolvedFollowedRouteId }],
          },
          data: updatedData,
        });
        if (updated.count === 0) {
          throw new RouteAssociationConflictError("A saved activity cannot be reassigned to a different followed route.");
        }
        updatedActivity = await transaction.activity.findUniqueOrThrow({ where: { id: existing.id } });
      }

      if (!isIncomingOlder) await saveActivityDogs(transaction, resolvedUserId, updatedActivity.id, dogSnapshots);
      if (body.followedRouteCompleted && resolvedFollowedRouteId) {
        await recordRouteCompletion(transaction, updatedActivity.id, resolvedFollowedRouteId);
      }
      const updatedFacts = activityFact(updatedActivity);
      await transaction.activity.update({ where: { id: updatedActivity.id }, data: { statisticsFacts: updatedFacts as unknown as Prisma.InputJsonValue, ...identityColumns(updatedFacts), updatedAt: updatedActivity.updatedAt } });
      await transaction.user.update({ where: { id: resolvedUserId }, data: { statisticsRevision: { increment: 1 } } });
      updatedActivity = await reconcilePerformed(transaction, updatedActivity);
      return {
        activity: updatedActivity,
        routeCompletionRecorded: body.followedRouteCompleted === true && resolvedFollowedRouteId != null,
      };
    };
    return transaction ? update(transaction) : prisma.$transaction(update);
  };

  try {
    if (body.clientActivityId) {
      const uniqueActivity = {
        userId_clientActivityId: {
          userId: resolvedUserId,
          clientActivityId: body.clientActivityId,
        },
      } as const;
      const existing = await prisma.activity.findUnique({ where: uniqueActivity });

      const isRecordingUpload = (body.clientData?.source as { kind?: unknown } | undefined)?.kind === "outbound" && sessionUUID;
      if (existing && !isRecordingUpload) {
        const result = await updateExistingActivity(existing.id);
        activity = result.activity;
        routeCompletionRecorded = result.routeCompletionRecorded;
      } else {
        try {
          const result = await createActivityWithSocialPost();
          activity = result.activity;
          routeCompletionRecorded = result.routeCompletionRecorded;
          wasCreated = result.created;
        } catch (error) {
          if (!(error instanceof Prisma.PrismaClientKnownRequestError) || error.code !== "P2002") {
            throw error;
          }
          const racedActivity = await prisma.activity.findUnique({ where: uniqueActivity });
          if (!racedActivity) throw error;
          const result = await updateExistingActivity(racedActivity.id);
          activity = result.activity;
          routeCompletionRecorded = result.routeCompletionRecorded;
        }
      }
    } else {
      const result = await createActivityWithSocialPost();
      activity = result.activity;
      routeCompletionRecorded = result.routeCompletionRecorded;
      wasCreated = result.created;
    }
  } catch (error) {
    if (error instanceof ActivityDogOwnershipError) {
      console.info("[activities] dog association rejected reason=unavailable status=409");
      return c.json({ error: "A dog profile is unavailable.", code: "activity_dog_unavailable" }, 409);
    }
    if (error instanceof GarminUploadConflictError) {
      console.info("garmin_activity_edit_result", { schema_version: 1, result: "untrusted_source" });
      return c.json({ error: "Direct Garmin uploads require an existing imported activity.", code: "garmin_import_required" }, 409);
    }
    if (error instanceof PerformedWorkoutConflictError) {
      console.info("[planning] performed_workout_validation", { operation: "activity_upsert", category: error.category });
      return c.json({ error: error.message, code: error.code }, 409);
    }
    if (error instanceof RouteAssociationConflictError || error instanceof RouteCompletionConflictError) {
      return c.json({ error: error.message }, 409);
    }
    throw error;
  }

  const directGarmin = isDirectGarminActivity(activity);
  if (!directGarmin && wasCreated) {
    await completeActivity({
      rebuildProfile: () => rebuildGuideProfile(resolvedUserId),
      enqueuePlanning: () => enqueueActivityCompletedEvent(resolvedUserId, activity.id, performedPlanId),
    });
    await qualifyReferralFromActivity(prisma, resolvedUserId, activity.durationSecs).catch((error) => {
      console.error("[rewards] referral qualification failed", { error });
    });
  }

  if (!directGarmin && !wasCreated && performedAssociationChanged) {
    await completeActivity({ rebuildProfile: async () => {}, enqueuePlanning: () => enqueueActivityCompletedEvent(resolvedUserId, activity.id, performedPlanId) });
  }

  if (!directGarmin && body.activityEventId && await eligibleActivityEvent(resolvedUserId, body.activityEventId)) {
    const existing = await prisma.activityEventParticipant.findUnique({ where: { activityEventId_userId: { activityEventId: body.activityEventId, userId: resolvedUserId } } });
    if (!existing?.startedAt) await startEventParticipation(resolvedUserId, body.activityEventId, activity.startedAt);
    await prisma.$transaction(async (transaction) => {
      await transaction.activityEventParticipant.updateMany({
        where: { activityEventId: body.activityEventId, userId: resolvedUserId, startedAt: { not: null } },
        data: { recordedActivityId: activity.id, outcome: "completed", resolvedAt: new Date(), voiceEndedAt: new Date() },
      });

      const [goingCount, unresolvedCount] = await Promise.all([
        transaction.activityEventParticipant.count({
          where: { activityEventId: body.activityEventId, startedAt: { not: null } },
        }),
        transaction.activityEventParticipant.count({
          where: { activityEventId: body.activityEventId, startedAt: { not: null }, outcome: null },
        }),
      ]);
      if (goingCount > 0 && unresolvedCount === 0) {
        await transaction.activityEvent.updateMany({
          where: { id: body.activityEventId, endsAt: { lte: new Date() }, status: { notIn: ["completed", "cancelled"] } },
          data: { status: "completed" },
        });
      }
    });
  }

  if (!directGarmin) await backfillActivityRecognitions(
    resolvedUserId,
    body.recognitionContext?.timeZoneIdentifier,
    body.recognitionContext?.firstWeekday,
  );
  const groupContributions = directGarmin ? [] : await reconcileActivityToGroups(resolvedUserId, activity.id).catch((error) => {
    console.error("[group] activity contribution failed", { activityId: activity.id, error });
    return [];
  });

  return c.json(
    {
      id: activity.id,
      clientActivityId: activity.clientActivityId,
      status: wasCreated ? "created" : "updated",
      uploadedAt: activity.updatedAt,
      serverUpdatedAt: activity.updatedAt,
      followedRouteId: activity.followedRouteId,
      routeCompletionRecorded,
      followedRouteUnavailable: body.followedRouteId != null && resolvedFollowedRouteId == null,
      groupContributions,
      reconciliation,
    },
    wasCreated ? 201 : 200
  );
});

class GarminUploadConflictError extends Error {}
class RouteAssociationConflictError extends Error {}
class RouteCompletionConflictError extends Error {}

async function recordRouteCompletion(
  transaction: Prisma.TransactionClient,
  activityId: string,
  routeId: string
) {
  const activity = await transaction.activity.findUnique({
    where: { id: activityId },
    select: { followedRouteId: true },
  });
  if (activity?.followedRouteId !== routeId) {
    throw new RouteCompletionConflictError("The activity is not associated with this followed route.");
  }
  const inserted = await transaction.routeCompletion.createMany({
    data: [{ activityId, routeId }],
    skipDuplicates: true,
  });
  if (inserted.count === 0) {
    const existing = await transaction.routeCompletion.findUnique({
      where: { activityId },
      select: { routeId: true },
    });
    if (existing?.routeId !== routeId) {
      throw new RouteCompletionConflictError("This activity already completed a different route.");
    }
    return;
  }
  await transaction.route.update({
    where: { id: routeId },
    data: { completionCount: { increment: 1 } },
  });
}

router.delete("/:id", async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);

  const prisma = getPrismaClient();
  const activity = await prisma.activity.findFirst({
    where: {
      userId: user.id,
      OR: [{ id: c.req.param("id") }, { clientActivityId: c.req.param("id") }],
    },
  });
  if (!activity) return c.json({ status: "deleted" });

  const photos = await prisma.photo.findMany({ where: { activityId: activity.id }, select: { storageKey: true } });
  await deleteActivityPhotos(photos.map((photo) => photo.storageKey));
  await prisma.photo.deleteMany({ where: { activityId: activity.id } });

  const directGarmin = isDirectGarminActivity(activity);
  const deleted = await prisma.$transaction(async (transaction) => {
    await lockPlanningUser(transaction, user.id);
    if (!directGarmin) await transaction.activityEventParticipant.updateMany({
      where: { recordedActivityId: activity.id },
      data: { recordedActivityId: null, outcome: null, resolvedAt: null },
    });
    await transaction.user.update({ where: { id: user.id }, data: { statisticsRevision: { increment: 1 } } });
    const tombstone = await transaction.activity.update({
      where: { id: activity.id },
      data: { deletedAt: new Date(), clientData: undefined },
    });
    await transaction.measurementPhoto.deleteMany({ where: { userId: user.id, activityId: activity.id } });
    await transaction.activityJournal.deleteMany({ where: { activityId: activity.id } });
    return tombstone;
  });
  if (!directGarmin) await reconcileActivityToGroups(user.id, activity.id, true).catch((error) => {
    console.error("[group] activity deletion reconciliation failed", { activityId: activity.id, error });
  });
  return c.json({ status: "deleted", id: deleted.id, deletedAt: deleted.deletedAt });
});

export default router;

import { createHash } from "node:crypto";
import { z } from "zod";
import { Prisma, type PrismaClient } from "@prisma/client";
import { activityFact, identityColumns } from "../statistics/facts.js";
import { lockPlanningUser } from "../planning/persistence.js";

// Garmin Activity API 2.1, sections 4.1 and 6.1. Unknown vendor fields are
// deliberately discarded rather than persisted as an unbounded health payload.
const identifier = z.union([z.string().min(1).max(256), z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER)]).transform(String);
const nonnegative = z.number().finite().nonnegative();
const durationSeconds = z.number().int().positive().max(2147483647);
const summary = z.object({
  userId: z.string().min(1).max(256), summaryId: identifier, activityId: identifier.optional(),
  activityType: z.string().min(1).max(100), activityName: z.string().max(500).optional(),
  startTimeInSeconds: z.number().int().min(0).max(253402214400),
  startTimeOffsetInSeconds: z.number().int().min(-86400).max(86400).optional(),
  durationInSeconds: durationSeconds,
  distanceInMeters: nonnegative.optional(), totalElevationGainInMeters: nonnegative.optional(),
  averagePaceInMinutesPerKilometer: nonnegative.optional(),
  averageSpeedInMetersPerSecond: nonnegative.optional(),
  averageHeartRateInBeatsPerMinute: z.number().int().min(1).max(300).optional(),
  maxHeartRateInBeatsPerMinute: z.number().int().min(1).max(300).optional(),
  activeKilocalories: z.number().int().nonnegative().max(2147483647).optional(),
  deviceName: z.string().max(200).optional(),
});
// Garmin Activity API §6.3: timer duration is measured timer time, excluding
// pauses. Accept it only when the canonical summary duration is absent. Moving
// and clock durations have different semantics and must not substitute for it.
function measuredDuration(value: unknown) {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return value;
  const item = value as Record<string, unknown>;
  if (item.durationInSeconds !== undefined) return value;
  const timer = durationSeconds.safeParse(item.timerDurationInSeconds);
  return timer.success ? { ...item, durationInSeconds: timer.data } : value;
}
const timedSummary = z.preprocess(measuredDuration, summary);
// Receipt-only contract: a valid summary with no timing measurements cannot
// become an activity. Keep importer duration required; never infer a metric.
export const garminReceiptSummary = z.preprocess((value, context) => {
  const measured = measuredDuration(value);
  if (typeof measured !== "object" || measured === null || Array.isArray(measured)) return measured;
  const item = measured as Record<string, unknown>;
  if (item.durationInSeconds === undefined && ["elapsedTimeInSeconds", "movingDurationInSeconds", "timerDurationInSeconds", "clockDurationInSeconds"].some(field => Object.hasOwn(item, field))) {
    // Preserve rejection of malformed timer fields and unsupported clock/moving
    // substitutes. Only genuinely absent timing may be acknowledged as skipped.
    context.addIssue({ code: z.ZodIssueCode.invalid_type, path: ["durationInSeconds"], expected: "number", received: "undefined", fatal: true });
    return z.NEVER;
  }
  return measured;
}, summary.extend({ durationInSeconds: durationSeconds.optional() }));

// Activity API §6.3 places identity outside the summary. Only selected summary
// metrics survive parsing; samples, coordinates and other detail fields do not.
const detail = z.object({
  userId: summary.shape.userId, summaryId: identifier, activityId: identifier,
  summary: z.preprocess(measuredDuration, summary.omit({ userId: true, summaryId: true, activityId: true }).extend({
    userId: summary.shape.userId.optional(), activityId: identifier.optional(),
  })),
}).superRefine((item, context) => {
  if (item.summary.userId !== undefined && item.summary.userId !== item.userId)
    context.addIssue({ code: z.ZodIssueCode.custom, path: ["summary", "userId"], message: "Provider identity mismatch" });
  if (item.summary.activityId !== undefined && item.summary.activityId !== item.activityId)
    context.addIssue({ code: z.ZodIssueCode.custom, path: ["summary", "activityId"], message: "Activity identity mismatch" });
});
export const garminActivityDetailsEnvelope = z.object({ activityDetails: z.array(detail).min(1).max(100) });
export const garminActivityEnvelope = z.object({ activities: z.array(timedSummary).min(1).max(100) });

export function normalizeGarminPush(payload: unknown, providerUserId: string, importedAt = new Date()) {
  const parsed = garminActivityEnvelope.parse(payload);
  // Validate the whole batch before any write; a caller cannot associate a
  // delivery from another Garmin account with this fixture principal.
  if (parsed.activities.some(item => item.userId !== providerUserId)) throw new GarminImportError("identity_mismatch");
  return parsed.activities.map(item => {
    if (item.activityType !== "RUNNING") return null;
    const externalID = createHash("sha256").update(JSON.stringify([item.userId, item.activityId ?? item.summaryId])).digest("hex");
    const startedAt = new Date(item.startTimeInSeconds * 1000);
    // Canonical pace is seconds/km. Derive from the persisted totals whenever
    // distance is positive so contradictory vendor aggregates cannot disagree
    // with the duration and distance shown by native clients.
    const avgPace = item.distanceInMeters != null && item.distanceInMeters > 0
      ? item.durationInSeconds * 1000 / item.distanceInMeters
      : item.averagePaceInMinutesPerKilometer != null && item.averagePaceInMinutesPerKilometer > 0
        ? item.averagePaceInMinutesPerKilometer * 60
        : item.averageSpeedInMetersPerSecond ? 1000 / item.averageSpeedInMetersPerSecond : null;
    return {
      clientActivityId: externalID.slice(0, 8) + "-" + externalID.slice(8, 12) + "-5" + externalID.slice(13, 16) + "-a" + externalID.slice(17, 20) + "-" + externalID.slice(20, 32),
      syncSource: "garmin-local-fixture", clientUpdatedAt: importedAt, type: "running", title: item.activityName ?? "Garmin Run",
      startedAt, endedAt: new Date(startedAt.getTime() + item.durationInSeconds * 1000),
      durationSecs: item.durationInSeconds, distanceM: item.distanceInMeters ?? null,
      elevationM: item.totalElevationGainInMeters ?? null, avgPace,
      avgHeartRate: item.averageHeartRateInBeatsPerMinute ?? null, energyKilocalories: item.activeKilocalories ?? null,
      clientData: {
        guideNudge: "", walkingStepCount: null, goal: null, gear: null, manualEdits: null,
        indoor: null, cadence: null, heartRateZones: null, recordingSession: null,
        activityEventID: null, followedRoute: null, recognitionBadgeIDs: [],
        // ActivityHealthMetrics requires a sample count even for summary-only
        // imports. Zero means no raw samples imported, not absent average HR.
        healthMetrics: item.averageHeartRateInBeatsPerMinute != null || item.maxHeartRateInBeatsPerMinute != null ? {
          averageHeartRateBPM: item.averageHeartRateInBeatsPerMinute ?? null,
          maxHeartRateBPM: item.maxHeartRateInBeatsPerMinute ?? null,
          heartRateSampleCount: 0,
        } : null,
        energyKilocalories: item.activeKilocalories ?? null,
        source: { kind: "garmin", displayName: "Garmin Connect", externalID, deviceName: item.deviceName ?? null, importedAt: importedAt.toISOString() },
      },
    };
  });
}

export class GarminImportError extends Error {
  constructor(public readonly category: "identity_mismatch") { super(category); }
}

// Local-only caller: deliberately bypasses the normal upload orchestration,
// which rebuilds guidance and queues planning. No AI, social or completion work.
export async function importGarminPush(prisma: PrismaClient, userId: string, providerUserId: string, payload: unknown) {
  const rows = normalizeGarminPush(payload, providerUserId);
  return prisma.$transaction(async tx => {
    await lockPlanningUser(tx, userId);
    return persistGarminRows(tx, userId, rows);
  });
}

export async function persistGarminRows(tx: Prisma.TransactionClient, userId: string, rows: ReturnType<typeof normalizeGarminPush>, production = false) {
    const results: { status: "created" | "duplicate" | "unsupported"; id?: string }[] = [];
    for (const row of rows) {
      if (!row) { results.push({ status: "unsupported" }); continue; }
      const importSourceKey = `garmin:${row.clientData.source.externalID}`;
      const existing = await tx.activity.findFirst({ where: { userId, importSourceKey } });
      // Tombstones also deduplicate: replay cannot resurrect a user deletion.
      if (existing) { results.push({ status: "duplicate", id: existing.id }); continue; }
      const saved = await tx.activity.create({ data: { ...row, syncSource: production ? "garmin-connect" : row.syncSource, userId, importSourceKey } });
      const facts = activityFact(saved);
      await tx.activity.update({ where: { id: saved.id }, data: { statisticsFacts: facts as unknown as Prisma.InputJsonValue, ...identityColumns(facts), updatedAt: saved.updatedAt } });
      await tx.user.update({ where: { id: userId }, data: { statisticsRevision: { increment: 1 } } });
      results.push({ status: "created", id: saved.id });
    }
    return results;
}

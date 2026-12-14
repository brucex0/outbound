import { createHash } from "node:crypto";
import { z } from "zod";
import type { PrismaClient } from "@prisma/client";
import { GarminCipher, GarminExportGuardFailure, GarminProviderFailure, type GarminProduction } from "./production.js";
import { lockPlanningUser } from "../planning/persistence.js";
import { issueWorkout } from "../planning/workoutIssuance.js";
import type { StandaloneWorkoutCatalogItem } from "../../data/standaloneWorkouts.js";

const inlineCourse = z.object({
  name: z.string().trim().min(1).max(128),
  activityType: z.enum(["running", "walking", "cycling", "hiking"]),
  coordinates: z.unknown().refine(value => Array.isArray(value) && value.length >= 2 && value.length <= 10000, "Expected 2–10000 coordinates").pipe(z.array(z.union([
    z.tuple([z.number().finite().min(-180).max(180), z.number().finite().min(-90).max(90)]),
    z.tuple([z.number().finite().min(-180).max(180), z.number().finite().min(-90).max(90), z.number().finite()]),
  ])).min(2).max(10000)),
}).strict();
export const garminExportInput = z.union([
  z.object({ kind: z.enum(["course", "workout"]), sourceId: z.string().min(1).max(160), reverse: z.boolean().optional() }).strict(),
  z.object({ kind: z.literal("course"), reverse: z.boolean().optional(), course: inlineCourse }).strict(),
]);
export class GarminExportError extends Error {
  constructor(readonly code: "unsupported" | "changed" | "unknown" | "unavailable") { super(code); }
}
const fingerprint = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex");
const identifier = z.union([z.number().int().positive().safe(), z.string().regex(/^\d+$/)]).transform(String);
type Receipt = { providerId: string; date?: string };

/** Published routes retain Activity.type; generated routes can use short sport names. */
function garminCourseActivityType(activityType: string) {
  switch (activityType) {
    case "run": case "running": return "RUNNING";
    case "walk": case "walking": case "hiking": return "HIKING";
    case "bike": case "cycling": return "ROAD_CYCLING";
    default: throw new GarminExportError("unsupported");
  }
}

/** Inline geometry is canonical forward order; direction is applied only here.
 * Missing altitude breaks an elevation pair rather than inventing a sample. */
export function garminInlineCourse(course: z.infer<typeof inlineCourse>, reverse = false) {
  const points = reverse ? [...course.coordinates].reverse() : course.coordinates;
  let distance = 0, elevationGain = 0, elevationLoss = 0;
  for (let i = 1; i < points.length; i++) {
    const a = points[i - 1]!, b = points[i]!;
    const rad = Math.PI / 180;
    const h = Math.sin((b[1] - a[1]) * rad / 2) ** 2
      + Math.cos(a[1] * rad) * Math.cos(b[1] * rad) * Math.sin((b[0] - a[0]) * rad / 2) ** 2;
    distance += 12_742_000 * Math.asin(Math.sqrt(Math.min(1, h)));
    if (a[2] != null && b[2] != null) {
      const delta = b[2] - a[2];
      if (delta > 0) elevationGain += delta; else elevationLoss -= delta;
    }
  }
  if (distance <= 0 || ![distance, elevationGain, elevationLoss].every(Number.isFinite)) throw new GarminExportError("unsupported");
  return { courseName: course.name, distance, elevationGain, elevationLoss,
    activityType: garminCourseActivityType(course.activityType), coordinateSystem: "WGS84",
    geoPoints: points.map(([longitude, latitude, elevation]) => ({ latitude, longitude, ...(elevation != null ? { elevation } : {}) })) };
}

/** Preserve explicit time/distance phases and absolute pace. RPE is an instruction,
 * never a fabricated Garmin pace/HR target. Unsupported execution fails closed. */
export function garminWorkout(effective: StandaloneWorkoutCatalogItem) {
  if (effective.sport !== "run" || !effective.steps.length || effective.steps.length > 50) throw new GarminExportError("unsupported");
  if (effective.targetDistanceMeters != null) {
    const coveredDistance = effective.guideInstructions.segments.reduce((sum, segment) => sum + (segment.trigger.type === "distance" ? segment.trigger.endMeters - segment.trigger.startMeters : 0), 0);
    if (Math.abs(coveredDistance - effective.targetDistanceMeters) > 1) throw new GarminExportError("unsupported");
  }
  const steps = effective.steps.map((step, index) => {
    const segment = effective.guideInstructions.segments[index];
    if (!segment || segment.id !== step.id) throw new GarminExportError("unsupported");
    const distance = segment.trigger.type === "distance" ? segment.trigger.endMeters - segment.trigger.startMeters : null;
    const seconds = segment.trigger.type === "elapsed_time" ? segment.trigger.endSeconds - segment.trigger.startSeconds : null;
    const durationValue = distance ?? seconds;
    if (!durationValue || !Number.isFinite(durationValue) || durationValue <= 0) throw new GarminExportError("unsupported");
    const pace = step.coachingTarget?.pace;
    if (pace && (pace.reference !== "absolute" || !pace.targetSecondsPerKilometer)) throw new GarminExportError("unsupported");
    const target = pace?.targetSecondsPerKilometer;
    if (target && (target <= pace!.fasterToleranceSeconds || target <= 0)) throw new GarminExportError("unsupported");
    const description = [step.label, step.detail, `Effort ${segment.effort.rpeMin}–${segment.effort.rpeMax}/10`, segment.instruction].filter(Boolean).join(". ");
    if (description.length > 512) throw new GarminExportError("unsupported");
    return { type: "WorkoutStep", stepOrder: index + 1,
      intensity: step.coachingTarget?.phase === "warmup" ? "WARMUP" : step.coachingTarget?.phase === "cooldown" ? "COOLDOWN" : step.coachingTarget?.phase === "recovery" ? "RECOVERY" : "ACTIVE",
      description, durationType: distance != null ? "DISTANCE" : "TIME", durationValue,
      targetType: target ? "PACE" : "OPEN",
      ...(target ? { targetValueLow: 1000 / (target + (pace!.slowerToleranceSeconds ?? pace!.fasterToleranceSeconds)), targetValueHigh: 1000 / (target - pace!.fasterToleranceSeconds) } : {}) };
  });
  return { workoutName: effective.title.slice(0, 128), description: "Sent from Plainstride. Effort cues are in the step instructions.", sport: "RUNNING", workoutProvider: "Plainstride", workoutSourceId: "Plainstride", segments: [{ segmentOrder: 1, sport: "RUNNING", steps }] };
}

export class GarminExports {
  constructor(private db: PrismaClient, private provider: GarminProduction, private cipher: GarminCipher) {}
  async send(userId: string, input: z.infer<typeof garminExportInput>) {
    // Validate even when invoked outside the HTTP adapter. No malformed input may
    // reach credentials, receipts, or provider writes.
    input = garminExportInput.parse(input);
    const scope = await this.provider.exportAccess(userId, input.kind === "course" ? "COURSE_IMPORT" : "WORKOUT_IMPORT");
    const payload = await this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      if (input.kind === "course") {
        if ("course" in input) return { data: garminInlineCourse(input.course, input.reverse), date: undefined };
        const route = await tx.route.findFirst({ where: { id: input.sourceId, status: "active", OR: [{ ownerId: userId }, { visibility: "public" }] } });
        if (!route) throw new GarminExportError("unsupported");
        const activityType = garminCourseActivityType(route.activityType);
        const geometry = z.object({ type: z.literal("LineString"), coordinates: z.array(z.tuple([z.number().min(-180).max(180), z.number().min(-90).max(90)]).rest(z.number())).min(2).max(10000) }).parse(route.geometry);
        const points = input.reverse ? [...geometry.coordinates].reverse() : geometry.coordinates;
        return { data: { courseName: route.name.slice(0, 128), distance: route.distanceM, elevationGain: route.elevationGainM ?? 0, elevationLoss: 0, activityType, coordinateSystem: "WGS84", geoPoints: points.map(([longitude, latitude, elevation]) => ({ latitude, longitude, ...(elevation != null ? { elevation } : {}) })) }, date: undefined };
      }
      const row = await tx.plannedWorkout.findFirst({ where: { id: input.sourceId, userId, status: "planned", modality: "run" }, include: { blocks: true } });
      if (!row || row.blocks.some(b => (b.repeats ?? 1) > 1 || b.restSeconds)) throw new GarminExportError("unsupported");
      const issued = await issueWorkout(tx, userId, row.id);
      const revision = issued && await tx.workoutPrescriptionRevision.findUnique({ where: { id: issued.issuanceId } });
      if (!revision) throw new GarminExportError("unsupported");
      const effective = (revision.snapshot as unknown as { effectiveWorkout: StandaloneWorkoutCatalogItem }).effectiveWorkout;
      return { data: garminWorkout(effective), date: row.scheduledDate.toISOString().slice(0, 10) };
    });
    // Inline receipts retain only an opaque content identity, never names,
    // coordinates or a caller-selected identifier. Account/provider
    // scope and durable ambiguous-write handling are shared with canonical sends.
    const sourceKey = "course" in input
      ? `course:inline:${fingerprint({ course: input.course, reverse: input.reverse === true })}`
      : `${input.kind}:${input.sourceId}:${input.reverse === true ? "reverse" : "forward"}`;
    const revision = fingerprint(payload);
    let receipt = await this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      const existing = await tx.garminExport.findUnique({ where: { userId_sourceKey_providerHash: { userId, sourceKey, providerHash: scope.providerHash } } });
      if (existing) {
        if (existing.state === "rejected") {
          return { row: await tx.garminExport.update({ where: { id: existing.id }, data: { state: "creating", revision } }), claimed: true };
        }
        if (existing.revision !== revision) throw new GarminExportError("changed");
        return { row: existing, claimed: false };
      }
      const row = await tx.garminExport.create({ data: { userId, sourceKey, providerHash: scope.providerHash, revision, state: "creating" } });
      return { row, claimed: true };
    });
    const purpose = `export:${userId}:${receipt.row.id}`;
    if (receipt.row.state === "complete") return this.result(input.kind, "already_sent");
    if (!receipt.claimed && receipt.row.state === "creating") throw new GarminExportError("unknown");
    let saved = receipt.row.encryptedReceipt ? this.cipher.open<Receipt>(receipt.row.encryptedReceipt, purpose) : undefined;
    if (receipt.claimed) {
      // The durable creating claim survives provider errors and response loss. Never
      // blindly retry creation: Garmin does not document an idempotency key.
      let response: unknown;
      try {
        response = await this.provider.exportRequest(userId, scope, input.kind === "course" ? "/training-api/courses/v1/course" : "/workoutportal/workout/v2", { method: "POST", body: JSON.stringify(payload.data) });
      } catch (error) {
        if (error instanceof GarminExportGuardFailure || error instanceof GarminProviderFailure && error.definitelyRejected) {
          await this.db.garminExport.update({ where: { id: receipt.row.id }, data: { state: "rejected" } });
        }
        throw error;
      }
      const parsed = z.object(input.kind === "course" ? { courseId: identifier } : { workoutId: identifier }).parse(response);
      const providerId = String("courseId" in parsed ? parsed.courseId : parsed.workoutId);
      saved = { providerId, date: payload.date };
      receipt = { claimed: true, row: await this.db.garminExport.update({ where: { id: receipt.row.id }, data: { state: input.kind === "course" ? "complete" : "created", encryptedReceipt: this.cipher.seal(saved, purpose) } }) };
    }
    if (input.kind === "course") return this.result(input.kind, "sent");
    if (!saved?.date) throw new GarminExportError("unknown");
    // Reconcile all previous schedule attempts (including response/persistence loss)
    // before any POST. A successful empty read is required before the first POST.
    const schedules = z.array(z.object({ workoutId: identifier, date: z.string(), scheduleId: identifier })).parse(await this.provider.exportRequest(userId, scope, `/training-api/schedule?startDate=${saved.date}&endDate=${saved.date}`, { method: "GET" }));
    if (schedules.some(item => item.workoutId === saved!.providerId && item.date === saved!.date)) {
      await this.db.garminExport.update({ where: { id: receipt.row.id }, data: { state: "complete" } });
      return this.result(input.kind, "sent");
    }
    // An unknown prior schedule result is never recreated automatically: read
    // visibility may lag Garmin's write. The user can safely retry reconciliation.
    if (receipt.row.state === "scheduling") throw new GarminExportError("unknown");
    const claim = await this.db.garminExport.updateMany({ where: { id: receipt.row.id, state: "created" }, data: { state: "scheduling" } });
    if (claim.count !== 1) throw new GarminExportError("unknown");
    try {
      await this.provider.exportRequest(userId, scope, "/training-api/schedule/", { method: "POST", body: JSON.stringify({ workoutId: Number(saved.providerId), date: saved.date }) });
    } catch (error) {
      if (error instanceof GarminExportGuardFailure || error instanceof GarminProviderFailure && error.definitelyRejected) {
        await this.db.garminExport.update({ where: { id: receipt.row.id }, data: { state: "created" } });
      }
      throw error;
    }
    await this.db.garminExport.update({ where: { id: receipt.row.id }, data: { state: "complete" } });
    return this.result(input.kind, "sent");
  }
  private result(kind: string, result: string) {
    console.info(JSON.stringify({ event: "garmin_export_result", schema_version: 1, kind, result }));
    return { result };
  }
}

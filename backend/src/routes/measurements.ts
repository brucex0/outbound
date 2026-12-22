import { Prisma } from "@prisma/client";
import { Hono, type Context } from "hono";
import { bodyLimit } from "hono/body-limit";
import { z } from "zod";
import { rateLimit } from "../middleware/rateLimit.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { requireDatabase } from "../services/database.js";
import { hasSavedEquipmentCorrection } from "../services/indoorCorrections.js";
import { maximumMeasurementBase64Length, maximumMeasurementJPEGBytes, normalizeMeasurementJPEG } from "../services/measurementJPEG.js";
import { measurementPhotoPurposes, purgeExpiredMeasurementPhotos, replaceMeasurementPhoto, stageMeasurementPhoto } from "../services/measurementPhotos.js";
import { lockPlanningUser } from "../services/planning/persistence.js";
import { getPrismaClient } from "../services/prisma.js";
import { createWeighIn, findWeighIn, listWeighIns, measurementDate, measurementUUID, updateWeighIn, weightGrams, WeighInMutationError } from "../services/weighIns.js";
import type { AppEnv } from "../types/hono.js";

type MeasurementEnv = { Variables: AppEnv["Variables"] & { measurementUserId: string } };
const privateCacheControl = "private, no-store";
const errors = {
  authentication_required: [401, "Authentication is required."],
  invalid_request: [400, "The measurement request is invalid."],
  invalid_image: [400, "The photo could not be decoded."],
  unsupported_image: [415, "The photo must be a JPEG within supported dimensions."],
  image_too_large: [413, "The photo is too large."],
  request_too_large: [413, "The measurement request is too large."],
  measurement_photo_id_conflict: [409, "This upload ID is already in use."],
  measurement_photo_not_found: [404, "Photo not found."],
  weigh_in_not_found: [404, "Weigh-in not found."],
  weigh_in_create_conflict: [409, "An earlier version of this weigh-in was already saved."],
  day_conflict: [409, "This day already has a weigh-in."],
  weigh_in_stale_revision: [412, "This weigh-in has changed."],
  weigh_in_revision_required: [428, "The current weigh-in revision is required."],
  activity_not_found: [404, "Activity not found."],
  equipment_photo_ineligible: [409, "The activity does not have supported indoor corrections."],
  measurement_unavailable: [503, "Measurements are temporarily unavailable."],
} as const;

type MeasurementErrorCode = keyof typeof errors;
class MeasurementError extends Error {
  constructor(readonly code: MeasurementErrorCode) { super(code); }
}

function problem(c: Context<MeasurementEnv>, operation: string, code: MeasurementErrorCode) {
  const [status, error] = errors[code];
  // Reads can legitimately find no optional attachment or race a removal.
  if (c.req.method !== "GET" || code !== "measurement_photo_not_found") {
    console.warn("measurement_request_rejected", { operation, method: c.req.method, code, status });
  }
  return c.json({ error, code }, status);
}

function measurementRouter(operation: string) {
  const router = new Hono<MeasurementEnv>();
  router.use("*", async (c, next) => {
    c.header("Cache-Control", privateCacheControl);
    const unavailable = requireDatabase(c);
    if (unavailable) {
      console.warn("measurement_request_rejected", { operation, code: "database_unavailable", status: 503 });
      return unavailable;
    }
    const user = await getAuthenticatedAppUser(c);
    if (!user) return problem(c, operation, "authentication_required");
    c.set("measurementUserId", user.id);
    await next();
  });
  router.onError((error, c) => {
    if (error instanceof WeighInMutationError || error instanceof MeasurementError) return problem(c, operation, error.code);
    console.error("measurement_request_failed", { operation,
      code: error instanceof Prisma.PrismaClientKnownRequestError ? error.code : "unexpected", status: 503 });
    return c.json({ error: errors.measurement_unavailable[1], code: "measurement_unavailable" }, 503);
  });
  return router;
}

async function readJSON(c: Context<MeasurementEnv>) {
  try { return await c.req.json<unknown>(); }
  catch {
    // Invalid request JSON is diagnosed by the shared error handler without logging the body.
    throw new MeasurementError("invalid_request");
  }
}

function imageResponse(jpeg: Buffer) {
  return new Response(new Uint8Array(jpeg), { headers: {
    "Content-Type": "image/jpeg", "Cache-Control": privateCacheControl, "X-Content-Type-Options": "nosniff",
  } });
}

function weighInRevision(c: Context<MeasurementEnv>): number {
  const header = c.req.header("If-Match");
  if (!header) throw new MeasurementError("weigh_in_revision_required");
  const match = /^"([1-9][0-9]{0,9})"$/.exec(header);
  if (!match || Number(match[1]) > 2_147_483_647) throw new MeasurementError("invalid_request");
  return Number(match[1]);
}

const rangeSchema = z.object({
  from: measurementDate.optional(), to: measurementDate.optional(), before: measurementDate.optional(),
  limit: z.string().regex(/^[0-9]{1,3}$/).transform(Number).pipe(z.number().int().min(1).max(100)).optional().transform(limit => limit ?? 100),
}).strict();
const createSchema = z.object({ id: measurementUUID, measuredOn: measurementDate, weightGrams, photoUploadId: measurementUUID.optional() }).strict();
const changeSchema = z.object({ measuredOn: measurementDate.optional(), weightGrams: weightGrams.optional(),
  photoUploadId: measurementUUID.nullish() }).strict().refine(value => Object.keys(value).length > 0);

export const weighIns = measurementRouter("weigh_ins");
weighIns.get("/", async c => {
  const range = rangeSchema.safeParse(c.req.query());
  if (!range.success) return problem(c, "weigh_in_list", "invalid_request");
  return c.json(await listWeighIns(getPrismaClient(), c.get("measurementUserId"), range.data));
});
weighIns.post("/", bodyLimit({ maxSize: 2048, onError: c => problem(c, "weigh_in_create", "request_too_large") }), async c => {
  const input = createSchema.safeParse(await readJSON(c));
  if (!input.success) return problem(c, "weigh_in_create", "invalid_request");
  const saved = await createWeighIn(getPrismaClient(), c.get("measurementUserId"), input.data);
  if (saved.created) console.info("weigh_in_mutated", { schema_version: 1, operation: "create" });
  return c.json(saved.entry, saved.created ? 201 : 200, { ETag: `"${saved.entry.revision}"` });
});
weighIns.get("/:id", async c => {
  const id = measurementUUID.safeParse(c.req.param("id"));
  if (!id.success) return problem(c, "weigh_in_read", "invalid_request");
  const entry = await findWeighIn(getPrismaClient(), c.get("measurementUserId"), id.data);
  return c.json(entry, 200, { ETag: `"${entry.revision}"` });
});
weighIns.patch("/:id", bodyLimit({ maxSize: 2048, onError: c => problem(c, "weigh_in_update", "request_too_large") }), async c => {
  const id = measurementUUID.safeParse(c.req.param("id"));
  const input = changeSchema.safeParse(await readJSON(c));
  if (!id.success || !input.success) return problem(c, "weigh_in_update", "invalid_request");
  const entry = await updateWeighIn(getPrismaClient(), c.get("measurementUserId"), id.data, weighInRevision(c), input.data);
  console.info("weigh_in_mutated", { schema_version: 1, operation: "update" });
  return c.json(entry!, 200, { ETag: `"${entry!.revision}"` });
});
weighIns.delete("/:id", async c => {
  const id = measurementUUID.safeParse(c.req.param("id"));
  if (!id.success) return problem(c, "weigh_in_delete", "invalid_request");
  await updateWeighIn(getPrismaClient(), c.get("measurementUserId"), id.data, weighInRevision(c), null);
  console.info("weigh_in_mutated", { schema_version: 1, operation: "delete" });
  return c.body(null, 204);
});
weighIns.get("/:id/photo", async c => {
  const id = measurementUUID.safeParse(c.req.param("id"));
  if (!id.success) return problem(c, "weigh_in_photo", "invalid_request");
  const photo = await getPrismaClient().measurementPhoto.findFirst({ where: {
    userId: c.get("measurementUserId"), weighInId: id.data, weighIn: { measuredOn: { not: null } },
  }, select: { jpeg: true } });
  if (!photo) return problem(c, "weigh_in_photo", "measurement_photo_not_found");
  return imageResponse(photo.jpeg);
});

const uploadSchema = z.object({ clientPhotoId: measurementUUID, purpose: z.enum(measurementPhotoPurposes), base64: z.string().min(1) }).strict();
export const measurementPhotos = measurementRouter("measurement_photo_upload");
measurementPhotos.post("/",
  rateLimit({ name: "measurement-photo-upload", limit: 30, windowMs: 60_000, key: "identity" }),
  bodyLimit({ maxSize: maximumMeasurementBase64Length + 2048, onError: c => problem(c, "measurement_photo_upload", "image_too_large") }),
  async c => {
    const input = uploadSchema.safeParse(await readJSON(c));
    if (!input.success) return problem(c, "measurement_photo_upload", "invalid_request");
    const { clientPhotoId, purpose, base64 } = input.data;
    if (base64.length > maximumMeasurementBase64Length) return problem(c, "measurement_photo_upload", "image_too_large");
    const data = Buffer.from(base64, "base64");
    if (data.length > maximumMeasurementJPEGBytes) return problem(c, "measurement_photo_upload", "image_too_large");
    if (!data.length || data.toString("base64") !== base64) return problem(c, "measurement_photo_upload", "invalid_image");
    let jpeg: Buffer | null;
    try { jpeg = await normalizeMeasurementJPEG(data); }
    catch { return problem(c, "measurement_photo_upload", "invalid_image"); }
    if (!jpeg) return problem(c, "measurement_photo_upload", "unsupported_image");
    if (jpeg.length > maximumMeasurementJPEGBytes) return problem(c, "measurement_photo_upload", "image_too_large");
    const db = getPrismaClient();
    // Keep request-path cleanup bounded. The independent sweep also runs without upload traffic.
    await purgeExpiredMeasurementPhotos(db).catch(error => {
      console.warn("measurement_request_failed", { operation: "purge_expired_photos", code: error instanceof Prisma.PrismaClientKnownRequestError ? error.code : "unexpected" });
    });
    const savedId = await stageMeasurementPhoto(db, c.get("measurementUserId"), clientPhotoId, purpose, jpeg);
    if (!savedId) return problem(c, "measurement_photo_upload", "measurement_photo_id_conflict");
    return c.json({ photoId: savedId });
  });

const equipmentPhotoSchema = z.object({ photoUploadId: measurementUUID.nullable() }).strict();
const activityIdSchema = z.string().min(1).max(128);
function activeActivity(userId: string, id: string): Prisma.ActivityWhereInput {
  const clientIds = measurementUUID.safeParse(id).success ? [id, id.toUpperCase(), id.toLowerCase()] : [id];
  return { userId, deletedAt: null, OR: [{ id }, { clientActivityId: { in: clientIds } }] };
}
export const equipmentDisplay = measurementRouter("equipment_display");
equipmentDisplay.put("/:activityId", bodyLimit({ maxSize: 2048, onError: c => problem(c, "equipment_photo_update", "request_too_large") }), async c => {
  const id = activityIdSchema.safeParse(c.req.param("activityId"));
  const input = equipmentPhotoSchema.safeParse(await readJSON(c));
  if (!id.success || !input.success) return problem(c, "equipment_photo_update", "invalid_request");
  const photoId = input.data.photoUploadId;
  const userId = c.get("measurementUserId");
  await getPrismaClient().$transaction(async tx => {
    // The activity deletion and update paths take the same lock before changing canonical state.
    await lockPlanningUser(tx, userId);
    await tx.$queryRaw`SELECT 1 FROM "User" WHERE "id" = ${userId} FOR KEY SHARE`;
    const activity = await tx.activity.findFirst({ where: activeActivity(userId, id.data), select: {
      id: true, type: true, clientData: true, distanceM: true, durationSecs: true, elevationM: true, energyKilocalories: true,
    } });
    if (!activity) throw new MeasurementError("activity_not_found");
    if (photoId && (!["running", "walking", "hiking", "cycling"].includes(activity.type)
      || !hasSavedEquipmentCorrection(activity.clientData, activity))) {
      throw new MeasurementError("equipment_photo_ineligible");
    }
    if (!await replaceMeasurementPhoto(tx, userId, { activityId: activity.id }, photoId)) {
      throw new MeasurementError("measurement_photo_not_found");
    }
  });
  return c.body(null, 204);
});
equipmentDisplay.get("/:activityId", async c => {
  const id = activityIdSchema.safeParse(c.req.param("activityId"));
  if (!id.success) return problem(c, "equipment_photo_read", "invalid_request");
  const userId = c.get("measurementUserId");
  const photo = await getPrismaClient().measurementPhoto.findFirst({
    where: { userId, activity: activeActivity(userId, id.data) }, select: { jpeg: true },
  });
  if (!photo) return problem(c, "equipment_photo_read", "measurement_photo_not_found");
  return imageResponse(photo.jpeg);
});

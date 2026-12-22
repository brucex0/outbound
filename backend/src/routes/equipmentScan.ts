import { randomUUID } from "node:crypto";
import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import type { AppEnv } from "../types/hono.js";
import { rateLimit } from "../middleware/rateLimit.js";
import { aiFailure } from "../services/aiReliability/structuredGeneration.js";
import { maximumMeasurementJPEGBytes, normalizeMeasurementJPEG } from "../services/measurementJPEG.js";
import { equipmentTypes, scanBodyScale, scanEquipment, type EquipmentType } from "../services/equipmentScan.js";
const router = new Hono<AppEnv>();
const maximumBytes = maximumMeasurementJPEGBytes;
router.use("*", async (c, next) => {
  const requestId = randomUUID(); c.header("X-Request-ID", requestId);
  if (!c.get("auth")) return c.json({ error: { code: "authentication_required", requestId } }, 401);
  await next();
});
router.use("*", rateLimit({ name: "equipment-scan", limit: 6, windowMs: 60000, errorResponse: requestId => ({ error: { code: "rate_limited", requestId } }) }));
router.use("*", bodyLimit({ maxSize: maximumBytes + 16384, onError: c => c.json({ error: { code: "image_too_large", requestId: c.res.headers.get("X-Request-ID") } }, 413) }));
router.post("/", async c => {
  const requestId = c.res.headers.get("X-Request-ID")!;
  const fail = (code: string, status: 400 | 413 | 415 | 503 | 504) => {
    console.warn(JSON.stringify({ event: "equipment_scan_failed", code, status }));
    return c.json({ error: { code, requestId } }, status);
  };
  let image: Buffer;
  let type: EquipmentType | "body_scale";
  try {
    if (!c.req.header("Content-Type")?.toLowerCase().startsWith("multipart/form-data;")) return fail("invalid_request", 400);
    const form = await c.req.formData();
    if (form.getAll("image").length !== 1 || form.getAll("type").length !== 1) return fail("invalid_request", 400);
    const file = form.get("image");
    const candidate = form.get("type");
    if (typeof candidate !== "string" || (candidate !== "body_scale" && !Object.hasOwn(equipmentTypes, candidate))
      || !file || typeof file === "string") return fail("invalid_request", 400);
    type = candidate as typeof type;
    const allowedFields = type === "body_scale" ? ["image", "type", "allowCloudReading"] : ["image", "type"];
    if ([...form.keys()].some(key => !allowedFields.includes(key))) return fail("invalid_request", 400);
    if (type === "body_scale") {
      c.header("Cache-Control", "private, no-store");
      const consent = form.getAll("allowCloudReading");
      if (consent.length !== 1 || consent[0] !== "true") return fail("cloud_reading_consent_required", 400);
    }
    if (file.size > maximumBytes) return fail("image_too_large", 413);
    if (file.type !== "image/jpeg") return fail("unsupported_image", 415);
    const normalized = await normalizeMeasurementJPEG(Buffer.from(await file.arrayBuffer()));
    if (!normalized) return fail("unsupported_image", 415);
    image = normalized;
  } catch { return fail("invalid_image", 400); }
  try {
    if (type === "body_scale") {
      const result = await scanBodyScale(image, c.req.raw.signal);
      return c.json({ contractVersion: "scale-scan-v1", requestId, type, ...result });
    }
    const result = await scanEquipment(image, type, c.req.raw.signal);
    return c.json({ contractVersion: "equipment-scan-v1", requestId, type, ...result });
  } catch (error) {
    if (c.req.raw.signal.aborted) return new Response(null, { status: 499 });
    const failure = aiFailure(error);
    return fail(failure.category === "timeout" ? "scan_timeout" : "scan_unavailable", failure.category === "timeout" ? 504 : 503);
  }
});
export default router;

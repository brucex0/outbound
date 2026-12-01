import { randomUUID } from "node:crypto";
import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import sharp from "sharp";
import type { AppEnv } from "../types/hono.js";
import { rateLimit } from "../middleware/rateLimit.js";
import { aiFailure } from "../services/aiReliability/structuredGeneration.js";
import { equipmentTypes, scanEquipment, type EquipmentType } from "../services/equipmentScan.js";
const router = new Hono<AppEnv>();
const maximumBytes = 4 * 1024 * 1024;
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
  let image: Buffer; let type: EquipmentType;
  try {
    if (!c.req.header("Content-Type")?.toLowerCase().startsWith("multipart/form-data;")) return fail("invalid_request", 400);
    const form = await c.req.formData();
    if (form.getAll("image").length !== 1 || form.getAll("type").length !== 1) return fail("invalid_request", 400); const file = form.get("image"); const candidate = form.get("type");
    if (typeof candidate !== "string" || !Object.hasOwn(equipmentTypes, candidate) || !file || typeof file === "string" || [...form.keys()].some(key => !["image", "type"].includes(key))) return fail("invalid_request", 400);
    type = candidate as EquipmentType;
    if (file.size > maximumBytes) return fail("image_too_large", 413);
    if (file.type !== "image/jpeg") return fail("unsupported_image", 415);
    image = Buffer.from(await file.arrayBuffer());
    const decoded = sharp(image, { limitInputPixels: 16_000_000, failOn: "warning" });
    const metadata = await decoded.metadata();
    if (metadata.format !== "jpeg" || !metadata.width || !metadata.height || metadata.width < 64 || metadata.height < 64 || metadata.width > 8192 || metadata.height > 8192) return fail("unsupported_image", 415);
    // Decode validates image data, auto-orients all EXIF/mirrored variants, strips metadata and bounds model input.
    image = await decoded.autoOrient().resize({ width: 2048, height: 2048, fit: "inside", withoutEnlargement: true }).jpeg({ quality: 90 }).toBuffer();
  } catch { return fail("invalid_image", 400); }
  try {
    const result = await scanEquipment(image, type, c.req.raw.signal);
    return c.json({ contractVersion: "equipment-scan-v1", requestId, type, ...result });
  } catch (error) {
    if (c.req.raw.signal.aborted) return new Response(null, { status: 499 });
    const failure = aiFailure(error);
    return fail(failure.category === "timeout" ? "scan_timeout" : "scan_unavailable", failure.category === "timeout" ? 504 : 503);
  }
});
export default router;

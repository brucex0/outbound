import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { ZodError } from "zod";
import { GarminDeliveryService, garminValidationIssues, trustedGarminIngress } from "../services/garmin/delivery.js";
import { garminConfig } from "../services/garmin/production.js";
import { getPrismaClient } from "../services/prisma.js";
const router = new Hono();
router.use("*", bodyLimit({ maxSize: 1_048_576 }));
router.use("*", async (c, next) => {
  if (!trustedGarminIngress(c.req.header("X-Plainstride-Garmin-Ingress"))) return c.json({ error: "Unauthorized" }, 401);
  await next();
});
for (const kind of ["activities", "deregistrations", "userPermissionsChange"] as const) {
  router.post(`/${kind === "userPermissionsChange" ? "user-permissions" : kind}`, async c => {
    const config = garminConfig();
    if (!config || (kind === "activities" && !config.importEnabled)) return c.json({ error: "Garmin import unavailable" }, 503);
    let payload: unknown;
    try {
      payload = await c.req.json();
      await new GarminDeliveryService(getPrismaClient(), config).receive(payload, kind);
      return c.body(null, 200);
    } catch (error) {
      const invalid = error instanceof SyntaxError || error instanceof ZodError;
      console.warn(JSON.stringify({ event: "garmin_operation_failed", operation: "receive", category: invalid ? "invalid_payload" : "persistence",
        ...(error instanceof ZodError ? { issues: garminValidationIssues(error, payload) } : {}) }));
      return c.json({ error: "Garmin delivery not accepted" }, invalid ? 400 : 503);
    }
  });
}
// Scheduler calls through the authenticated trusted gateway. There is no
// fire-and-forget promise after HTTP acknowledgment on Cloud Run.
router.post("/process", async c => {
  const config = garminConfig();
  if (!config?.importEnabled) return c.json({ error: "Garmin import unavailable" }, 503);
  try { return c.json({ scanned: await new GarminDeliveryService(getPrismaClient(), config).process() }); }
  catch { console.warn("[garmin] operation failed", { operation: "process", category: "persistence_or_normalization" }); return c.json({ error: "Garmin processing needs retry" }, 503); }
});
export default router;

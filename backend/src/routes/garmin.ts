import { Hono } from "hono";
import type { AppEnv } from "../types/hono.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { GarminProduction, garminConfig } from "../services/garmin/production.js";

export function productionGarmin() {
  const config = garminConfig();
  return config ? new GarminProduction(getPrismaClient(), config) : null;
}
const router = new Hono<AppEnv>();
router.get("/status", async c => {
  const service = productionGarmin();
  if (!service) return c.json({ available: false, connected: false, disconnectPending: false, activityImportEnabled: false, lastImportedAt: null });
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication required." }, 401);
  try { return c.json(await service.status(user.id)); }
  catch { console.warn("[garmin] operation failed", { operation: "status", category: "persistence" }); return c.json({ error: "Garmin status unavailable.", code: "garmin_unavailable" }, 503); }
});
router.post("/oauth/start", async c => {
  const service = productionGarmin();
  if (!service) return c.json({ error: "Garmin linking is unavailable.", code: "garmin_unavailable" }, 503);
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication required." }, 401);
  try { return c.json(await service.start(user.id)); }
  catch { console.warn("[garmin] operation failed", { operation: "oauth_start", category: "persistence_or_disconnect_pending" }); return c.json({ error: "Unable to start Garmin linking.", code: "garmin_link_failed" }, 503); }
});
router.delete("/", async c => {
  const service = productionGarmin();
  if (!service) return c.json({ error: "Garmin linking is unavailable.", code: "garmin_unavailable" }, 503);
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication required." }, 401);
  try { return c.json(await service.disconnect(user.id)); }
  catch { console.warn("[garmin] operation failed", { operation: "disconnect", category: "provider_or_persistence" }); return c.json({ error: "Sync stopped. Garmin revocation needs a retry.", code: "garmin_disconnect_pending" }, 503); }
});
export default router;

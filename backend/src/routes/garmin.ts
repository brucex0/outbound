import { Hono, type Context } from "hono";
import type { AppEnv } from "../types/hono.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { GarminExports, GarminExportError, garminExportInput } from "../services/garmin/export.js";
import { GarminCipher, GarminProduction, garminConfig } from "../services/garmin/production.js";

const maximumExportBytes = 1024 * 1024;
/** Count actual streamed bytes, including chunked bodies and dishonest lengths.
 * Never retain or log invalid private geometry or user-entered course names. */
async function exportJSON(request: Request): Promise<{ oversized: boolean; value?: unknown }> {
  if (!request.body) return { oversized: false };
  const reader = request.body.getReader();
  const decoder = new TextDecoder();
  let bytes = 0, text = "";
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > maximumExportBytes) {
        await reader.cancel();
        return { oversized: true };
      }
      text += decoder.decode(value, { stream: true });
    }
    text += decoder.decode();
    return { oversized: false, value: JSON.parse(text) };
  } catch {
    // Malformed JSON and interrupted uploads are expected invalid requests.
    return { oversized: false };
  } finally { reader.releaseLock(); }
}

export function productionGarmin() {
  const config = garminConfig();
  return config ? new GarminProduction(getPrismaClient(), config) : null;
}
type GarminRouteService = Pick<GarminProduction, "status" | "start" | "disconnect" | "clientCanLink">;
export function createGarminRouter(
  serviceProvider: () => GarminRouteService | null = productionGarmin,
  currentUser: (c: Context<AppEnv>) => Promise<{ id: string } | null> = getAuthenticatedAppUser,
) {
  const router = new Hono<AppEnv>();
  router.get("/status", async c => {
    const service = serviceProvider();
    if (!service) return c.json({ available: false, connected: false, disconnectPending: false, activityImportEnabled: false, lastImportedAt: null });
    const user = await currentUser(c);
    if (!user) return c.json({ error: "Authentication required." }, 401);
    try {
      const status = await service.status(user.id);
      // Eligibility limits new linking, never visibility of existing cleanup.
      return c.json({ ...status, clientImportReady: service.clientCanLink(user.id, c.req.header("X-Plainstride-Garmin-Capability")), available: status.available && (status.connected || service.clientCanLink(user.id, c.req.header("X-Plainstride-Garmin-Capability"))) });
    }
    catch { console.warn("[garmin] operation failed", { operation: "status", category: "persistence" }); return c.json({ error: "Garmin status unavailable.", code: "garmin_unavailable" }, 503); }
  });
  router.post("/oauth/start", async c => {
    const service = serviceProvider();
    if (!service) return c.json({ error: "Garmin linking is unavailable.", code: "garmin_unavailable" }, 503);
    const user = await currentUser(c);
    if (!user) return c.json({ error: "Authentication required." }, 401);
    if (!service.clientCanLink(user.id, c.req.header("X-Plainstride-Garmin-Capability"))) {
      console.info(JSON.stringify({ event: "garmin_link_result", schema_version: 1, result: "unsupported_client" }));
      return c.json({ error: "Garmin linking is unavailable.", code: "garmin_unavailable" }, 503);
    }
    try { return c.json(await service.start(user.id)); }
    catch { console.warn("[garmin] operation failed", { operation: "oauth_start", category: "persistence_or_disconnect_pending" }); return c.json({ error: "Unable to start Garmin linking.", code: "garmin_link_failed" }, 503); }
  });
  router.delete("/", async c => {
    const service = serviceProvider();
    if (!service) return c.json({ error: "Garmin linking is unavailable.", code: "garmin_unavailable" }, 503);
    const user = await currentUser(c);
    if (!user) return c.json({ error: "Authentication required." }, 401);
    try { return c.json(await service.disconnect(user.id)); }
    catch { console.warn("[garmin] operation failed", { operation: "disconnect", category: "provider_or_persistence" }); return c.json({ error: "Sync stopped. Garmin revocation needs a retry.", code: "garmin_disconnect_pending" }, 503); }
  });
  router.post("/export", async c => {
    const user = await currentUser(c);
    if (!user) return c.json({ error: "Authentication required." }, 401);
    if (process.env.GARMIN_EXPORT_ENABLED !== "true") return c.json({ code: "garmin_export_unavailable", error: "Garmin export is unavailable." }, 503);
    const body = await exportJSON(c.req.raw);
    if (body.oversized) {
      console.warn("[garmin] operation failed", { operation: "export", category: "request_too_large" });
      return c.json({ code: "garmin_export_unsupported", error: "This item cannot be exported." }, 413);
    }
    const input = garminExportInput.safeParse(body.value);
    if (!input.success) {
      console.warn("[garmin] operation failed", { operation: "export", category: "invalid_request" });
      return c.json({ code: "garmin_export_unsupported", error: "This item cannot be exported." }, 400);
    }
    try {
      const config = garminConfig();
      if (!config) throw new GarminExportError("unavailable");
      return c.json(await new GarminExports(getPrismaClient(), new GarminProduction(getPrismaClient(), config), new GarminCipher(config.key)).send(user.id, input.data));
    } catch (error) {
      const category = error instanceof GarminExportError ? error.code : "unavailable";
      console.warn("[garmin] operation failed", { operation: "export", category });
      console.info(JSON.stringify({ event: "garmin_export_result", schema_version: 1, kind: input.data.kind, result: category }));
      return c.json({ code: `garmin_export_${category}`, error: "Garmin export could not be confirmed." }, category === "unavailable" ? 503 : 409);
    }
  });
  return router;
}
export default createGarminRouter();

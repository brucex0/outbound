import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { z } from "zod";
import { rateLimit } from "../middleware/rateLimit.js";
import { RouteGenerationCancelled, RoutingProviderError } from "../routePlanning/domain.js";
import { configuredOpenRouteService } from "../routePlanning/openRouteService.js";
import { RoutingTransport } from "../routePlanning/transport.js";
import { resolveAuthenticatedAppUser } from "../services/currentUser.js";
import type { AppEnv } from "../types/hono.js";

const coordinate = z.object({
  latitude: z.number().finite().min(-90).max(90),
  longitude: z.number().finite().min(-180).max(180),
}).strict();
const rebuildRequest = z.object({
  stops: z.array(coordinate).min(2).max(12),
  mode: z.enum(["walking", "cycling"]),
}).strict().refine(({ stops }) => stops.some(stop =>
  stop.latitude !== stops[0].latitude || stop.longitude !== stops[0].longitude
));

function rebuildResult(result: "success" | "invalid" | "unroutable" | "unavailable" | "rate_limited") {
  console.info(JSON.stringify({ event: "route_rebuild_result", schema_version: 1, result }));
}

const router = new Hono<AppEnv>();

router.onError((error, c) => {
  if (c.req.raw.signal.aborted || error instanceof RouteGenerationCancelled) {
    return new Response(null, { status: 499 });
  }
  const provider = error instanceof RoutingProviderError ? error : undefined;
  const category = provider?.category ??
    (error.name === "AbortError" || error.name === "TimeoutError" ? "timeout" : "internal");
  console.error("route_rebuild failed", { category, providerStatus: provider?.status });
  rebuildResult("unavailable");
  return c.json({
    code: "route_rebuild_unavailable",
    error: "Route rebuilding is temporarily unavailable. Try again.",
  }, 503);
});

router.post("/rebuild", async (c, next) => {
  c.header("Cache-Control", "private, no-store");
  const signal = c.req.raw.signal;
  if (signal.aborted) throw new RouteGenerationCancelled();
  const auth = c.get("auth");
  const user = auth ? await resolveAuthenticatedAppUser(auth) : null;
  if (signal.aborted) throw new RouteGenerationCancelled();
  if (!auth || !user) {
    return c.json({ code: "authentication_required", error: "Authentication is required." }, 401);
  }
  // Key the shared limiter by the resolved account even for legacy provider authentication.
  c.set("auth", { ...auth, internalUserId: user.id });
  await next();
}, rateLimit({
  name: "route-rebuild",
  limit: 6,
  windowMs: 60_000,
  key: "identity",
  errorResponse: () => {
    rebuildResult("rate_limited");
    return { code: "route_rebuild_rate_limited", error: "Too many attempts. Try again shortly." };
  },
}), bodyLimit({
  maxSize: 2048,
  onError: c => {
    rebuildResult("invalid");
    return c.json({ code: "route_rebuild_body_too_large", error: "The request exceeds 2 KiB." }, 413);
  },
}), async c => {
  const signal = c.req.raw.signal;
  const request = rebuildRequest.safeParse(await c.req.json().catch(() => null));
  if (signal.aborted) throw new RouteGenerationCancelled();
  if (!request.success) {
    rebuildResult("invalid");
    return c.json({
      code: "route_rebuild_invalid",
      error: "Provide 2 to 12 valid stops with at least two distinct locations, and choose walking or cycling.",
    }, 400);
  }

  const provider = configuredOpenRouteService(new RoutingTransport(signal, 1));
  if (!provider) throw new RoutingProviderError("configuration", true);
  const { stops, mode } = request.data;
  const route = await provider.rebuild(stops, mode, signal);
  if (signal.aborted) throw new RouteGenerationCancelled();
  if (!route) {
    rebuildResult("unroutable");
    return c.json({
      code: "route_rebuild_unroutable",
      error: "Unable to rebuild these directions. Try closer stops or a different travel mode.",
    }, 422);
  }

  rebuildResult("success");
  return c.json(route);
});

export default router;

import { enrichmentEnabled, routePolicy } from "../routePlanning/enrichment.js";
import { Hono } from "hono";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { bodyLimit } from "hono/body-limit";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { rateLimit } from "../middleware/rateLimit.js";
import type { AppEnv } from "../types/hono.js";
import { RouteGenerationCancelled, RoutingProviderError } from "../routePlanning/domain.js";
import { routePage } from "../routePlanning/pages.js";
import { routingProvider } from "../routePlanning/hybrid.js";
import { nearbyTrails } from "../routePlanning/waymarked.js";
import { findPublicRoutes } from "../routePlanning/publicRoutes.js";
import { isMapFirstRouteFinderEnabledForUser, isPublicRoutesEnabledForUser } from "../services/featureControls.js";
import { getPrismaClient } from "../services/prisma.js";
import { osmNetwork } from "../routePlanning/osmNetwork.js";
import { lineDistance } from "../routePlanning/domain.js";
import { generateLoops } from "../routePlanning/generateLoops.js";
import routeRebuild from "./routeRebuild.js";
const coordinate = z.object({ latitude: z.number().finite().min(-85).max(85), longitude: z.number().finite().min(-180).max(180) }).strict();
const schema = z.object({ start: coordinate, via: coordinate.optional(), waypoints: z.array(coordinate).max(5).optional(), targetDistanceM: z.number().finite().min(1000).max(50000), activityType: z.enum(["running", "walking", "hiking", "cycling"]), variationSeed: z.number().int().min(0).max(1000000).optional(), preference: z.enum(["balanced", "less_climbing"]).optional(), shape: z.enum(["loop", "outback_allowed"]).optional(), pageToken:z.string().uuid().optional() }).strict().refine(value => !(value.via && value.waypoints), { message: "Use waypoints or via, not both." });
const router = new Hono<AppEnv>();
router.get("/capabilities", async c => {
  c.header("Cache-Control", "private, no-store");
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const publicRoutesEnabled = await isPublicRoutesEnabledForUser(getPrismaClient(), user.id).catch((error: unknown) => {
    console.error("public_routes capability_failed", { category: error instanceof Error ? error.name : "unknown" });
    return false;
  });
  const mapFirstRouteFinderEnabled = await isMapFirstRouteFinderEnabledForUser(getPrismaClient(), user.id).catch((error: unknown) => {
    console.error("map_first_route_finder capability_failed", { category: error instanceof Error ? error.name : "unknown" });
    return false;
  });
  return c.json({
    hybridEnabled: process.env.ROUTE_HYBRID_ENABLED === "true",
    enrichmentEnabled: enrichmentEnabled(),
    publicRoutesEnabled,
    mapFirstRouteFinderEnabled,
    policyVersion: routePolicy(),
  });
});
router.post("/generate", bodyLimit({ maxSize: 2048 }), rateLimit({ name: "route-generation", limit: 3, windowMs: 60000, key: "identity" }), zValidator("json", schema), async c => {
  const user=await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  // Legacy single-via requests from released clients normalize at the boundary.
  const { via, ...input } = c.req.valid("json");
  const request = { ...input, waypoints: input.waypoints ?? (via ? [via] : []) };
  if (request.activityType === "cycling") return c.json({ code: "route_planning_unavailable", error: "Route planning is unavailable for this activity." }, 503);
  try {
    const deadline=Date.now()+25000;
    if(request.pageToken){const page=await routePage(user.id,request,undefined,undefined,c.req.raw.signal,deadline);return page?c.json({...page,toleranceFraction:.1}):c.json({code:"route_page_expired"},409);}
    const candidates=await generateLoops(request,routingProvider(c.req.raw.signal),c.req.raw.signal,6);
    return c.json({...await routePage(user.id,request,candidates,undefined,c.req.raw.signal,deadline),toleranceFraction:.1});
  } catch (error) {
    if (error instanceof RouteGenerationCancelled) return new Response(null, { status: 499 });
    console.error("route_planning generation_failed", { category: error instanceof RoutingProviderError ? error.category : "unknown" });
    return c.json({ code: "route_planning_unavailable", error: "Route planning is temporarily unavailable." }, 503);
  }
});
const nearbySchema=z.object({start:coordinate,activityType:z.enum(["running","walking","hiking"])}).strict();
router.post("/public-routes", bodyLimit({ maxSize: 2048 }), rateLimit({ name: "public-route-discovery", limit: 6, windowMs: 60000, key: "identity" }), zValidator("json", nearbySchema), async c => {
  c.header("Cache-Control", "private, no-store");
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  if (c.req.raw.signal.aborted) return new Response(null, { status: 499 });
  try {
    if (!await isPublicRoutesEnabledForUser(getPrismaClient(), user.id)) return c.json({ code: "public_routes_disabled" }, 404);
    return c.json(await findPublicRoutes(c.req.valid("json").start, c.req.raw.signal));
  } catch (error) {
    if (error instanceof RouteGenerationCancelled) return new Response(null, { status: 499 });
    console.error("public_routes discovery_failed", { category: error instanceof Error ? error.name : "unknown" });
    return c.json({ code: "public_routes_unavailable" }, 503);
  }
});
router.post("/nearby-trails",bodyLimit({maxSize:2048}),rateLimit({name:"route-trail-discovery",limit:6,windowMs:60000,key:"identity"}),zValidator("json",nearbySchema),async c=>{
  if(!await getAuthenticatedAppUser(c))return c.json({error:"Authentication is required."},401);
  if(!enrichmentEnabled())return c.json({code:"route_enrichment_unavailable",error:"Trail discovery and crossing assessment are disabled."},503);
  try { const {start}=c.req.valid("json");return c.json({trails:await nearbyTrails(start,c.req.raw.signal)}); }
  catch(error){if(error instanceof RouteGenerationCancelled)return new Response(null,{status:499});console.error("route_planning discovery_failed",{category:error instanceof RoutingProviderError?error.category:"unknown"});return c.json({code:"route_planning_unavailable"},503);}
});
// Geometry is request-scoped: never stored, logged, published, or used as community authorship.
const assessSchema=z.object({routes:z.array(z.object({points:z.array(coordinate).min(3).max(100000)}).strict()).min(1).max(6)}).strict();
router.post("/assess",bodyLimit({maxSize:6*1024*1024}),rateLimit({name:"route-assessment",limit:6,windowMs:60000,key:"identity"}),zValidator("json",assessSchema),async c=>{
  if(!await getAuthenticatedAppUser(c))return c.json({error:"Authentication is required."},401);
  if(!enrichmentEnabled())return c.json({code:"route_enrichment_unavailable",error:"Trail discovery and crossing assessment are disabled."},503);
  const routes=c.req.valid("json").routes;if(routes.reduce((n,r)=>n+r.points.length,0)>100000)return c.json({error:"Too many geometry points."},400);
  if(c.req.raw.signal.aborted)return new Response(null,{status:499});
  return c.json({assessments:routes.map(r=>({distanceM:lineDistance(r.points),quality:osmNetwork().assess(r.points,c.req.raw.signal)}))});
});
router.route("/", routeRebuild);
export default router;

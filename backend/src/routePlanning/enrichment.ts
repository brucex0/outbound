import type { RouteQuality } from "./domain.js";

/** Independent of provider generation: no established-trail data is used unless explicitly enabled. */
export function enrichmentEnabled(): boolean { return process.env.ROUTE_HYBRID_ENABLED === "true" && process.env.ROUTE_ENRICHMENT_ENABLED === "true"; }
export function routePolicy(): string { return enrichmentEnabled() ? "hybrid-enriched-v5" : "provider-only-v5"; }
export function providerQuality(quality?: RouteQuality): RouteQuality {
  return { policyVersion: "hybrid-v1", algorithmVersion: "provider-only-v1", coverage: "unknown", coverageFraction: 0, confidence: "unknown",
    ...(quality?.surfaceEvidence === "provider" ? { pathFraction: quality.pathFraction, roadFraction: quality.roadFraction, surfaceEvidence: "provider" as const } : {}),
    ...(quality?.restricted === true ? { restricted: true } : {}),
    ...(quality?.trailRouterRecommendationRank !== undefined ? { trailRouterRecommendationRank: quality.trailRouterRecommendationRank } : {}),
    ...(quality?.namedRunPathFraction !== undefined ? { namedRunPathFraction: quality.namedRunPathFraction } : {}),
    ...(quality?.trailRouterGreenScore !== undefined ? { trailRouterGreenScore: quality.trailRouterGreenScore } : {}) };
}

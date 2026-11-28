export type Coordinate = { latitude: number; longitude: number };
export type RouteShape = "loop" | "outback_allowed";
export type GenerateLoop = { start: Coordinate; via?: Coordinate; targetDistanceM: number; activityType: "running" | "walking" | "hiking" | "cycling"; variationSeed?: number; preference?: "balanced" | "less_climbing"; shape?: RouteShape; pageToken?: string };
export type RouteProvenance = { provider: "trailrouter" | "waymarked" | "osm" | "ors" | "assessment"; trailId?: string; trailName?: string; trailURL?: string; attribution: string; canonical: boolean };
export type RouteQuality = { policyVersion: "hybrid-v1"; algorithmVersion: "osm-topology-v1" | "provider-only-v1"; dataVersion?: string; coverage: "complete" | "partial" | "unknown"; coverageFraction: number; confidence: "supported" | "limited" | "unknown"; mappedCrossings?: number; signalCrossings?: number; pathFraction?: number; roadFraction?: number; namedRunPathFraction?:number; trailRouterGreenScore?:number; trailRouterRecommendationRank?:number; surfaceEvidence?: "osm" | "provider" | "unknown"; restricted?: boolean };
export type CanonicalRoute = { points: (Coordinate & { altitude?: number })[]; distanceM: number; elevationGainM?: number; elevationLossM?:number; attribution: string; name?: string; shape?: "loop" | "out_and_back" | "point_to_point"; provenance?: RouteProvenance; quality?: RouteQuality; snappedStart?: Coordinate };
export type Candidate = CanonicalRoute & { id: string; deviationFraction: number; requestedStart: Coordinate; snappedStart: Coordinate };
export type NearbyTrail = CanonicalRoute & { id: string; accessOffsetM: number; start: Coordinate; section?: boolean };
export interface RoutingProvider { readonly name?: string; readonly remoteCalls?:number; readonly deadlineSignal?:AbortSignal; generate(request: GenerateLoop, attempt: number, signal: AbortSignal): Promise<CanonicalRoute | null>; generateBatch?(request: GenerateLoop, attempt: number, signal: AbortSignal): Promise<CanonicalRoute[]> }
export function distance(a: Coordinate, b: Coordinate): number {
  const r = Math.PI / 180;
  const h = Math.sin((b.latitude-a.latitude)*r/2)**2 + Math.cos(a.latitude*r)*Math.cos(b.latitude*r)*Math.sin((b.longitude-a.longitude)*r/2)**2;
  return 6371000 * 2 * Math.asin(Math.min(1, Math.sqrt(h)));
}
export function lineDistance(points: Coordinate[]): number { return points.slice(1).reduce((sum,p,i) => sum + distance(points[i],p),0); }
export function segmentDistance(p: Coordinate, a: Coordinate, b: Coordinate): number {
  const scale = 111195 * Math.cos(p.latitude*Math.PI/180), ax=(a.longitude-p.longitude)*scale, ay=(a.latitude-p.latitude)*111195, bx=(b.longitude-p.longitude)*scale, by=(b.latitude-p.latitude)*111195;
  const dx=bx-ax,dy=by-ay,t=Math.max(0,Math.min(1,-(ax*dx+ay*dy)/(dx*dx+dy*dy||1)));
  return Math.hypot(ax+t*dx,ay+t*dy);
}
export function validGeometry(points: Coordinate[]): boolean { return points.length>=3 && points.length<=100000 && points.every(p=>Number.isFinite(p.latitude)&&Number.isFinite(p.longitude)&&Math.abs(p.latitude)<=90&&Math.abs(p.longitude)<=180); }
export type ProviderFailureCategory = "authorization" | "quota" | "configuration" | "upstream" | "timeout" | "transport" | "invalid_response";
export class RoutingProviderError extends Error { constructor(readonly category: ProviderFailureCategory, readonly terminal=false, readonly status?: number) { super(category); this.name="RoutingProviderError"; } }
export class RouteGenerationCancelled extends Error { constructor() { super("Route generation cancelled"); this.name="RouteGenerationCancelled"; } }

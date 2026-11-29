import { enrichmentEnabled, providerQuality } from "./enrichment.js";
import { randomUUID } from "node:crypto";
import { RouteGenerationCancelled, RoutingProviderError, distance, lineDistance, visitsWaypointsInOrder, validGeometry, type RouteQuality, type CanonicalRoute, type Candidate, type GenerateLoop, type RoutingProvider } from "./domain.js";
import { osmNetwork } from "./osmNetwork.js";
// Resample at metric intervals before corridor comparison so provider vertex
// density cannot change duplication or backtracking decisions.
function corridor(points: Candidate["points"], reference: GenerateLoop["start"]): string[] {
  const result: string[] = [];
  const cell = (p: typeof reference) => `${Math.floor((((p.longitude-reference.longitude+540)%360)-180) * 111320 * Math.cos(reference.latitude * Math.PI / 180) / 50)},${Math.floor((p.latitude-reference.latitude) * 111320 / 50)}`;
  let carried = 0;
  result.push(cell(points[0]));
  for (let i = 1; i < points.length; i++) {
    const length = distance(points[i-1], points[i]);
    for (let at = 25-carried; at <= length; at += 25) {
      const t = at / length;
      const key = cell({ latitude: points[i-1].latitude + t * (points[i].latitude-points[i-1].latitude), longitude: points[i-1].longitude + t * (points[i].longitude-points[i-1].longitude) });
      if (result.at(-1) !== key) result.push(key);
    }
    carried = (carried + length) % 25;
  }
  return result;
}
export async function generateLoops(request: GenerateLoop, provider: RoutingProvider, signal: AbortSignal, limit=3): Promise<Candidate[]> {
  const started=Date.now(), accepted:{route:Candidate;cells:Set<string>;backtrack:number}[]=[];
  let failure:RoutingProviderError|undefined;const budget=provider.deadlineSignal??AbortSignal.any([signal,AbortSignal.timeout(25000)]);
  const counts={calls:0,rejected:0,providerFailures:0};
  try {
    if(signal.aborted&&budget.reason===signal.reason)throw new RouteGenerationCancelled();
    const anchors=[request.start,...request.waypoints??[],request.start];
    if(lineDistance(anchors)-200*(request.waypoints?.length??0)-100>request.targetDistanceM*1.1)return [];
    for(let attempt=0;attempt<6&&!budget.aborted&&accepted.length<limit;attempt++){
      let results;counts.calls++;
      try { results=provider.generateBatch?await provider.generateBatch(request,attempt,budget):[await provider.generate(request,attempt,budget)].filter((x):x is NonNullable<typeof x>=>!!x); }
      catch(error){if(signal.aborted&&budget.reason===signal.reason)throw new RouteGenerationCancelled();failure=error instanceof RoutingProviderError?error:new RoutingProviderError(budget.aborted?"timeout":"transport");counts.providerFailures++;console.error("route_planning attempt_failed",{category:failure.category,...(failure.status?{status:failure.status}:{})});if(failure.terminal||budget.aborted)break;continue;}
      for(const result of results){
        if(!validGeometry(result.points)){counts.rejected++;continue;}
        const distanceM=lineDistance(result.points),first=result.points[0],last=result.points.at(-1)!,snapped=result.snappedStart??first;
        if(Math.abs(distanceM/request.targetDistanceM-1)>.1||distance(first,last)>100||distance(request.start,first)>50||distance(request.start,last)>50||distance(request.start,snapped)>50||!visitsWaypointsInOrder(result.points,request.waypoints)){counts.rejected++;continue;}
        const assessed=enrichmentEnabled()?osmNetwork().assess(result.points,budget):providerQuality(result.quality);const quality:RouteQuality=enrichmentEnabled()&&assessed.coverage!=="complete"&&result.quality?{...assessed,pathFraction:result.quality.pathFraction,roadFraction:result.quality.roadFraction,surfaceEvidence:result.quality.surfaceEvidence}:assessed;if(result.quality?.trailRouterGreenScore!==undefined)quality.trailRouterGreenScore=result.quality.trailRouterGreenScore;if(result.quality?.trailRouterRecommendationRank!==undefined)quality.trailRouterRecommendationRank=result.quality.trailRouterRecommendationRank;if(result.quality?.namedRunPathFraction!==undefined)quality.namedRunPathFraction=result.quality.namedRunPathFraction;if(quality.restricted){counts.rejected++;continue;}
        const route:Candidate={...result,distanceM,quality,id:randomUUID(),deviationFraction:distanceM/request.targetDistanceM-1,requestedStart:request.start,snappedStart:snapped};
        const all=corridor(route.points,request.start),cells=new Set(all),backtrack=1-cells.size/Math.max(1,all.length);
        if(request.shape!=="outback_allowed"&&backtrack>=.45){counts.rejected++;continue;}
        route.shape=backtrack>=.45?"out_and_back":"loop";
        const candidate={route,cells,backtrack};
        const duplicates=accepted.filter(old=>[...cells].filter(c=>old.cells.has(c)).length/Math.max(1,Math.min(cells.size,old.cells.size))>.8);
        if(duplicates.length){
          // Replace only when better than every overlap; first-match replacement can leave conflicting duplicates.
          if(duplicates.every(old=>compareQuality(route,old.route,request.preference,candidate,old)<0)){
            for(const old of duplicates)accepted.splice(accepted.indexOf(old),1);
            accepted.push(candidate);
          }
          counts.rejected++;continue;
        }
        accepted.push(candidate);
      }
    }
    if(signal.aborted&&budget.reason===signal.reason)throw new RouteGenerationCancelled();
    if(!accepted.length&&budget.aborted)throw new RoutingProviderError("timeout");
    if(!accepted.length&&failure)throw failure;
  } finally {console.info("route_planning generation_outcome",{outcome:signal.aborted&&budget.reason===signal.reason?"cancelled":accepted.length?(failure||budget.aborted?"partial":"success"):failure||budget.aborted?"unavailable":"no_match",accepted:accepted.length,rankingPolicy:"repetition-utility-v5",...counts,calls:provider.remoteCalls??counts.calls,elapsedMs:Date.now()-started});}
  return accepted.sort((a,b)=>compareQuality(a.route,b.route,request.preference,a,b)).slice(0,limit).map(c=>c.route);
}
type RankingMetrics = { backtrack: number; route: { deviationFraction: number } };
/** Finite fractions share basis-point rounding on every platform. Missing positive evidence earns no bonus. */
function basisPoints(value: number | undefined): number {
  return typeof value === "number" && Number.isFinite(value) ? Math.round(Math.max(0,Math.min(1,value))*10000) : 0;
}
/** Shared transitive utility, after explicit climbing and supported crossings. */
export function compareQuality(a:CanonicalRoute,b:CanonicalRoute,preference?:string,metricsA?:RankingMetrics,metricsB?:RankingMetrics):number {
  if(preference==="less_climbing"){const gain=(a.elevationGainM??Infinity)-(b.elevationGainM??Infinity);if(gain&&!Number.isNaN(gain))return gain;}
  const qa=enrichmentEnabled()?a.quality:providerQuality(a.quality),qb=enrichmentEnabled()?b.quality:providerQuality(b.quality);
  const supportA=qa?.confidence==="supported"?0:1,supportB=qb?.confidence==="supported"?0:1;
  if(supportA!==supportB)return supportA-supportB;
  if(supportA===0){const crossings=(qa?.mappedCrossings??Infinity)-(qb?.mappedCrossings??Infinity);if(crossings&&!Number.isNaN(crossings))return crossings;}
  const utility=(route:CanonicalRoute,quality:RouteQuality|undefined,metrics:RankingMetrics|undefined)=>{
    const provider=route.provenance?.provider==="trailrouter";
    return 4*basisPoints(quality?.pathFraction)+4*basisPoints(provider?quality?.trailRouterGreenScore:undefined)
      +3*basisPoints(provider?quality?.namedRunPathFraction:undefined)-4*basisPoints(metrics?.backtrack)
      -basisPoints(Math.abs(metrics?.route.deviationFraction??0));
  };
  const score=utility(b,qb,metricsB)-utility(a,qa,metricsA);if(score)return score;
  // Provider recommendation order is meaningful within its search; weight is not comparable across requests/vendors.
  const rank=(route:CanonicalRoute)=>{
    const value=route.quality?.trailRouterRecommendationRank;
    return route.provenance?.provider==="trailrouter"&&typeof value==="number"&&Number.isInteger(value)&&value>=0&&value<40?value:Infinity;
  };
  const rankA=rank(a),rankB=rank(b);if(rankA!==rankB)return rankA-rankB;
  return basisPoints(metricsA?.backtrack)-basisPoints(metricsB?.backtrack)
    ||basisPoints(Math.abs(metricsA?.route.deviationFraction??0))-basisPoints(Math.abs(metricsB?.route.deviationFraction??0));
}

import { enrichmentEnabled, providerQuality } from "./enrichment.js";
import { randomUUID } from "node:crypto";
import { RouteGenerationCancelled, RoutingProviderError, distance, lineDistance, segmentDistance, validGeometry, type RouteQuality, type CanonicalRoute, type Candidate, type GenerateLoop, type RoutingProvider } from "./domain.js";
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
    if(request.via&&2*distance(request.start,request.via)>request.targetDistanceM*1.1)return [];
    for(let attempt=0;attempt<6&&!budget.aborted&&accepted.length<limit;attempt++){
      let results;counts.calls++;
      try { results=provider.generateBatch?await provider.generateBatch(request,attempt,budget):[await provider.generate(request,attempt,budget)].filter((x):x is NonNullable<typeof x>=>!!x); }
      catch(error){if(signal.aborted&&budget.reason===signal.reason)throw new RouteGenerationCancelled();failure=error instanceof RoutingProviderError?error:new RoutingProviderError(budget.aborted?"timeout":"transport");counts.providerFailures++;console.error("route_planning attempt_failed",{category:failure.category,...(failure.status?{status:failure.status}:{})});if(failure.terminal||budget.aborted)break;continue;}
      for(const result of results){
        if(!validGeometry(result.points)){counts.rejected++;continue;}
        const distanceM=lineDistance(result.points),first=result.points[0],last=result.points.at(-1)!,snapped=result.snappedStart??first;
        if(Math.abs(distanceM/request.targetDistanceM-1)>.1||distance(first,last)>100||distance(request.start,first)>50||distance(request.start,last)>50||distance(request.start,snapped)>50||request.via&&!result.points.slice(1).some((p,i)=>segmentDistance(request.via!,result.points[i],p)<=100)){counts.rejected++;continue;}
        const assessed=enrichmentEnabled()?osmNetwork().assess(result.points,budget):providerQuality(result.quality);const quality:RouteQuality=enrichmentEnabled()&&assessed.coverage!=="complete"&&result.quality?{...assessed,pathFraction:result.quality.pathFraction,roadFraction:result.quality.roadFraction,surfaceEvidence:result.quality.surfaceEvidence}:assessed;if(result.quality?.trailRouterGreenScore!==undefined)quality.trailRouterGreenScore=result.quality.trailRouterGreenScore;if(result.quality?.trailRouterRecommendationRank!==undefined)quality.trailRouterRecommendationRank=result.quality.trailRouterRecommendationRank;if(result.quality?.namedRunPathFraction!==undefined)quality.namedRunPathFraction=result.quality.namedRunPathFraction;if(quality.restricted){counts.rejected++;continue;}
        const route:Candidate={...result,distanceM,quality,id:randomUUID(),deviationFraction:distanceM/request.targetDistanceM-1,requestedStart:request.start,snappedStart:snapped};
        const all=corridor(route.points,request.start),cells=new Set(all),backtrack=1-cells.size/Math.max(1,all.length);
        if(request.shape!=="outback_allowed"&&backtrack>=.45){counts.rejected++;continue;}
        route.shape=backtrack>=.45?"out_and_back":"loop";
        const candidate={route,cells,backtrack};
        const duplicate=accepted.findIndex(old=>[...cells].filter(c=>old.cells.has(c)).length/Math.max(1,Math.min(cells.size,old.cells.size))>.8);
        if(duplicate>=0){const old=accepted[duplicate];if((compareQuality(route,old.route,request.preference)||backtrack-old.backtrack||Math.abs(route.deviationFraction)-Math.abs(old.route.deviationFraction))<0)accepted[duplicate]=candidate;counts.rejected++;continue;}
        accepted.push(candidate);
      }
    }
    if(signal.aborted&&budget.reason===signal.reason)throw new RouteGenerationCancelled();
    if(!accepted.length&&budget.aborted)throw new RoutingProviderError("timeout");
    if(!accepted.length&&failure)throw failure;
  } finally {console.info("route_planning generation_outcome",{outcome:signal.aborted&&budget.reason===signal.reason?"cancelled":accepted.length?(failure||budget.aborted?"partial":"success"):failure||budget.aborted?"unavailable":"no_match",accepted:accepted.length,rankingPolicy:"named-run-v4",...counts,calls:provider.remoteCalls??counts.calls,elapsedMs:Date.now()-started});}
  return accepted.sort((a,b)=>compareQuality(a.route,b.route,request.preference)||a.backtrack-b.backtrack||Math.abs(a.route.deviationFraction)-Math.abs(b.route.deviationFraction)).slice(0,limit).map(c=>c.route);
}
/** Shared policy: explicit climbing first; supported crossings/path exposure before minor repetition. Unknown earns no zero-crossing bonus. */
export function compareQuality(a:CanonicalRoute,b:CanonicalRoute,preference?:string):number {
  if(preference==="less_climbing"){const gain=(a.elevationGainM??Infinity)-(b.elevationGainM??Infinity);if(gain&&!Number.isNaN(gain))return gain;}
  const qa=enrichmentEnabled()?a.quality:providerQuality(a.quality),qb=enrichmentEnabled()?b.quality:providerQuality(b.quality);
  const supportA=qa?.confidence==="supported"?0:1,supportB=qb?.confidence==="supported"?0:1;
  if(supportA!==supportB)return supportA-supportB;
  if(supportA===0){const crossings=(qa?.mappedCrossings??Infinity)-(qb?.mappedCrossings??Infinity);if(crossings&&!Number.isNaN(crossings))return crossings;}
  const paths=Math.min(4,Math.floor(Math.max(0,Math.min(1,qb?.pathFraction??0))*5))-Math.min(4,Math.floor(Math.max(0,Math.min(1,qa?.pathFraction??0))*5));if(paths)return paths;
  const scenery=Math.round((qb?.trailRouterGreenScore??0)*100)-Math.round((qa?.trailRouterGreenScore??0)*100);if(scenery)return scenery;
  const named=(route:CanonicalRoute)=>{const value=route.quality?.namedRunPathFraction;return route.provenance?.provider==="trailrouter"&&typeof value==="number"&&Number.isFinite(value)&&value>=0&&value<=1?Math.round(value*100):0;};
  const continuity=named(b)-named(a);if(continuity)return continuity;
  // Provider recommendation order is meaningful within its search; weight is not comparable across requests/vendors.
  const rank=(route:CanonicalRoute)=>{
    const value=route.quality?.trailRouterRecommendationRank;
    return route.provenance?.provider==="trailrouter"&&typeof value==="number"&&Number.isInteger(value)&&value>=0&&value<40?value:Infinity;
  };
  const rankA=rank(a),rankB=rank(b);return rankA===rankB?0:rankA-rankB;
}

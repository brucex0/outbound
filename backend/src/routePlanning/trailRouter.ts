import { RoutingProviderError, lineDistance, validGeometry, type CanonicalRoute, type GenerateLoop, type RoutingProvider, type RouteProvenance } from "./domain.js";
import { RoutingTransport, providerJSON } from "./transport.js";
export class TrailRouter implements RoutingProvider {
  readonly name="trailrouter";
  constructor(private readonly transport: RoutingTransport, private readonly base: string) {}
  async generate(request: GenerateLoop, attempt: number, signal: AbortSignal): Promise<CanonicalRoute|null> { return (await this.generateBatch(request,attempt,signal))[0]??null; }
  async generateBatch(request: GenerateLoop, attempt: number, _signal: AbortSignal): Promise<CanonicalRoute[]> {
    // Experimental round trips do not honor explicit waypoints. ORS owns via requests.
    if(request.via) return [];
    const url=new URL(`${this.base.replace(/\/$/,"")}/ors/experimentalroutes`);
    Object.entries({coordinates:`${request.start.longitude},${request.start.latitude}`,roundtrip:"true",target_distance:String(request.targetDistanceM),green_preference:attempt%2===0?"0.8":"1",hills_preference:request.preference==="less_climbing"?"-1":"0",avoid_repetition:String(request.shape!=="outback_allowed"),route_count:"10",output:"json"}).forEach(([k,v])=>url.searchParams.set(k,v));
    const payload=await providerJSON(await this.transport.fetch(url));
    if(!Array.isArray(payload.routes)) throw new RoutingProviderError("invalid_response");
    return payload.routes.slice(0,10).flatMap((r:any,index:number)=>{
      const raw=r.geometry?.coordinates; if(!Array.isArray(raw)||raw.length>100000) return [];
      const points=raw.map((p:any)=>({longitude:p?.[0],latitude:p?.[1],...(Number.isFinite(p?.[2])?{altitude:p[2]}:{})})); if(!validGeometry(points)) return [];
      const types=r.wayTypes??{};
      if(Object.entries(types).some(([key,value])=>/ferry|motorway|restricted/.test(key)&&typeof value==="number"&&value>0))return [];
      const pathFraction=Math.min(1,Math.max(0,((types.footway??0)+(types.cycleway??0)+(types.path??0))/100)),roadFraction=Math.min(1,Math.max(0,((types.road??0)+(types.street??0))/100));
      const quality={policyVersion:"hybrid-v1" as const,algorithmVersion:"osm-topology-v1" as const,coverage:"unknown" as const,coverageFraction:0,confidence:"unknown" as const,pathFraction,roadFraction,surfaceEvidence:"provider" as const,trailRouterRecommendationRank:Math.min(1,Math.max(0,attempt))*20+index,...(Number.isFinite(r.greenScore)&&r.greenScore>=0&&r.greenScore<=1?{trailRouterGreenScore:r.greenScore}:{})};
      const provenance: RouteProvenance={provider:"trailrouter",canonical:false,attribution:"Trail Router | © OpenStreetMap contributors",...(r.candidateOsmId?{trailId:String(r.candidateOsmId).slice(0,100)}:{}),...(typeof r.candidateOsmName==="string"?{trailName:r.candidateOsmName.slice(0,250)}:{})};
      return [{points,quality,distanceM:lineDistance(points),attribution:provenance.attribution,provenance,...(Number.isFinite(r.ascent)&&r.ascent>=0?{elevationGainM:r.ascent}:{}),...(Number.isFinite(r.descent)&&r.descent>=0?{elevationLossM:r.descent}:{})}];
    });
  }
}

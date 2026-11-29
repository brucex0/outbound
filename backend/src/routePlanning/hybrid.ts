import { enrichmentEnabled } from "./enrichment.js";
import { RoutingProviderError, segmentDistance, type NearbyTrail, type CanonicalRoute, type GenerateLoop, type RoutingProvider } from "./domain.js";
import { RoutingTransport } from "./transport.js";
import { TrailRouter } from "./trailRouter.js";
import { nearbyTrails } from "./waymarked.js";
import { OpenRouteService } from "./openRouteService.js";
/** Source-specific circuit breaking: a quota/config failure disables its source only. */
export class HybridProvider implements RoutingProvider {
  get remoteCalls(){return this.transport.calls;}
  get deadlineSignal(){return this.transport.signal;}
  readonly name="hybrid"; private disabled=new Set<string>();private attempts=new Map<string,number>();private trails:NearbyTrail[]=[];private discovered=false;
  constructor(readonly transport:RoutingTransport, private readonly providers:RoutingProvider[]){}
  async generate(request:GenerateLoop,attempt:number,signal:AbortSignal):Promise<CanonicalRoute|null>{return(await this.generateBatch(request,attempt,signal))[0]??null;}
  async generateBatch(request:GenerateLoop,_attempt:number,signal:AbortSignal):Promise<CanonicalRoute[]>{
    let canonical:CanonicalRoute[]=[];
    if(!this.discovered&&enrichmentEnabled()&&!request.waypoints?.length){
      this.discovered=true;
      try{this.trails=await nearbyTrails(request.start,signal,this.transport,2);canonical=this.trails;}
      catch(error){if(this.transport.callerCancelled)throw error;console.error("route_planning discovery_unavailable",{category:error instanceof RoutingProviderError?error.category:"configuration"});}
    }
    if(!this.transport.available)return canonical;
    // Leave fallback calls after the initial two batch searches. Required-place requests use verified ORS shaping.
    const eligible=this.providers.filter(p=>!this.disabled.has(p.name??"")&&(!request.waypoints?.length||p.name==="ors"));
    if(!eligible.length)return canonical;
    const source=eligible.find(p=>(this.attempts.get(p.name??"")??0)<(p.name==="trailrouter"?2:6))??eligible.at(-1)!;
    const name=source.name??"provider",attempt=this.attempts.get(name)??0;this.attempts.set(name,attempt+1);
    try{
      const routes=source.generateBatch?await source.generateBatch(request,attempt,signal):[await source.generate(request,attempt,signal)].filter((r):r is CanonicalRoute=>!!r);
      for(const route of routes){
        const samples=route.points.filter((_,i)=>i%Math.max(1,Math.floor(route.points.length/80))===0);
        const association=this.trails.find(t=>samples.filter(p=>t.points.slice(1).some((b,i)=>segmentDistance(p,t.points[i],b)<30)).length/Math.max(1,samples.length)>.25);
        if(association&&route.provenance)route.provenance={...route.provenance,trailId:association.provenance?.trailId,trailName:association.name,trailURL:association.provenance?.trailURL};
      }
      return [...canonical,...routes];
    }
    catch(error){if(error instanceof RoutingProviderError&&error.terminal)this.disabled.add(name);if(canonical.length){console.error("route_planning source_partial",{category:error instanceof RoutingProviderError?error.category:"provider"});return canonical;}throw error instanceof RoutingProviderError?new RoutingProviderError(error.category,false,error.status):error;}
  }
}
export function routingProvider(signal:AbortSignal):HybridProvider {
  const transport=new RoutingTransport(signal),providers:RoutingProvider[]=[];
  if(process.env.ROUTE_HYBRID_ENABLED==="true"&&process.env.TRAIL_ROUTER_BASE_URL?.trim())providers.push(new TrailRouter(transport,process.env.TRAIL_ROUTER_BASE_URL.trim()));
  if(process.env.ORS_API_KEY?.trim())providers.push(new OpenRouteService(process.env.ORS_API_KEY.trim(),process.env.ORS_API_BASE_URL,transport));
  if(!providers.length&&!(enrichmentEnabled()&&(process.env.WAYMARKED_API_BASE_URL||process.env.ROUTE_OSM_STORE_DIR)))throw new RoutingProviderError("configuration",true);
  return new HybridProvider(transport,providers);
}

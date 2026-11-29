import { RoutingProviderError, distance, type CanonicalRoute, type GenerateLoop, type RoutingProvider } from "./domain.js";
import { RoutingTransport, providerJSON } from "./transport.js";
export class OpenRouteService implements RoutingProvider {
  readonly name = "ors";
  constructor(private readonly key: string, private readonly base = "https://api.heigit.org/openrouteservice", private readonly transport?: RoutingTransport) {}
  private viaVariant = 0;
  private viaCalls = 0;
  private viaPerimeter?: number;
  private seedOffset = 0;
  private seedCalls = 0;
  private proposedLength?: number;
  async generate(request: GenerateLoop, attempt: number, signal: AbortSignal): Promise<CanonicalRoute | null> {
    const profile = request.activityType === "hiking" ? "foot-hiking" : "foot-walking";
    const pair = (p: { latitude: number; longitude: number }) => [p.longitude, p.latitude];
    let coordinates = [pair(request.start)];
    let options: object = { round_trip: { length: this.proposedLength ?? request.targetDistanceM, points: 3, seed: ((request.variationSeed ?? 0) + this.seedOffset) % 1000000 + 1 } };
    // A required place already beside the start needs a normal loop, not two
    // degenerate out-and-back spokes. Canonical via validation still applies.
    // Collapse consecutive coincident vendor anchors; preserve canonical intent.
    const waypoints = (request.waypoints ?? []).filter((point,index,all) => index === 0 || distance(point,all[index-1]) > 1);
    const nearStartOnly = waypoints.every(point => distance(point,request.start) <= 50);
    const via = waypoints.length === 1 && distance(request.start, waypoints[0]) > 50 ? waypoints[0] : undefined;
    const multi = waypoints.length > 1 && !nearStartOnly;
    if (via) {
      // Allocate the fixed start↔via baseline before shaping the remaining
      // length. Opposite sides give outbound and return legs distinct corridors.
      const baseline = distance(request.start, via);
      const proposal = this.viaPerimeter ?? request.targetDistanceM;
      const halfBaseline = baseline / 2;
      const height = Math.sqrt(Math.max(0, (proposal / 4) ** 2 - halfBaseline ** 2));
      const bearing = Math.atan2(
        (((via.longitude - request.start.longitude + 540) % 360) - 180) * Math.cos(request.start.latitude * Math.PI / 180),
        via.latitude - request.start.latitude);
      const skew = [0, -0.2, 0.2][this.viaVariant % 3] + ((request.variationSeed ?? 0) % 7) * 0.03;
      const offset = (side: number) => {
        const along = halfBaseline + side * skew * baseline;
        const north = along * Math.cos(bearing) - side * height * Math.sin(bearing);
        const east = along * Math.sin(bearing) + side * height * Math.cos(bearing);
        return { latitude: request.start.latitude + north / 111320,
          longitude: ((request.start.longitude + east / (111320 * Math.max(0.1, Math.cos(request.start.latitude * Math.PI / 180))) + 540) % 360) - 180 };
      };
      const reverse = ((request.variationSeed ?? 0) + this.viaVariant) % 2 === 0 ? 1 : -1;
      coordinates = [pair(request.start), pair(offset(reverse)), pair(via), pair(offset(-reverse)), pair(request.start)]; options = {};
    }
    if (multi) {
      // All required anchors stay in user order. Shape only the longest leg;
      // correction changes the provider proposal, never target or acceptance.
      const anchors = [request.start, ...waypoints, request.start].filter((point,index,all) => index === 0 || distance(point,all[index-1]) > 1);
      const lengths = anchors.slice(1).map((p,i) => distance(anchors[i],p));
      const baseline = lengths.reduce((sum,value) => sum+value,0);
      const rankedLegs=lengths.map((length,index)=>({length,index})).sort((a,b)=>b.length-a.length);
      const leg = rankedLegs[this.viaVariant % rankedLegs.length].index;
      const a=anchors[leg], b=anchors[leg+1], length=lengths[leg];
      const proposal=this.viaPerimeter??request.targetDistanceM;
      const extra=Math.max(0,proposal-baseline);
      const height=Math.sqrt(Math.max(0,((length+extra)/2)**2-(length/2)**2));
      const bearing=Math.atan2((((b.longitude-a.longitude+540)%360)-180)*Math.cos(a.latitude*Math.PI/180),b.latitude-a.latitude);
      const side=((request.variationSeed??0)+this.viaVariant)%2===0?1:-1;
      const north=length/2*Math.cos(bearing)-side*height*Math.sin(bearing);
      const east=length/2*Math.sin(bearing)+side*height*Math.cos(bearing);
      const shaping={latitude:Math.max(-85,Math.min(85,a.latitude+north/111320)),longitude:((a.longitude+east/(111320*Math.max(.1,Math.cos(a.latitude*Math.PI/180)))+540)%360)-180};
      const routed=[...anchors];
      if(height>25)routed.splice(leg+1,0,shaping);
      coordinates=routed.map(pair); options={};
    }
    let response: Response;
    try {
      response = await (this.transport?.fetch.bind(this.transport) ?? fetch)(`${this.base.replace(/\/$/, "")}/v2/directions/${profile}/geojson`, {
        method: "POST", headers: { Authorization: this.key, "Content-Type": "application/json" },
        body: JSON.stringify({ coordinates, options: { ...options, avoid_features: ["ferries"] }, elevation: true, instructions: false }),
        signal: AbortSignal.any([signal, AbortSignal.timeout(8000)]),
      });
    } catch (error) {
      const category = signal.aborted || (error instanceof Error && ["AbortError", "TimeoutError"].includes(error.name)) ? "timeout" : "transport";
      throw new RoutingProviderError(category);
    }
    if (!response.ok) {
      if (response.status === 401 || response.status === 403) throw new RoutingProviderError("authorization", true, response.status);
      if (response.status === 429) throw new RoutingProviderError("quota", true, response.status);
      // ORS documents 2009 as no route and 2010 as no routable point.
      // Do not interpret an arbitrary 404 (wrong service URL) as no route.
      if (response.status === 400 || response.status === 404) {
        const body = await providerJSON(response,true).catch(() => null) as { error?: { code?: number } } | null;
        if (body?.error?.code === 2009 || body?.error?.code === 2010) {
          if (via || multi) this.advanceVia(); else this.advanceSeed();
          return null;
        }
      }
      throw new RoutingProviderError(response.status >= 500 ? "upstream" : "configuration", response.status < 500, response.status);
    }
    const payload = await providerJSON(response) as { metadata?: { attribution?: string }; features?: { geometry?: { coordinates?: unknown }; properties?: { ascent?: number; descent?:number; summary?: { ascent?: number; descent?:number } } }[] };
    if (!payload || typeof payload !== "object") throw new RoutingProviderError("invalid_response");
    const raw = payload.features?.[0]?.geometry?.coordinates;
    if (!Array.isArray(raw) || raw.length < 3 || raw.length > 100000) throw new RoutingProviderError("invalid_response");
    const points = raw.map((p: unknown) => {
      if (!Array.isArray(p) || !Number.isFinite(p[0]) || !Number.isFinite(p[1]) || Math.abs(p[0]) > 180 || Math.abs(p[1]) > 90) throw new RoutingProviderError("invalid_response");
      return { longitude: p[0] as number, latitude: p[1] as number, ...(Number.isFinite(p[2]) ? { altitude: p[2] as number } : {}) };
    });
    const distanceM = points.slice(1).reduce((sum, point, i) => sum + distance(points[i], point), 0);
    if ((via || multi) && distanceM > 0) {
      this.viaCalls++;
      if (Math.abs(distanceM / request.targetDistanceM - 1) > 0.1 && this.viaCalls < 2) {
        // Retry this shape immediately, deriving width from corrected perimeter
        // only after allowing for the baseline that cannot shrink.
        const anchors = [request.start,...waypoints,request.start];
        const baseline = anchors.slice(1).reduce((sum,p,i)=>sum+distance(anchors[i],p),0);
        const proposed = this.viaPerimeter ?? request.targetDistanceM;
        this.viaPerimeter = Math.max(baseline, Math.min(request.targetDistanceM * 1.5,
          proposed * request.targetDistanceM / distanceM));
      } else this.advanceVia();
    }
    if (!via && !multi) {
      this.seedCalls++;
      if (distanceM > 0 && Math.abs(distanceM / request.targetDistanceM - 1) > 0.1 && this.seedCalls < 2) {
        // Correct the provider proposal, never the acceptance target or geometry.
        const proposed = this.proposedLength ?? request.targetDistanceM;
        this.proposedLength = Math.max(request.targetDistanceM * 0.5, Math.min(request.targetDistanceM * 1.5, proposed * request.targetDistanceM / distanceM));
      } else this.advanceSeed();
    }
    const descent = payload.features?.[0]?.properties?.descent ?? payload.features?.[0]?.properties?.summary?.descent;
    const ascent = payload.features?.[0]?.properties?.ascent ?? payload.features?.[0]?.properties?.summary?.ascent;
    return { points, distanceM, provenance: { provider: "ors", canonical: false, attribution: "© openrouteservice by HeiGIT | © OpenStreetMap contributors" }, attribution: payload.metadata?.attribution?.slice(0,1000) || "© openrouteservice by HeiGIT | Data from OpenStreetMap", ...(typeof descent === "number" && Number.isFinite(descent) && descent >= 0 ? { elevationLossM: descent } : {}), ...(typeof ascent === "number" && Number.isFinite(ascent) && ascent >= 0 ? { elevationGainM: ascent } : {}) };
  }
  private advanceVia(): void {
    this.viaVariant++;
    this.viaCalls = 0;
    this.viaPerimeter = undefined;
  }
  private advanceSeed(): void {
    this.seedOffset++;
    this.seedCalls = 0;
    this.proposedLength = undefined;
  }
}

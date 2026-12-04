import { enrichmentEnabled } from "./enrichment.js";
import { readFileSync, readdirSync } from "node:fs";
import { createHash } from "node:crypto";
import { distance, segmentDistance, lineDistance, validGeometry, type Coordinate, type RouteQuality, type NearbyTrail } from "./domain.js";
type Tags=Record<string,string>;
export type OSMNode={type:"node";id:number;lat:number;lon:number;tags?:Tags};
export type OSMWay={type:"way";id:number;nodes:number[];tags?:Tags};
export type OSMRelation={type:"relation";id:number;members:{type:string;ref:number;role?:string}[];tags?:Tags};
export type OSMRegion={schemaVersion:1;dataVersion:string;bounds:[number,number,number,number];elements:(OSMNode|OSMWay|OSMRelation)[]};
type Edge={a:Coordinate;b:Coordinate;nodeA:number;nodeB:number;way:number;tags:Tags};
const coordinate=(n:OSMNode):Coordinate=>({latitude:n.lat,longitude:n.lon});
const pathTypes=new Set(["path","footway","pedestrian","bridleway","steps","cycleway"]);
const roadTypes=new Set(["motorway","trunk","primary","secondary","tertiary","unclassified","residential","living_street","service"]);
const denied=(tags:Tags)=>tags.route==="ferry"||tags.highway==="motorway"||tags.foot==="no"||tags.foot==="private"||(!["yes","designated","permissive"].includes(tags.foot??"")&&["no","private"].includes(tags.access??""));
const directionalFoot=(tags:Tags)=>(!!tags["oneway:foot"]&&!["no","0","false"].includes(tags["oneway:foot"]))||tags["foot:forward"]!==undefined||tags["foot:backward"]!==undefined;
const layer=(tags:Tags)=>`${tags.layer??"0"}:${["yes","viaduct"].includes(tags.bridge??"")?"bridge":tags.tunnel&&tags.tunnel!=="no"?"tunnel":"ground"}`;
const angle=(a:Coordinate,b:Coordinate,c:Coordinate,d:Coordinate)=>{const x=(b.longitude-a.longitude)*Math.cos(a.latitude*Math.PI/180),y=b.latitude-a.latitude,u=(d.longitude-c.longitude)*Math.cos(c.latitude*Math.PI/180),v=d.latitude-c.latitude;return Math.abs(x*u+y*v)/(Math.hypot(x,y)*Math.hypot(u,v)||1);};
export class OSMNetwork {
  readonly edges:Edge[]=[]; readonly nodes=new Map<number,OSMNode>(); readonly ways=new Map<number,OSMWay>(); private grid=new Map<string,Edge[]>();
  constructor(readonly regions:OSMRegion[], indexCrossings = true) {
    for(const region of regions) for(const e of region.elements) {if(e.type==="node")this.nodes.set(e.id,e);else if(e.type==="way")this.ways.set(e.id,e);}
    if (!indexCrossings) return;
    for(const way of this.ways.values()) { if(!way.tags?.highway&&way.tags?.route!=="ferry")continue; for(let i=1;i<way.nodes.length;i++){const a=this.nodes.get(way.nodes[i-1]),b=this.nodes.get(way.nodes[i]);if(!a||!b)continue;const edge={a:coordinate(a),b:coordinate(b),nodeA:a.id,nodeB:b.id,way:way.id,tags:way.tags??{}};this.edges.push(edge); const west=Math.floor(Math.min(a.lon,b.lon)*500),east=Math.floor(Math.max(a.lon,b.lon)*500),south=Math.floor(Math.min(a.lat,b.lat)*500),north=Math.floor(Math.max(a.lat,b.lat)*500);if((east-west+1)*(north-south+1)>1000)continue;for(let x=west;x<=east;x++)for(let y=south;y<=north;y++){const key=`${x}:${y}`;const list=this.grid.get(key)??[];list.push(edge);this.grid.set(key,list);}}}
  }
  private nearby(p:Coordinate):Edge[]{const x=Math.floor(p.longitude*500),y=Math.floor(p.latitude*500),result=new Set<Edge>();for(let dx=-1;dx<=1;dx++)for(let dy=-1;dy<=1;dy++)for(const edge of this.grid.get(`${x+dx}:${y+dy}`)??[])result.add(edge);return [...result];}
  private covered(p:Coordinate):boolean{return this.regions.some(r=>p.longitude>=r.bounds[0]&&p.latitude>=r.bounds[1]&&p.longitude<=r.bounds[2]&&p.latitude<=r.bounds[3]);}
  assess(points:Coordinate[],signal?:AbortSignal):RouteQuality {
    const fullLength=lineDistance(points),cumulative=[0];for(let i=1;i<points.length;i++)cumulative.push(cumulative[i-1]+distance(points[i-1],points[i]));
    let sampleCount=0,truncated=false;
    const routeAt=(at:number):Coordinate=>{at=Math.max(0,Math.min(fullLength,at));let lo=0,hi=cumulative.length-1;while(lo+1<hi){const mid=(lo+hi)>>1;if(cumulative[mid]<at)lo=mid;else hi=mid;}const t=(at-cumulative[lo])/(cumulative[hi]-cumulative[lo]||1);return {latitude:points[lo].latitude+t*(points[hi].latitude-points[lo].latitude),longitude:points[lo].longitude+t*(points[hi].longitude-points[lo].longitude)};};
    let total=0,matched=0,path=0,road=0,restricted=false; const events:{p:Coordinate;along:number;signal:boolean;node:number}[]=[];
    outer: for(let i=1;i<points.length;i++){
      const a=points[i-1],b=points[i],length=distance(a,b);if(!Number.isFinite(length)||length===0)continue;
      // Bounded metric sampling follows traversed edges rather than treating every nearby signal as a stop.
      const steps=Math.min(1000,Math.max(1,Math.ceil(length/15)));
      for(let j=0;j<steps;j++) { if(++sampleCount>10000||signal?.aborted){truncated=true;break outer;} const t=(j+.5)/steps,p={latitude:a.latitude+(b.latitude-a.latitude)*t,longitude:a.longitude+(b.longitude-a.longitude)*t},weight=length/steps;total+=weight;if(!this.covered(p))continue;
        const allNearby=this.nearby(p);if(allNearby.length>800)truncated=true;const nearby=allNearby.sort((a,b)=>segmentDistance(p,a.a,a.b)-segmentDistance(p,b.a,b.b)).slice(0,800);const best=nearby.filter(e=>angle(a,b,e.a,e.b)>.8).map(e=>({e,d:segmentDistance(p,e.a,e.b)})).filter(x=>x.d<=20).sort((x,y)=>x.d-y.d)[0]?.e;if(!best)continue;
        matched+=weight;if(denied(best.tags))restricted=true; if(pathTypes.has(best.tags.highway??""))path+=weight;else if(roadTypes.has(best.tags.highway??""))road+=weight;
        // Only a transverse at-grade road intersection is crossing evidence. Parallel roadside signals earn none.
        for(const other of nearby) {if(other.way===best.way||!roadTypes.has(other.tags.highway??"")||layer(other.tags)!==layer(best.tags))continue;
          const shared=[best.nodeA,best.nodeB].find(id=>id===other.nodeA||id===other.nodeB); const crossing=shared?this.nodes.get(shared):undefined;
          // A shared topological node is authoritative. Geometrically close passes without topology remain unknown.
          if(!crossing||distance(p,coordinate(crossing))>17)continue;
          if(angle(a,b,other.a,other.b)>.98&&!["crossing","traffic_signals"].includes(crossing.tags?.highway??"")&&!crossing.tags?.crossing)continue;
          const pCross=coordinate(crossing),along=total-weight/2;
          // Verify an actual side-to-side traversal. Approaching then turning back or passing a one-sided T junction is not a crossing.
          const before=routeAt(along-25),after=routeAt(along+25),rx=(other.b.longitude-other.a.longitude)*Math.cos(p.latitude*Math.PI/180),ry=other.b.latitude-other.a.latitude;
          const side=(q:Coordinate)=>rx*(q.latitude-pCross.latitude)-ry*(q.longitude-pCross.longitude)*Math.cos(p.latitude*Math.PI/180);
          if(side(before)*side(after)>=0||Math.min(segmentDistance(pCross,a,b),distance(p,pCross))>8)continue;
          const tag=crossing.tags??{};
          const px=(best.b.longitude-best.a.longitude)*Math.cos(p.latitude*Math.PI/180),py=best.b.latitude-best.a.latitude;
          const roadSides=nearby.filter(e=>roadTypes.has(e.tags.highway??"")&&layer(e.tags)===layer(best.tags)&&(e.nodeA===shared||e.nodeB===shared)).map(e=>e.nodeA===shared?e.b:e.a).map(q=>px*(q.latitude-pCross.latitude)-py*(q.longitude-pCross.longitude)*Math.cos(p.latitude*Math.PI/180));
          const explicitCrossing=tag.highway==="crossing"||(tag.crossing!==undefined&&tag.crossing!=="no");
          if(!explicitCrossing&&!(roadSides.some(s=>s>1e-10)&&roadSides.some(s=>s< -1e-10)))continue;
          const signal=tag.crossing==="traffic_signals"||tag["crossing:signals"]==="yes"||tag.highway==="traffic_signals"||best.tags.crossing==="traffic_signals";
          const previous=events.at(-1);if(previous&&previous.node===crossing.id&&along-previous.along<45) {previous.signal ||= signal;} else events.push({p:pCross,along,signal,node:crossing.id});
        }
      }
    }
    const fraction=fullLength?matched/fullLength:0,coverage=fraction>=.9&&!truncated?"complete":fraction>=.1?"partial":"unknown";
    return {policyVersion:"hybrid-v1",algorithmVersion:"osm-topology-v1",...(this.regions.length?{dataVersion:[...new Set(this.regions.map(r=>r.dataVersion))].sort().join(";").slice(0,200)}:{}),coverage,coverageFraction:Math.round(fraction*1000)/1000,confidence:coverage==="complete"?"supported":coverage==="partial"?"limited":"unknown",...(coverage!=="unknown"?{mappedCrossings:events.length,signalCrossings:events.filter(e=>e.signal).length,...(coverage==="complete"?{pathFraction:path/Math.max(1,matched),roadFraction:road/Math.max(1,matched),surfaceEvidence:"osm" as const}:{})}:{}),...(restricted?{restricted:true}:{})};
  }
  *mappedTrails(start?: Coordinate, radiusM = 5000, ids?: Set<string>): Generator<NearbyTrail> {
    const seen=new Set<string>();
    for(const region of this.regions)for(const element of region.elements){
      if(element.type!=="relation"||seen.has(String(element.id))||!(["foot","walking","hiking"].includes(element.tags?.route??"")&&element.tags?.type==="route"))continue;
      seen.add(String(element.id)); if(ids&&!ids.has(String(element.id)))continue;
      // Never infer missing, nested, restricted or directional route topology.
      // Alternative/excursion arms are explicitly outside the main relation.
      if(denied(element.tags??{})||directionalFoot(element.tags??{})||element.members.some(m=>m.type==="relation"||(m.type==="node"&&(!this.nodes.has(m.ref)||denied(this.nodes.get(m.ref)!.tags??{})))))continue;
      const members=element.members.filter(m=>m.type==="way"&&!["alternative","excursion"].includes(m.role??""));
      const ways=members.map(m=>{const way=this.ways.get(m.ref),tags=way?.tags??{};const directional=!!m.role||directionalFoot(tags);return way&&!directional&&!denied(tags)&&way.nodes.length>=2&&way.nodes.every(n=>this.nodes.has(n)&&!denied(this.nodes.get(n)!.tags??{}))?way:undefined;});
      if(!ways.length||ways.some(w=>!w))continue;
      const adjacency=new Map<number,Set<number>>(),edges=new Set<string>();
      const edgeKey=(a:number,b:number)=>a<b?`${a}:${b}`:`${b}:${a}`;
      let repeated=false;
      for(const way of ways)for(let i=1;i<way!.nodes.length;i++){
        const a=way!.nodes[i-1],b=way!.nodes[i],key=edgeKey(a,b);
        // Repeated/self edges need ordered traversal semantics this source does
        // not implement. Reject rather than silently deduplicating the route.
        if(a===b||edges.has(key)){repeated=true;break;}
        edges.add(key);
        for(const [from,to] of [[a,b],[b,a]]){const neighbors=adjacency.get(from)??new Set<number>();neighbors.add(to);adjacency.set(from,neighbors);}
      }
      if(repeated)continue;
      const remaining=new Set(edges),chains:number[][]=[];
      const walk=(from:number,to:number)=>{
        const chain=[from,to];remaining.delete(edgeKey(from,to));
        while(adjacency.get(to)!.size===2){
          const next=[...adjacency.get(to)!].find(n=>remaining.has(edgeKey(to,n)));
          if(next===undefined)break;
          remaining.delete(edgeKey(to,next));chain.push(next);to=next;
        }
        chains.push(chain);
      };
      // Stop at every junction, including one inside a way. No selected arm or
      // connector ever passes through it. Sorting makes section identity stable
      // across relation/member ordering and source orientation changes.
      for(const node of [...adjacency.keys()].sort((a,b)=>a-b))if(adjacency.get(node)!.size!==2)
        for(const next of [...adjacency.get(node)!].sort((a,b)=>a-b))if(remaining.has(edgeKey(node,next)))walk(node,next);
      // Components with only degree-two nodes are closed cycles. Preserve all
      // source edges once, with a deterministic start and orientation.
      for(const node of [...adjacency.keys()].sort((a,b)=>a-b))
        for(const next of [...adjacency.get(node)!].sort((a,b)=>a-b))if(remaining.has(edgeKey(node,next)))walk(node,next);
      const section=chains.length>1||[...adjacency.values()].some(neighbors=>neighbors.size>2);
      for(const chain of chains){
        const points=chain.map(n=>coordinate(this.nodes.get(n)!));if(start&&distance(start,points[0])>distance(start,points.at(-1)!))points.reverse();if(!validGeometry(points))continue;
        const accessOffsetM=start?distance(start,points[0]):0,distanceM=lineDistance(points);if(accessOffsetM>radiusM||distanceM<100||(start&&distanceM>100000))continue;
        const id=String(element.id),name=element.tags?.name??element.tags?.ref??"",attribution="© OpenStreetMap contributors";
        const sectionId=section?createHash("sha256").update(chain.slice(1).map((n,i)=>edgeKey(chain[i],n)).sort().join(";")).digest("hex").slice(0,16):"";
        yield {id:`osm-relation-${id}${section?`-section-${sectionId}`:""}`,name,points,distanceM,accessOffsetM,start:points[0],shape:distance(points[0],points.at(-1)!)<=(start?100:0)?"loop":"point_to_point",attribution,...(section?{section:true}:{}),provenance:{provider:"osm",trailId:id,trailName:name,trailURL:`https://www.openstreetmap.org/relation/${id}`,attribution,canonical:!section}};
      }
    }
  }
  trails(start:Coordinate,radiusM=5000,ids?:Set<string>):NearbyTrail[]{
    return [...this.mappedTrails(start,radiusM,ids)]
      .sort((a,b)=>a.accessOffsetM-b.accessOffsetM||a.id.localeCompare(b.id)).slice(0,8)
      .map(trail=>({...trail,quality:this.assess(trail.points)}));
  }
}
let cached:{path:string;network:OSMNetwork}|undefined;
export function osmNetwork():OSMNetwork {if(!enrichmentEnabled())return new OSMNetwork([]);const path=process.env.ROUTE_OSM_STORE_DIR??"";if(cached?.path===path)return cached.network;const regions:OSMRegion[]=[];if(path){try{for(const file of readdirSync(path).filter(f=>f.endsWith(".json")).slice(0,40)){const r=JSON.parse(readFileSync(`${path}/${file}`,"utf8")) as OSMRegion;if(r.schemaVersion===1&&Array.isArray(r.bounds)&&r.bounds.length===4&&Array.isArray(r.elements)&&typeof r.dataVersion==="string")regions.push(r);}}catch(error){console.error("route_planning topology_load_failed",{category:error instanceof SyntaxError?"invalid_data":"configuration"});}}const network=new OSMNetwork(regions);cached={path,network};return network;}

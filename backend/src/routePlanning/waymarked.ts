import { enrichmentEnabled } from "./enrichment.js";
import { createHash } from "node:crypto";
import { RoutingProviderError, distance, lineDistance, validGeometry, type Coordinate, type NearbyTrail } from "./domain.js";
import { osmNetwork } from "./osmNetwork.js";
import { RoutingTransport, providerJSON } from "./transport.js";
const mercator=(p:Coordinate)=>[p.longitude*20037508.342789244/180,Math.log(Math.tan((90+Math.max(-85,Math.min(85,p.latitude)))*Math.PI/360))*6378137];
const fromMercator=(p:number[]):Coordinate=>({longitude:p[0]/20037508.342789244*180,latitude:(2*Math.atan(Math.exp(p[1]/6378137))-Math.PI/2)*180/Math.PI});
function forbidden(tags:any):boolean{return tags?.route==="ferry"||tags?.foot==="no"||tags?.foot==="private"||(!["yes","designated","permissive"].includes(tags?.foot)&&["no","private"].includes(tags?.access));}
/** Full details contain EPSG:3857 ordered OSM ways. Never use simplified rendering segments. */
export function waymarkedTrails(detail:any,start:Coordinate):NearbyTrail[]{
  const chains:Coordinate[][]=[];let truncated=false;
  function visit(node:any,depth=0):void {
    if(!node||depth>30){truncated=true;return;}
    if(node.route_type==="route"){if(!Array.isArray(node.main)||node.main.length>1000)truncated=true;for(const s of (Array.isArray(node.main)?node.main:[]).slice(0,1000))visit(s,depth+1);}
    else if(node.route_type==="split"){const branches=[...(Array.isArray(node.forward)?node.forward:[]),...(Array.isArray(node.backward)?node.backward:[])];if(branches.length>1000||!Array.isArray(node.forward)||!Array.isArray(node.backward))truncated=true;for(const s of branches.slice(0,1000))visit(s,depth+1);}
    else if(node.route_type==="linear"){
      let current:Coordinate[]=[];if(!Array.isArray(node.ways)||node.ways.length>10000)truncated=true;
      for(const way of (Array.isArray(node.ways)?node.ways:[]).slice(0,10000)){
        if(forbidden(way.tags)){truncated=true;if(current.length>2)chains.push(current);current=[];continue;}
        const coords=way.geometry?.coordinates;if(!Array.isArray(coords)||coords.length>100000){truncated=true;if(current.length>2)chains.push(current);current=[];continue;}
        let points:Coordinate[]=coords.map((p:any)=>Array.isArray(p)&&Number.isFinite(p[0])&&Number.isFinite(p[1])?fromMercator(p):{latitude:NaN,longitude:NaN});
        if(!points.length||points.some(p=>!Number.isFinite(p.latitude)||!Number.isFinite(p.longitude))){truncated=true;if(current.length>2)chains.push(current);current=[];continue;}
        if(current.length&&distance(current.at(-1)!,points.at(-1)!)<1)points=points.reverse();
        if(current.length&&distance(current.at(-1)!,points[0])>1){if(current.length>2)chains.push(current);current=[];}
        current.push(...(current.length?points.slice(1):points));if(current.length>100000){truncated=true;current=[];break;}
      }
      if(current.length>2)chains.push(current);
    } else truncated=true;
  }
  visit(detail.route);
  const id=String(detail.id),parentName=String(detail.name??detail.ref??"").slice(0,250),attribution="Waymarked Trails | © OpenStreetMap contributors";
  return chains.filter(validGeometry).flatMap((original,index)=>{
    // Access offset describes the actual adopted endpoint, never the closest point along an open trail.
    const points=distance(start,original[0])<=distance(start,original.at(-1)!)?original:[...original].reverse();
    const accessOffsetM=distance(start,points[0]);if(accessOffsetM>5000)return [];
    const distanceM=lineDistance(points);if(distanceM<100||distanceM>100000)return [];
    const section=truncated||chains.length>1,closed=distance(points[0],points.at(-1)!)<=100;
    return [{id:`waymarked-${id}-${index}`,name:parentName,points,distanceM,accessOffsetM,start:points[0],shape:closed?"loop" as const:"point_to_point" as const,attribution,section,provenance:{provider:"waymarked" as const,trailId:id,trailName:parentName,trailURL:`https://hiking.waymarkedtrails.org/#route?id=${id}`,attribution,canonical:!section},quality:osmNetwork().assess(points)}];
  }).sort((a,b)=>a.accessOffsetM-b.accessOffsetM);
}
const cache=new Map<string,{expires:number;routes:NearbyTrail[]}>();
export async function nearbyTrails(start:Coordinate,signal:AbortSignal, sharedTransport?:RoutingTransport, maxDetails=5):Promise<NearbyTrail[]>{
  if(!enrichmentEnabled())throw new RoutingProviderError("configuration",true);
  const local=osmNetwork().trails(start),base=process.env.WAYMARKED_API_BASE_URL?.trim();if(!base)return local;
  const key=createHash("sha256").update(`${base}:${Math.floor(start.latitude*100)}:${Math.floor(start.longitude*100)}`).digest("hex"),old=cache.get(key);
  const rebase=(r:NearbyTrail)=>{const points=distance(start,r.points[0])<=distance(start,r.points.at(-1)!)?r.points:[...r.points].reverse();return {...r,points,start:points[0],accessOffsetM:distance(start,points[0])};};
  if(old&&old.expires>Date.now())return [...local,...old.routes.map(rebase)].filter(r=>r.accessOffsetM<=5000).sort((a,b)=>a.accessOffsetM-b.accessOffsetM).slice(0,8);
  const transport=sharedTransport??new RoutingTransport(signal),[x,y]=mercator(start),radius=5000/Math.cos(start.latitude*Math.PI/180);
  const url=new URL(`${base.replace(/\/$/,"")}/list/by_area`);url.searchParams.set("bbox",[x-radius,y-radius,x+radius,y+radius].join(","));url.searchParams.set("limit","40");
  let routes=[...local];
  try{
    const list=await providerJSON(await transport.fetch(url));const items=(Array.isArray(list.results)?list.results:[]).filter((r:any)=>r.type==="relation"&&Number.isSafeInteger(r.id));
    const priority=(group:string)=>({LOC:0,REG:1,NAT:2,INT:3}[group]??4);items.sort((a:any,b:any)=>priority(a.group)-priority(b.group));
    for(const item of items.slice(0,maxDetails)){if(!transport.available)break;try{routes.push(...waymarkedTrails(await providerJSON(await transport.fetch(`${base.replace(/\/$/,"")}/details/relation/${item.id}`)),start));}catch(error){if(signal.aborted)throw error;console.error("route_planning trail_detail_failed",{category:"provider"});}}
  }catch(error){if(signal.aborted)throw error;if(!routes.length)throw error;console.error("route_planning trail_discovery_partial",{category:"provider"});}
  routes=routes.sort((a,b)=>a.accessOffsetM-b.accessOffsetM).slice(0,8);cache.set(key,{expires:Date.now()+15*60000,routes});if(cache.size>100)cache.delete(cache.keys().next().value!);return routes;
}

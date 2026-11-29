// Bounded offline provider-only replay: no network, database or credentials.
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { generateLoops, compareQuality } from '../dist/routePlanning/generateLoops.js';
import { HybridProvider } from '../dist/routePlanning/hybrid.js';
import { RoutingTransport } from '../dist/routePlanning/transport.js';
import { osmNetwork } from '../dist/routePlanning/osmNetwork.js';
import { nearbyTrails } from '../dist/routePlanning/waymarked.js';
import { enrichmentEnabled, routePolicy, providerQuality } from '../dist/routePlanning/enrichment.js';
import { routePage } from '../dist/routePlanning/pages.js';
const dir=mkdtempSync(join(tmpdir(),'provider-only-'));
const previous={...process.env}, originalFetch=globalThis.fetch;
let calls=0;
globalThis.fetch=async()=>{calls++;throw new Error('Network must not be used by discovery');};
try {
  process.env.ROUTE_HYBRID_ENABLED='true';
  delete process.env.ROUTE_ENRICHMENT_ENABLED;
  assert.equal(enrichmentEnabled(),false,'enrichment defaults off');
  process.env.ROUTE_ENRICHMENT_ENABLED='false';
  process.env.ROUTE_OSM_STORE_DIR=dir;
  process.env.WAYMARKED_API_BASE_URL='https://invalid.example';
  writeFileSync(join(dir,'poisoned.json'),'invalid JSON: loader must never read this');
  assert.equal(osmNetwork().regions.length,0,'mounted data is not loaded');
  const signal=new AbortController().signal;
  const request={start:{latitude:0,longitude:0},targetDistanceM:10000,activityType:'running'};
  const quality={policyVersion:'hybrid-v1',algorithmVersion:'osm-topology-v1',coverage:'unknown',coverageFraction:0,confidence:'unknown',surfaceEvidence:'provider',pathFraction:.8,trailRouterGreenScore:.9};
  const loop=(heading=0)=>{
    const radius=10000/(2*Math.PI)/111195;
    const points=Array.from({length:81},(_,i)=>{const a=i*2*Math.PI/80,x=radius*(1-Math.cos(a)),y=radius*Math.sin(a);return{longitude:x*Math.cos(heading)-y*Math.sin(heading),latitude:x*Math.sin(heading)+y*Math.cos(heading)};});
    return{points,distanceM:10000,attribution:'fixture',quality,provenance:{provider:'trailrouter',attribution:'fixture',canonical:false}};
  };
  let tr=0,ors=0;
  const provider=new HybridProvider(new RoutingTransport(signal),[
    {name:'trailrouter',generate:async()=>{tr++;return loop();}},
    {name:'ors',generate:async()=>{ors++;return loop(2);}},
  ]);
  const routes=await generateLoops(request,provider,signal);
  assert.equal(tr,2,'Trail Router still gets its bounded proposals');
  assert.ok(ors>0,'ORS fallback remains available');
  assert.ok(routes.length>0);
  for(const r of routes){assert.equal(r.quality.coverage,'unknown');assert.equal(r.quality.mappedCrossings,undefined);assert.equal(r.quality.trailRouterGreenScore,.9);assert.equal(r.quality.pathFraction,.8);}
  const geometry=loop().points;
  const via={...request,waypoints:[geometry[40]]};
  tr=0;ors=0;
  await generateLoops(via,new HybridProvider(new RoutingTransport(signal),[{name:'trailrouter',generate:async()=>{tr++;return loop();}},{name:'ors',generate:async()=>{ors++;return loop();}}]),signal);
  assert.equal(tr,0,'required-place shaping remains ORS-owned');assert.ok(ors>0);
  await assert.rejects(nearbyTrails(request.start,signal),e=>e.category==='configuration');
  assert.equal(calls,0,'no Waymarked network calls');
  assert.equal(providerQuality({...quality,restricted:true}).restricted,true,'known access restrictions survive the mode change');
  const historical={...loop(),quality:{...quality,coverage:'complete',confidence:'supported',surfaceEvidence:'osm',mappedCrossings:0,pathFraction:1}};
  assert.ok(compareQuality(historical,loop())>0,'old OSM zero crossings/path fraction earn no rank bonus');
  const pages=new Map();const store={get:async token=>pages.get(token)??null,put:async(token,page)=>{pages.set(token,page);}};
  const candidates=Array.from({length:4},(_,i)=>({...routes[0],id:String(i)}));
  const page=await routePage('owner',request,candidates,store);
  assert.ok(page.nextPageToken);
  assert.equal((await routePage('owner',{...request,pageToken:page.nextPageToken},undefined,store)).candidates.length,1);
  assert.equal(await routePage('other',{...request,pageToken:page.nextPageToken},undefined,store),null);
  process.env.ROUTE_ENRICHMENT_ENABLED='true';
  assert.equal(routePolicy(),'hybrid-enriched-v5');
  assert.equal(await routePage('owner',{...request,pageToken:page.nextPageToken},undefined,store),null,'mode change expires old ranked continuation');
  console.info('Provider-only replay passed: TR + ORS, via, no discovery/index, unknown crossings, scenery, ranking and private continuation.');
} finally {
  globalThis.fetch=originalFetch;
  for(const key of Object.keys(process.env))if(!(key in previous))delete process.env[key];
  Object.assign(process.env,previous);rmSync(dir,{recursive:true,force:true});
}

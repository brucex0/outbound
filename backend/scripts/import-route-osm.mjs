#!/usr/bin/env node
// Import retained raw Overpass/OSM JSON without removing topology or access/layer tags.
import {readFile,writeFile,mkdir} from 'node:fs/promises';
import path from 'node:path';
const [input,output,bbox,version]=process.argv.slice(2);
if(!input||!output||!bbox||!version)throw Error('Usage: node scripts/import-route-osm.mjs raw-osm.json output-dir west,south,east,north data-version');
const bounds=bbox.split(',').map(Number);if(bounds.length!==4||!bounds.every(Number.isFinite)||bounds[0]>=bounds[2]||bounds[1]>=bounds[3])throw Error('Invalid explicit coverage bounds');
const raw=JSON.parse(await readFile(input,'utf8'));if(!Array.isArray(raw.elements))throw Error('Raw OSM elements required');
// Overpass out-geom exports can duplicate coordinates in ways and relation members.
// Keep every field used by OSMRegion, including all tags and exact topology,
// while omitting unused rendering geometry/metadata from the runtime snapshot.
const tags=e=>e.tags===undefined?{}:{tags:e.tags};
const nodes=raw.elements.filter(e=>e.type==='node'&&Number.isFinite(e.lat)&&Number.isFinite(e.lon)).map(e=>({type:e.type,id:e.id,lat:e.lat,lon:e.lon,...tags(e)}));const ids=new Set(nodes.map(n=>n.id));
if(raw.elements.some(e=>e.type==='way'&&e.tags?.highway&&(!Array.isArray(e.nodes)||!e.nodes.every(id=>ids.has(id)))))throw Error('Incomplete highway topology: fetch all way nodes before importing');
const ways=raw.elements.filter(e=>e.type==='way'&&Array.isArray(e.nodes)&&e.nodes.every(id=>ids.has(id))).map(e=>({type:e.type,id:e.id,nodes:e.nodes,...tags(e)}));
const wayIds=new Set(ways.map(w=>w.id));const relations=raw.elements.filter(e=>e.type==='relation'&&e.tags?.type==='route'&&e.members?.filter(m=>m.type==='way').every(m=>wayIds.has(m.ref))).map(e=>({type:e.type,id:e.id,...tags(e),members:e.members.map(m=>({type:m.type,ref:m.ref,role:m.role??""}))}));
await mkdir(output,{recursive:true});await writeFile(path.join(output,`${version.replace(/[^a-zA-Z0-9_-]/g,'_')}.json`),JSON.stringify({schemaVersion:1,dataVersion:version,bounds,elements:[...nodes,...ways,...relations]}));
console.info('route_osm imported',{nodes:nodes.length,ways:ways.length,relations:relations.length});

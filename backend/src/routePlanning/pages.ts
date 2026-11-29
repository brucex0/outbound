import { routePolicy } from "./enrichment.js";
import { createHash,randomUUID } from "node:crypto";
import { gzipSync,gunzipSync } from "node:zlib";
import { mkdir,readFile,writeFile,unlink,readdir,stat } from "node:fs/promises";
import { getFirestore } from "firebase-admin/firestore";
import { getFirebaseApp } from "../services/firebaseAuth.js";
import {RouteGenerationCancelled,RoutingProviderError} from "./domain.js";
import type { Candidate,GenerateLoop } from "./domain.js";
type StoredPage={owner:string;intent:string;expires:number;payload:Buffer};
export interface RoutePageStore { get(token:string):Promise<StoredPage|null>; put(token:string,page:StoredPage):Promise<void> }
class FirestorePageStore implements RoutePageStore {
  private collection(){return getFirestore(getFirebaseApp()).collection("privateRoutePages");}
  async get(token:string):Promise<StoredPage|null>{const data=(await this.collection().doc(token).get()).data();return data?{owner:data.owner,intent:data.intent,expires:data.expiresAt.toMillis(),payload:data.payload}:null;}
  async put(token:string,page:StoredPage):Promise<void>{await this.collection().doc(token).set({owner:page.owner,intent:page.intent,expiresAt:new Date(page.expires),payload:page.payload});}
}
class FilePageStore implements RoutePageStore {
  constructor(private readonly dir:string){}
  async get(token:string):Promise<StoredPage|null>{try{const d=JSON.parse(await readFile(`${this.dir}/${token}.json`,"utf8"));if(d.expires<Date.now()){await unlink(`${this.dir}/${token}.json`);return null;}return {...d,payload:Buffer.from(d.payload,"base64")};}catch(e){if((e as NodeJS.ErrnoException).code==="ENOENT")return null;throw e;}}
  async put(token:string,page:StoredPage):Promise<void>{await mkdir(this.dir,{recursive:true,mode:0o700});
    for(const file of (await readdir(this.dir)).filter(f=>/^[0-9a-f-]+\.json$/.test(f)).slice(0,200)){const path=`${this.dir}/${file}`;try{if((await stat(path)).mtimeMs<Date.now()-15*60000)await unlink(path);}catch(error){if((error as NodeJS.ErrnoException).code!=="ENOENT")console.error("route_planning continuation_cleanup_failed",{category:"filesystem"});}}await writeFile(`${this.dir}/${token}.json`,JSON.stringify({...page,payload:page.payload.toString("base64")}),{mode:0o600});}
}
let defaultStore:RoutePageStore|undefined;
function store():RoutePageStore{return defaultStore??=(process.env.ROUTE_PAGE_STORE_DIR?new FilePageStore(process.env.ROUTE_PAGE_STORE_DIR):new FirestorePageStore());}
function intent(request:GenerateLoop):string{return createHash("sha256").update(JSON.stringify({start:request.start,waypoints:request.waypoints??[],targetDistanceM:request.targetDistanceM,activityType:request.activityType,preference:request.preference??"balanced",shape:request.shape??"loop",policy:routePolicy()})).digest("hex");}
export async function routePage(owner:string,request:GenerateLoop,candidates?:Candidate[],storage?:RoutePageStore,signal?:AbortSignal,deadline=Date.now()+25000):Promise<{candidates:Candidate[];nextPageToken?:string}|null>{
  const bounded=async<T>(operation:Promise<T>):Promise<T>=>{
    const remaining=Math.min(1000,deadline-Date.now());if(remaining<=0)throw new RoutingProviderError("timeout");if(signal?.aborted)throw new RouteGenerationCancelled();
    let timer:ReturnType<typeof setTimeout>|undefined;let onAbort:(()=>void)|undefined;
    try{return await Promise.race([operation,new Promise<never>((_,reject)=>{timer=setTimeout(()=>reject(new RoutingProviderError("timeout")),remaining);onAbort=()=>reject(Date.now()>=deadline?new RoutingProviderError("timeout"):new RouteGenerationCancelled());signal?.addEventListener("abort",onAbort,{once:true});})]);}finally{if(timer)clearTimeout(timer);if(onAbort)signal?.removeEventListener("abort",onAbort);}
  };
  const ownerHash=createHash("sha256").update(owner).digest("hex"),requestIntent=intent(request);
  if(request.pageToken){const page=await bounded((storage??store()).get(request.pageToken));if(!page||page.owner!==ownerHash||page.intent!==requestIntent||page.expires<Date.now())return null;candidates=JSON.parse(gunzipSync(page.payload,{maxOutputLength:16*1024*1024}).toString("utf8")) as Candidate[];}
  if(!candidates)return null;
  const remaining=candidates.slice(3),result=candidates.slice(0,3);let nextPageToken:string|undefined;
  if(remaining.length&&deadline>Date.now()&&!signal?.aborted){
    const payload=gzipSync(Buffer.from(JSON.stringify(remaining)));
    // Optional continuation failure must not erase the already validated first page.
    if(payload.length<=800000){try{nextPageToken=randomUUID();await bounded((storage??store()).put(nextPageToken,{owner:ownerHash,intent:requestIntent,expires:Date.now()+15*60000,payload}));}catch(error){if(error instanceof RouteGenerationCancelled)throw error;nextPageToken=undefined;console.error("route_planning continuation_store_failed",{category:"storage"});}}
    else console.info("route_planning continuation_omitted",{category:"size_limit"});
  }
  if(signal?.aborted&&Date.now()<deadline)throw new RouteGenerationCancelled();
  return {candidates:result,...(nextPageToken?{nextPageToken}:{})};
}

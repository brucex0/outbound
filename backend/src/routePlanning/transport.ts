import { RouteGenerationCancelled, RoutingProviderError } from "./domain.js";
/** Every adapter and discovery/full-geometry lookup spends this same real HTTP budget. */
export class RoutingTransport {
  calls=0;
  readonly signal: AbortSignal;
  constructor(readonly caller: AbortSignal, readonly maxCalls=6) { this.signal=AbortSignal.any([caller,AbortSignal.timeout(25000)]); }
  get callerCancelled(): boolean { return this.caller.aborted && this.signal.reason===this.caller.reason; }
  get available(): boolean { return this.calls<this.maxCalls && !this.signal.aborted; }
  async fetch(url: string|URL, init: RequestInit={}): Promise<Response> {
    if(this.callerCancelled) throw new RouteGenerationCancelled();
    if(!this.available) throw new RoutingProviderError("timeout");
    this.calls++;
    try { return await fetch(url,{...init,redirect:"manual",signal:AbortSignal.any([this.signal,AbortSignal.timeout(8000)])}); }
    catch(error) { if(this.callerCancelled) throw new RouteGenerationCancelled(); throw new RoutingProviderError(this.signal.aborted || (error instanceof Error && ["AbortError","TimeoutError"].includes(error.name)) ? "timeout":"transport"); }
  }
}
export async function providerJSON(response: Response, allowError=false): Promise<any> {
  if(!response.ok&&!allowError) throw new RoutingProviderError(response.status===401||response.status===403?"authorization":response.status===429?"quota":response.status>=500?"upstream":"configuration",response.status<500,response.status);
  // Providers cannot expand a bounded request into an unbounded response in memory.
  const reader=response.body?.getReader(); if(!reader) throw new RoutingProviderError("invalid_response");
  const chunks: Uint8Array[]=[]; let bytes=0;
  while(true) { const {done,value}=await reader.read(); if(done) break; bytes+=value.length; if(bytes>16*1024*1024) { await reader.cancel(); throw new RoutingProviderError("invalid_response"); } chunks.push(value); }
  try { return JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { throw new RoutingProviderError("invalid_response"); }
}

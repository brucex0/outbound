import { createCipheriv, createDecipheriv, createHash, randomBytes } from "node:crypto";
import { existsSync, lstatSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { z } from "zod";

const tokenSchema = z.object({ access_token: z.string().min(1).max(16384), refresh_token: z.string().min(1).max(16384),
  token_type: z.string().refine(v => v.toLowerCase() === "bearer"), expires_in: z.number().int().positive(),
  refresh_token_expires_in: z.number().int().positive().optional() });
const permissionSchema = z.array(z.string().max(100)).max(32);
export type Link = { providerUserId: string; accessToken: string; refreshToken: string; expiresAt: number; permissions: string[] };
export interface LinkStore { get(user: string): Link | undefined; put(user: string, link: Link): void; remove(user: string): void }
export type Result = "started" | "connected" | "denied" | "invalid_state" | "invalid_callback" | "provider_failed" | "identity_conflict" | "disconnected";
export class OAuthFailure extends Error { constructor(public readonly result: Result) { super(result); } }

// A deliberately local-only, single-process store. The entire file, including
// identity mapping, is authenticated-encrypted. Never use this for cloud hosting.
export class EncryptedLocalLinkStore implements LinkStore {
  private links: Record<string, Link> = {};
  constructor(private path: string, private key: Buffer) {
    if (key.length !== 32) throw new Error("garmin_invalid_storage_key");
    if (existsSync(path)) {
      const stat = lstatSync(path);
      if (!stat.isFile() || (stat.mode & 0o077)) throw new Error("garmin_unsafe_storage_permissions");
      const bytes = readFileSync(path);
      const decipher = createDecipheriv("aes-256-gcm", key, bytes.subarray(0, 12));
      decipher.setAuthTag(bytes.subarray(12, 28));
      this.links = JSON.parse(Buffer.concat([decipher.update(bytes.subarray(28)), decipher.final()]).toString());
    }
  }
  get(user: string) { return this.links[hash(user)]; }
  put(user: string, link: Link) {
    const owner = hash(user);
    if (Object.entries(this.links).some(([id, item]) => id !== owner && item.providerUserId === link.providerUserId)) throw new OAuthFailure("identity_conflict");
    const next = { ...this.links, [owner]: link };
    this.persist(next); this.links = next;
  }
  remove(user: string) { const next = { ...this.links }; delete next[hash(user)]; this.persist(next); this.links = next; }
  private persist(next: Record<string, Link>) {
    const iv = randomBytes(12), cipher = createCipheriv("aes-256-gcm", this.key, iv);
    const body = Buffer.concat([cipher.update(JSON.stringify(next)), cipher.final()]);
    const temp = `${this.path}.${randomBytes(12).toString("hex")}.tmp`;
    writeFileSync(temp, Buffer.concat([iv, cipher.getAuthTag(), body]), { mode: 0o600, flag: "wx" });
    renameSync(temp, this.path);
  }
}
const hash = (value: string) => createHash("sha256").update(value).digest("base64url");
export class GarminOAuth {
  private disconnecting = new Set<string>();
  private generations = new Map<string, number>();
  private pending = new Map<string, { user: string; verifier: string; expires: number; generation: number }>();
  constructor(private config: { clientId: string; clientSecret: string; redirectUri: string }, private store: LinkStore,
    private request: typeof fetch = fetch, private now = Date.now,
    private emit: (result: Result) => void = result => console.info(JSON.stringify({ event: "garmin_link_result", schema_version: 1, result }))) {}
  start(user: string) {
    if (this.disconnecting.has(user)) throw new OAuthFailure("provider_failed");
    for (const [state, value] of this.pending) if (value.expires <= this.now() || value.user === user) this.pending.delete(state);
    if (this.pending.size >= 100) throw new OAuthFailure("provider_failed");
    const generation = (this.generations.get(user) ?? 0) + 1; this.generations.set(user, generation);
    const state = randomBytes(32).toString("base64url"), verifier = randomBytes(48).toString("base64url");
    this.pending.set(hash(state), { user, verifier, expires: this.now() + 600_000, generation });
    const url = new URL("https://connect.garmin.com/oauth2Confirm");
    url.search = new URLSearchParams({ response_type: "code", client_id: this.config.clientId, redirect_uri: this.config.redirectUri,
      state, code_challenge: hash(verifier), code_challenge_method: "S256" }).toString();
    this.emit("started"); return { authorizationUrl: url.toString(), expiresIn: 600 };
  }
  async callback(query: URLSearchParams): Promise<Result> {
    const states = query.getAll("state"), state = states.length === 1 ? states[0]! : "";
    const pending = state.length <= 128 ? this.pending.get(hash(state)) : undefined;
    if (state) this.pending.delete(hash(state)); // Consume before any asynchronous provider I/O, including denial.
    if (!pending || pending.expires <= this.now()) return this.result("invalid_state");
    if (query.has("error")) return this.result("denied");
    const codes = query.getAll("code"), code = codes.length === 1 ? codes[0]! : "";
    if (!code || code.length > 4096) return this.result("invalid_callback");
    try {
      const basic = Buffer.from(`${this.config.clientId}:${this.config.clientSecret}`).toString("base64");
      const raw = await this.json("https://diauth.garmin.com/di-oauth2-service/oauth/token", { method: "POST",
        headers: { Authorization: `Basic ${basic}`, "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ grant_type: "authorization_code", code, code_verifier: pending.verifier, redirect_uri: this.config.redirectUri }) });
      const token = tokenSchema.parse(raw);
      const headers = { Authorization: `Bearer ${token.access_token}` };
      const identity = z.object({ userId: z.string().min(1).max(256) }).parse(await this.json("https://apis.garmin.com/partner-gateway/rest/user/id", { headers }));
      const permissions = z.object({ permissions: permissionSchema }).parse(await this.json("https://apis.garmin.com/partner-gateway/rest/user/permissions", { headers })).permissions;
      if (this.generations.get(pending.user) !== pending.generation) return this.result("invalid_state");
      this.store.put(pending.user, { providerUserId: identity.userId, accessToken: token.access_token, refreshToken: token.refresh_token,
        expiresAt: this.now() + token.expires_in * 1000, permissions });
      return this.result("connected");
    } catch (error) {
      const result = error instanceof OAuthFailure ? error.result : "provider_failed";
      console.warn("[garmin] OAuth callback failed", { operation: "link", category: result });
      return this.result(result);
    }
  }
  status(user: string) {
    const link = this.store.get(user);
    const allowed = new Set(["ACTIVITY_EXPORT", "WORKOUT_IMPORT", "COURSE_IMPORT"]);
    return link ? { connected: true, tokenExpired: link.expiresAt <= this.now(), permissions: link.permissions.filter(p => allowed.has(p)) } : { connected: false };
  }
  async disconnect(user: string) {
    if (this.disconnecting.has(user)) throw new OAuthFailure("provider_failed");
    this.disconnecting.add(user);
    try {
      this.generations.set(user, (this.generations.get(user) ?? 0) + 1);
      for (const [state, value] of this.pending) if (value.user === user) this.pending.delete(state);
      const link = this.store.get(user);
      if (link) {
        // Retain credentials on failure so the user can retry Garmin's required revocation.
        await this.json("https://apis.garmin.com/partner-gateway/rest/user/registration", { method: "DELETE", headers: { Authorization: `Bearer ${link.accessToken}` } }, true);
        this.store.remove(user);
      }
      return this.result("disconnected");
    } finally { this.disconnecting.delete(user); }
  }
  private result(result: Result) { this.emit(result); return result; }
  private async json(url: string, init: RequestInit, empty = false): Promise<unknown> {
    const response = await this.request(url, { ...init, redirect: "error", signal: AbortSignal.timeout(15_000) });
    if (!response.ok) { console.warn("[garmin] provider request failed", { operation: init.method ?? "GET", status: response.status }); throw new OAuthFailure("provider_failed"); }
    return empty ? null : response.json();
  }
}

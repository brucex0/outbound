import { GARMIN_IOS_CAPABILITY, isGarminCanaryOwner } from "./rollout.js";
import { createCipheriv, createDecipheriv, createHmac, createHash, randomBytes, randomUUID } from "node:crypto";
import { z } from "zod";
import type { PrismaClient } from "@prisma/client";
import { lockPlanningUser } from "../planning/persistence.js";
import type { Link } from "./oauth.js";

export const GARMIN_REDIRECT = "https://run.plainstride.com/v1/integrations/garmin/oauth/callback";
const root = "https://apis.garmin.com/partner-gateway/rest/user/";
const tokenEndpoint = "https://diauth.garmin.com/di-oauth2-service/oauth/token";
const tokenSchema = z.object({ access_token: z.string().min(1).max(16384), refresh_token: z.string().min(1).max(16384),
  token_type: z.string().refine(v => v.toLowerCase() === "bearer"), expires_in: z.number().int().positive() });
export type GarminConfig = { clientId: string; clientSecret: string; key: Buffer; importEnabled: boolean; linkEnabled?: boolean; canaryUserIds?: string[]; productionCanaryImportEnabled?: boolean; productionCanaryDetailsEnabled?: boolean; generalDetailsEnabled?: boolean };
export function garminConfig(): GarminConfig | null {
  const linkEnabled = process.env.GARMIN_LINK_ENABLED === "true";
  const { GARMIN_CLIENT_ID: clientId, GARMIN_CLIENT_SECRET: clientSecret, GARMIN_STORAGE_KEY: encoded } = process.env;
  const key = Buffer.from(encoded ?? "", "base64");
  if (!clientId && !clientSecret && !encoded && !linkEnabled) return null;
  if (!clientId || !clientSecret || key.length !== 32) throw new Error("garmin_configuration_invalid");
  const productionCanaryImportEnabled = process.env.GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED === "true";
  const rawAllowlist = process.env.GARMIN_CANARY_USER_IDS;
  const canaryUserIds = rawAllowlist?.split(",").map(v => v.trim()).filter(Boolean);
  // A production canary is an explicit owner-only exception, never an assertion
  // that the general downstream AI/privacy audit has been completed.
  if (productionCanaryImportEnabled && (!rawAllowlist || !/^[A-Za-z0-9_-]{1,128}$/.test(rawAllowlist) || canaryUserIds?.length !== 1)) {
    throw new Error("garmin_canary_configuration_invalid");
  }
  // Import cannot be enabled until trusted ingress and all downstream AI data
  // boundaries have been verified. A link flag alone must never imply sync.
  const generalImportEnabled = process.env.GARMIN_ACTIVITY_IMPORT_ENABLED === "true"
    && process.env.GARMIN_AI_BOUNDARY_VERIFIED === "true"
    && (process.env.GARMIN_INGRESS_SECRET?.length ?? 0) >= 32;
  return { generalDetailsEnabled: !productionCanaryImportEnabled && generalImportEnabled && process.env.GARMIN_ACTIVITY_DETAILS_ENABLED === "true", clientId, clientSecret, key, linkEnabled, canaryUserIds, productionCanaryImportEnabled,
    productionCanaryDetailsEnabled: productionCanaryImportEnabled && process.env.GARMIN_PRODUCTION_CANARY_DETAILS_ENABLED === "true", importEnabled: generalImportEnabled || (productionCanaryImportEnabled && (process.env.GARMIN_INGRESS_SECRET?.length ?? 0) >= 32) };
}
export function garminUserAllowed(config: GarminConfig, userId: string): boolean {
  if (config.productionCanaryImportEnabled) return isGarminCanaryOwner(config.productionCanaryImportEnabled, config.canaryUserIds, userId);
  return !config.canaryUserIds?.length || config.canaryUserIds.includes(userId);
}
export class GarminCipher {
  constructor(private key: Buffer) { if (key.length !== 32) throw new Error("garmin_invalid_key"); }
  hash(value: string) { return createHmac("sha256", this.key).update(value).digest("hex"); }
  seal(value: unknown, purpose: string) {
    const iv = randomBytes(12), cipher = createCipheriv("aes-256-gcm", this.key, iv);
    cipher.setAAD(Buffer.from(purpose));
    const body = Buffer.concat([cipher.update(JSON.stringify(value)), cipher.final()]);
    return Buffer.concat([iv, cipher.getAuthTag(), body]).toString("base64");
  }
  open<T>(value: string, purpose: string): T {
    const bytes = Buffer.from(value, "base64"), cipher = createDecipheriv("aes-256-gcm", this.key, bytes.subarray(0, 12));
    cipher.setAAD(Buffer.from(purpose)); cipher.setAuthTag(bytes.subarray(12, 28));
    return JSON.parse(Buffer.concat([cipher.update(bytes.subarray(28)), cipher.final()]).toString());
  }
}
export class GarminExportGuardFailure extends Error {}
export class GarminProviderFailure extends Error {
  constructor(readonly status: number) { super("garmin_provider_failed"); }
  get definitelyRejected() { return [400, 401, 403, 404, 410, 412, 422, 429].includes(this.status); }
}
export class GarminProduction {
  private cipher: GarminCipher;
  constructor(private db: PrismaClient, private config: GarminConfig, private request: typeof fetch = fetch, private now = Date.now) {
    this.cipher = new GarminCipher(config.key);
  }
  allowed(userId: string) { return garminUserAllowed(this.config, userId); }
  clientCanLink(userId: string, capability: string | undefined) {
    // Preserve the explicitly authorized singleton owner test on existing builds.
    return isGarminCanaryOwner(this.config.productionCanaryImportEnabled, this.config.canaryUserIds, userId)
      || capability === GARMIN_IOS_CAPABILITY;
  }
  async status(userId: string) {
    const row = await this.db.garminConnection.findUnique({ where: { userId } });
    const disconnectPending = Boolean(row && !row.active && row.encryptedLink);
    // Rollout eligibility never hides an authenticated user's pending cleanup.
    if (!this.allowed(userId)) return { available: false, connected: false, disconnectPending, activityImportEnabled: false, lastImportedAt: null };
    const permitted = row?.encryptedLink ? this.cipher.open<Link>(row.encryptedLink, `connection:${userId}`).permissions.includes("ACTIVITY_EXPORT") : false;
    return { exportEnabled: process.env.GARMIN_EXPORT_ENABLED === "true", available: this.config.linkEnabled !== false, connected: row?.active ?? false, disconnectPending, activityImportEnabled: Boolean(row?.active && permitted && this.config.importEnabled), lastImportedAt: row?.lastImportedAt?.toISOString() ?? null };
  }
  async start(userId: string) {
    if (this.config.linkEnabled === false || !this.allowed(userId)) throw new Error("garmin_unavailable");
    const state = randomBytes(32).toString("base64url"), verifier = randomBytes(48).toString("base64url"), generation = randomUUID();
    await this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      // Do not overwrite credentials awaiting remote revocation.
      const current = await tx.garminConnection.findUnique({ where: { userId } });
      if (current?.encryptedLink && !current.active) throw new Error("garmin_disconnect_pending");
      await tx.garminConnection.upsert({ where: { userId }, create: { userId, generation }, update: { generation } });
      await tx.garminOAuthState.deleteMany({ where: this.config.productionCanaryImportEnabled ? { userId } : { OR: [{ userId }, { expiresAt: { lte: new Date(this.now()) } }] } });
      await tx.garminOAuthState.create({ data: { stateHash: this.cipher.hash(state), userId, generation,
        encryptedVerifier: this.cipher.seal(verifier, `oauth:${userId}:${generation}`), expiresAt: new Date(this.now() + 600_000) } });
    });
    const url = new URL("https://connect.garmin.com/oauth2Confirm");
    url.search = new URLSearchParams({ response_type: "code", client_id: this.config.clientId, redirect_uri: GARMIN_REDIRECT,
      state, code_challenge: createHash("sha256").update(verifier).digest("base64url"), code_challenge_method: "S256" }).toString();
    this.emit("started"); return { authorizationUrl: url.toString() };
  }
  async callback(query: URLSearchParams): Promise<boolean> {
    const states = query.getAll("state"), state = states.length === 1 ? states[0]! : "";
    if (!state || state.length > 128) { this.emit("invalid_state"); return false; }
    // deleteMany is a compare-and-consume across instances. Reads alone do not
    // establish ownership: only the one transaction that deletes may exchange.
    const pending = await this.db.$transaction(async tx => {
      const row = await tx.garminOAuthState.findUnique({ where: { stateHash: this.cipher.hash(state) } });
      if (!row) return null;
      const consumed = await tx.garminOAuthState.deleteMany({ where: { stateHash: row.stateHash } });
      return consumed.count === 1 && row.expiresAt.getTime() > this.now() ? row : null;
    });
    if (!pending || this.config.linkEnabled === false || !this.allowed(pending.userId)) { this.emit("invalid_state"); return false; }
    if (query.has("error")) { this.emit("denied"); return false; }
    const codes = query.getAll("code"), code = codes.length === 1 ? codes[0]! : "";
    if (!code || code.length > 4096) { this.emit("invalid_callback"); return false; }
    try {
      const verifier = this.cipher.open<string>(pending.encryptedVerifier, `oauth:${pending.userId}:${pending.generation}`);
      const tokens = tokenSchema.parse(await this.json(tokenEndpoint, { method: "POST", headers: this.basic(), body: new URLSearchParams({
        grant_type: "authorization_code", code, code_verifier: verifier, redirect_uri: GARMIN_REDIRECT }) }));
      const headers = { Authorization: `Bearer ${tokens.access_token}` };
      const identity = z.object({ userId: z.string().min(1).max(256) }).parse(await this.json(root + "id", { headers }));
      const permissions = z.object({ permissions: z.array(z.string().max(100)).max(32) }).parse(await this.json(root + "permissions", { headers })).permissions;
      if (!permissions.includes("ACTIVITY_EXPORT")) throw new Error("garmin_activity_permission_missing");
      const link: Link = { providerUserId: identity.userId, accessToken: tokens.access_token, refreshToken: tokens.refresh_token,
        expiresAt: this.now() + tokens.expires_in * 1000, permissions };
      const saved = await this.db.$transaction(async tx => {
        await lockPlanningUser(tx, pending.userId);
        const row = await tx.garminConnection.findUnique({ where: { userId: pending.userId } });
        if (!row || row.generation !== pending.generation) return false;
        await tx.garminConnection.update({ where: { userId: pending.userId }, data: { active: true,
          providerHash: this.cipher.hash(`provider:${identity.userId}`), encryptedLink: this.cipher.seal(link, `connection:${pending.userId}`) } });
        return true;
      });
      this.emit(saved ? "connected" : "invalid_state"); return saved;
    } catch { console.warn("[garmin] operation failed", { operation: "oauth_callback", category: "provider_or_persistence" }); this.emit("provider_failed"); return false; }
  }
  async disconnect(userId: string) {
    // Disable locally first so imported deliveries cannot race remote revocation.
    // Retain encrypted credentials on remote failure, allowing a later retry.
    await this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      await tx.garminOAuthState.deleteMany({ where: { userId } });
      await tx.garminConnection.updateMany({ where: { userId }, data: { active: false, generation: randomUUID() } });
    });
    await this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      const row = await tx.garminConnection.findUnique({ where: { userId } });
      if (!row?.encryptedLink) return;
      let link = this.cipher.open<Link>(row.encryptedLink, `connection:${userId}`);
      if (link.expiresAt <= this.now() + 30_000) {
        const tokens = tokenSchema.parse(await this.json(tokenEndpoint, { method: "POST", headers: this.basic(), body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: link.refreshToken }) }));
        link = { ...link, accessToken: tokens.access_token, refreshToken: tokens.refresh_token, expiresAt: this.now() + tokens.expires_in * 1000 };
        // Commit rotated credentials before revocation, even if it fails.
        await tx.garminConnection.update({ where: { userId }, data: { encryptedLink: this.cipher.seal(link, `connection:${userId}`) } });
      }
    }, { timeout: 25_000 });
    await this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      const row = await tx.garminConnection.findUnique({ where: { userId } });
      if (!row?.encryptedLink) return;
      const link = this.cipher.open<Link>(row.encryptedLink, `connection:${userId}`);
      await this.json(root + "registration", { method: "DELETE", headers: { Authorization: `Bearer ${link.accessToken}` } }, true);
      await tx.garminConnection.update({ where: { userId }, data: { encryptedLink: null, providerHash: null } });
    }, { timeout: 25_000 });
    this.emit("disconnected"); return this.status(userId);
  }
  // Every export operation shares the account lock with disconnect and token rotation.
  // Commit refreshed credentials before executing any provider write.
  async exportAccess(userId: string, permission: string) {
    if (process.env.GARMIN_EXPORT_ENABLED !== "true" || !this.allowed(userId)) throw new Error("garmin_export_unavailable");
    const scope = await this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      const row = await tx.garminConnection.findUnique({ where: { userId } });
      if (!row?.active || !row.encryptedLink || !row.providerHash) throw new Error("garmin_export_connection_required");
      let link = this.cipher.open<Link>(row.encryptedLink, `connection:${userId}`);
      if (link.expiresAt <= this.now() + 60_000) {
        const tokens = tokenSchema.parse(await this.json(tokenEndpoint, { method: "POST", headers: this.basic(), body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: link.refreshToken }) }));
        link = { ...link, accessToken: tokens.access_token, refreshToken: tokens.refresh_token, expiresAt: this.now() + tokens.expires_in * 1000 };
        await tx.garminConnection.update({ where: { userId }, data: { encryptedLink: this.cipher.seal(link, `connection:${userId}`) } });
      }
      return { providerHash: row.providerHash, generation: row.generation };
    }, { timeout: 25_000 });
    // A failed permission lookup must not roll back a rotated refresh token.
    const response = await this.exportRequest(userId, scope, "/partner-gateway/rest/user/permissions", { method: "GET" });
    const permissions = z.object({ permissions: z.array(z.string()) }).parse(response).permissions;
    if (!permissions.includes(permission)) throw new Error("garmin_export_permission_required");
    return scope;
  }
  async exportRequest(userId: string, scope: { providerHash: string; generation: string }, path: string, init: RequestInit) {
    return this.db.$transaction(async tx => {
      await lockPlanningUser(tx, userId);
      const row = await tx.garminConnection.findUnique({ where: { userId } });
      if (!row?.active || !row.encryptedLink || row.providerHash !== scope.providerHash || row.generation !== scope.generation) throw new GarminExportGuardFailure("garmin_export_connection_changed");
      const link = this.cipher.open<Link>(row.encryptedLink, `connection:${userId}`);
      return this.json(`https://apis.garmin.com${path}`, { ...init, headers: { Authorization: `Bearer ${link.accessToken}`, "Content-Type": "application/json" } });
    }, { timeout: 25_000 });
  }
  private basic() { return { Authorization: `Basic ${Buffer.from(`${this.config.clientId}:${this.config.clientSecret}`).toString("base64")}`, "Content-Type": "application/x-www-form-urlencoded" }; }
  private async json(url: string, init: RequestInit, empty = false): Promise<unknown> {
    const response = await this.request(url, { ...init, redirect: "error", signal: AbortSignal.timeout(15_000) });
    if (!response.ok && !(empty && [404, 410].includes(response.status))) {
      console.warn("[garmin] provider failed", { operation: init.method ?? "GET", status: response.status }); throw new GarminProviderFailure(response.status);
    }
    return empty ? null : response.json();
  }
  private emit(result: string) { console.info(JSON.stringify({ event: "garmin_link_result", schema_version: 1, result })); }
}

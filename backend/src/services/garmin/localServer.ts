// Explicit local entry point only. Not imported by the production application.
import { serve } from "@hono/node-server";
import { Hono } from "hono";
import { generateKeyPairSync, randomBytes } from "node:crypto";
import { chmodSync, existsSync, lstatSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { authMiddleware } from "../../middleware/auth.js";
import { issueAccessToken } from "../accessTokens.js";
import type { AppEnv } from "../../types/hono.js";
import { EncryptedLocalLinkStore, GarminOAuth } from "./oauth.js";

if (process.env.NODE_ENV === "production" || process.env.K_SERVICE) throw new Error("Garmin local server cannot run in production");
const configDir = join(homedir(), ".config/plainstride");
process.loadEnvFile(join(configDir, "garmin.env"));
const localDir = join(configDir, "garmin-local");
mkdirSync(localDir, { recursive: true, mode: 0o700 });
if (!lstatSync(localDir).isDirectory() || lstatSync(localDir).isSymbolicLink()) throw new Error("Unsafe local directory");
chmodSync(localDir, 0o700);
const keyPath = join(localDir, "storage.key");
if (!existsSync(keyPath)) writeFileSync(keyPath, randomBytes(32), { mode: 0o600, flag: "wx" });
if (!lstatSync(keyPath).isFile() || lstatSync(keyPath).isSymbolicLink() || (lstatSync(keyPath).mode & 0o077)) throw new Error("Unsafe local key");
const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
process.env.AUTH_ACCESS_KEY_ID = "garmin-local";
process.env.AUTH_ACCESS_PRIVATE_KEY = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
process.env.AUTH_ACCESS_PUBLIC_KEYS = JSON.stringify({ "garmin-local": publicKey.export({ type: "spki", format: "pem" }).toString() });
process.env.AUTH_ACCEPT_LEGACY_FIREBASE = "false";
const tokenPath = join(localDir, "session.token");
if (existsSync(tokenPath) && lstatSync(tokenPath).isSymbolicLink()) throw new Error("Unsafe token file");
writeFileSync(tokenPath, issueAccessToken("garmin-local-fixture", randomBytes(24).toString("hex")).token, { mode: 0o600 });
chmodSync(tokenPath, 0o600);
const callbackPath = "/v1/integrations/garmin/oauth/callback";
const redirectUri = process.env.GARMIN_LOCAL_REDIRECT_URI ?? `http://127.0.0.1:8787${callbackPath}`;
const redirect = new URL(redirectUri);
if (!["127.0.0.1", "localhost"].includes(redirect.hostname) || redirect.port !== "8787" || redirect.pathname !== callbackPath || redirect.search || redirect.hash || redirect.username || redirect.password || redirect.protocol !== "http:") throw new Error("Local redirect must point to the loopback callback on port 8787");
const clientId = process.env.GARMIN_CLIENT_ID, clientSecret = process.env.GARMIN_CLIENT_SECRET;
if (!clientId || !clientSecret) throw new Error("Garmin credentials are missing");
const oauth = new GarminOAuth({ clientId, clientSecret, redirectUri }, new EncryptedLocalLinkStore(join(localDir, "connections.enc"), readFileSync(keyPath)));
const app = new Hono<AppEnv>();
app.use("*", async (c, next) => {
  c.header("Cache-Control", "no-store"); c.header("Referrer-Policy", "no-referrer");
  c.header("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'; base-uri 'none'");
  c.header("X-Content-Type-Options", "nosniff");
  // No CORS, query logging, public bind, or caller-selected forwarding address.
  if (c.req.header("Origin")) return c.json({ error: "Browser cross-origin requests are not supported." }, 403);
  await next();
});
app.get(callbackPath, async c => {
  const result = await oauth.callback(new URL(c.req.url).searchParams);
  return c.redirect(result === "connected" ? "/garmin-local/connected" : "/garmin-local/failed", 303);
});
app.get("/garmin-local/connected", c => c.text("Garmin connected to the local Plainstride test account. You can close this tab."));
app.get("/garmin-local/failed", c => c.text("Garmin was not connected. Return to the local test and start again.", 400));
app.use("*", authMiddleware);
app.use("*", async (c, next) => {
  if (c.get("auth")?.internalUserId !== "garmin-local-fixture") return c.json({ error: "Local test authentication required." }, 401);
  await next();
});
app.post("/v1/integrations/garmin/oauth/start", c => c.json(oauth.start(c.get("auth")!.internalUserId!)));
app.get("/v1/integrations/garmin/status", c => c.json(oauth.status(c.get("auth")!.internalUserId!)));
app.delete("/v1/integrations/garmin", async c => {
  try { await oauth.disconnect(c.get("auth")!.internalUserId!); return c.json({ connected: false }); }
  catch { console.warn("[garmin] disconnect failed", { operation: "disconnect", category: "provider_failed" }); return c.json({ error: "Garmin disconnect failed; retry required." }, 502); }
});
serve({ fetch: app.fetch, port: 8787, hostname: "127.0.0.1" });
console.info("Garmin local test listening on loopback port 8787; authenticated session saved privately. No production account is linked.");

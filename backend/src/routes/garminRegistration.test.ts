import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { Hono } from "hono";
import type { AppEnv } from "../types/hono.js";
import { rateLimit } from "../middleware/rateLimit.js";
import garminRegistration from "./garminRegistration.js";

// No OAuth parser exists yet: opaque query values must not affect the response.
test("registration callback is inert, private and public before account auth", async () => {
  const app = new Hono<AppEnv>();
  app.use("/v1/*", rateLimit({ name: "garmin-registration-test", limit: 2, windowMs: 60_000, key: "ip" }));
  app.route("/v1/integrations/garmin", garminRegistration);
  app.use("/v1/*", async c => c.json({ error: "unauthorized" }, 401));
  const path = "/v1/integrations/garmin/oauth/callback";
  const baseline = await app.request(path);
  const response = await app.request(`${path}?code=secret-fixture&state=%3Cscript%3E&error=denied&redirect_uri=https://example.invalid`);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("Cache-Control"), "no-store");
  assert.equal(response.headers.get("Referrer-Policy"), "no-referrer");
  assert.equal(response.headers.get("Location"), null);
  assert.match(response.headers.get("Content-Security-Policy") ?? "", /default-src 'none'/);
  const body = await response.text();
  assert.equal(body, await baseline.text());
  assert.doesNotMatch(body, /secret-fixture|<script>|denied|example\.invalid/);
  assert.equal((await app.request(path)).status, 429);
  assert.equal((await app.request("/v1/integrations/garmin/unregistered", { headers: { "X-Forwarded-For": "192.0.2.1" } })).status, 401);

  // Verify production registration order, without starting the production server.
  const source = readFileSync(new URL("../../src/index.ts", import.meta.url), "utf8");
  assert.ok(source.indexOf('rateLimit({ name: "api"') < source.indexOf('app.route("/v1/integrations/garmin", garminRegistration)'));
  assert.ok(source.indexOf('app.route("/v1/integrations/garmin", garminRegistration)') < source.indexOf('app.use("/v1/*", authMiddleware)'));
});

import test from "node:test";
import assert from "node:assert/strict";
import { isGarminImportClient } from "../services/garmin/rollout.js";
import { createGarminRouter } from "./garmin.js";

test("unsupported clients cannot offer or start linking but retain connected cleanup", async () => {
  let starts = 0, disconnects = 0;
  const status = { available: true, connected: true, disconnectPending: true, activityImportEnabled: true, lastImportedAt: null };
  const router = createGarminRouter(() => ({
    status: async () => status,
    clientCanLink: (_user, capability) => isGarminImportClient(capability),
    start: async () => { starts++; return { authorizationUrl: "https://connect.garmin.com/oauth2Confirm" }; },
    disconnect: async () => { disconnects++; return status; },
  }), async () => ({ id: "fixture" }));
  for (const capability of [undefined, "android-summary-import-v0", "ios-summary-import-v0"]) {
    const headers = capability ? { "X-Plainstride-Garmin-Capability": capability } : undefined;
    const response = await router.request("/status", { headers });
    assert.deepEqual(await response.json(), { ...status, clientImportReady: false });
    status.connected = false;
    assert.deepEqual(await (await router.request("/status", { headers })).json(), { ...status, available: false, clientImportReady: false });
    status.connected = true;
    assert.equal((await router.request("/oauth/start", { method: "POST", headers })).status, 503);
  }
  assert.equal(starts, 0);
  const headers = { "X-Plainstride-Garmin-Capability": "ios-summary-import-v1" };
  assert.equal((await (await router.request("/status", { headers })).json()).available, true);
  assert.equal((await router.request("/oauth/start", { method: "POST", headers })).status, 200);
  assert.equal(starts, 1);
  const android = { "X-Plainstride-Garmin-Capability": "android-summary-import-v1" };
  assert.equal((await (await router.request("/status", { headers: android })).json()).clientImportReady, true);
  assert.equal((await router.request("/oauth/start", { method: "POST", headers: android })).status, 200);
  assert.equal((await router.request("/", { method: "DELETE" })).status, 200);
  assert.equal(disconnects, 1);
});

test("exports authenticate first and remain default-off without reading provider credentials", async () => {
  const previous = process.env.GARMIN_EXPORT_ENABLED;
  delete process.env.GARMIN_EXPORT_ENABLED;
  try {
    const request = { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ kind: "course", sourceId: "fixture" }) };
    const anonymous = createGarminRouter(() => null, async () => null);
    assert.equal((await anonymous.request("/export", request)).status, 401);
    const authenticated = createGarminRouter(() => null, async () => ({ id: "fixture" }));
    assert.equal((await authenticated.request("/export", request)).status, 503);
  } finally {
    if (previous !== undefined) process.env.GARMIN_EXPORT_ENABLED = previous;
  }
});

import test from "node:test";
import assert from "node:assert/strict";
import { createGarminRouter } from "./garmin.js";

test("unsupported clients cannot offer or start linking but retain connected cleanup", async () => {
  let starts = 0, disconnects = 0;
  const status = { available: true, connected: true, disconnectPending: true, activityImportEnabled: true, lastImportedAt: null };
  const router = createGarminRouter(() => ({
    status: async () => status,
    clientCanLink: (_user, capability) => capability === "ios-summary-import-v1",
    start: async () => { starts++; return { authorizationUrl: "https://connect.garmin.com/oauth2Confirm" }; },
    disconnect: async () => { disconnects++; return status; },
  }), async () => ({ id: "fixture" }));
  for (const capability of [undefined, "android-summary-import-v1", "ios-summary-import-v0"]) {
    const headers = capability ? { "X-Plainstride-Garmin-Capability": capability } : undefined;
    const response = await router.request("/status", { headers });
    assert.deepEqual(await response.json(), status);
    status.connected = false;
    assert.deepEqual(await (await router.request("/status", { headers })).json(), { ...status, available: false });
    status.connected = true;
    assert.equal((await router.request("/oauth/start", { method: "POST", headers })).status, 503);
  }
  assert.equal(starts, 0);
  const headers = { "X-Plainstride-Garmin-Capability": "ios-summary-import-v1" };
  assert.equal((await (await router.request("/status", { headers })).json()).available, true);
  assert.equal((await router.request("/oauth/start", { method: "POST", headers })).status, 200);
  assert.equal(starts, 1);
  assert.equal((await router.request("/", { method: "DELETE" })).status, 200);
  assert.equal(disconnects, 1);
});

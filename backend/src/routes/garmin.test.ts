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

test("exports reject malformed and oversized actual streamed bytes before provider configuration", async () => {
  const previous = process.env.GARMIN_EXPORT_ENABLED;
  process.env.GARMIN_EXPORT_ENABLED = "true";
  const router = createGarminRouter(() => null, async () => ({ id: "fixture" }));
  try {
    for (const body of ["{", JSON.stringify({ kind: "course", course: { name: "Fixture", activityType: "running", coordinates: [[0, 0]] } })]) {
      assert.equal((await router.request("/export", { method: "POST", body })).status, 400);
    }
    for (const headers of [{}, { "Content-Length": "1" }, { "Transfer-Encoding": "chunked" }] as Record<string, string>[]) {
      let chunks = 0;
      const body = new ReadableStream<Uint8Array>({ pull(controller) {
        if (chunks++ < 5) controller.enqueue(new Uint8Array(256 * 1024).fill(32)); else controller.close();
      } });
      const request = new Request("http://localhost/export", { method: "POST", headers, body, duplex: "half" } as RequestInit & { duplex: string });
      assert.equal((await router.request(request)).status, 413);
    }
  } finally {
    if (previous === undefined) delete process.env.GARMIN_EXPORT_ENABLED; else process.env.GARMIN_EXPORT_ENABLED = previous;
  }
});

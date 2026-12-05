import test from "node:test";
import assert from "node:assert/strict";
import { GarminCipher, garminUserAllowed, garminConfig } from "./production.js";
import { trustedGarminIngress, normalizeGarminDeliveryEnvelope, GarminDeliveryService } from "./delivery.js";
import webhooks from "../../routes/garminWebhooks.js";

test("encrypted credentials are randomized, purpose-bound, tamper-evident and keyed", () => {
  const cipher = new GarminCipher(Buffer.alloc(32, 9));
  const token = { accessToken: "fixture-only", providerUserId: "fixture-user" };
  const sealed = cipher.seal(token, "connection:user-one");
  assert.deepEqual(cipher.open(sealed, "connection:user-one"), token);
  assert.notEqual(sealed, cipher.seal(token, "connection:user-one"));
  assert.throws(() => cipher.open(sealed, "connection:user-two"));
  assert.throws(() => new GarminCipher(Buffer.alloc(32, 8)).open(sealed, "connection:user-one"));
  assert.notEqual(cipher.hash("state"), new GarminCipher(Buffer.alloc(32, 8)).hash("state"));
  const bytes = Buffer.from(sealed, "base64"); bytes[bytes.length - 1] = bytes[bytes.length - 1]! ^ 1;
  assert.throws(() => cipher.open(bytes.toString("base64"), "connection:user-one"));
  assert.ok(!sealed.includes("fixture-only"));
});
test("trusted ingress requires a configured strong secret; forwarded addresses confer no trust", async () => {
  const secret = "a".repeat(48);
  assert.equal(trustedGarminIngress(undefined, secret), false);
  assert.equal(trustedGarminIngress(secret, "short"), false);
  assert.equal(trustedGarminIngress("b".repeat(48), secret), false);
  assert.equal(trustedGarminIngress(secret, secret), true);
  const response = await webhooks.request("/activities", { method: "POST", headers: { "X-Forwarded-For": "204.77.162.1", "Content-Type": "application/json" }, body: "{}" });
  assert.equal(response.status, 401);
});
test("production flags default off without reading any local credential file", () => {
  const previous = process.env.GARMIN_LINK_ENABLED;
  delete process.env.GARMIN_LINK_ENABLED;
  assert.equal(garminConfig(), null);
  if (previous !== undefined) process.env.GARMIN_LINK_ENABLED = previous;
});

test("singleton production canary is explicit, fail-closed and independent of global audit assertion", () => {
  const names = ["GARMIN_LINK_ENABLED", "GARMIN_CLIENT_ID", "GARMIN_CLIENT_SECRET", "GARMIN_STORAGE_KEY", "GARMIN_INGRESS_SECRET", "GARMIN_CANARY_USER_IDS", "GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED", "GARMIN_PRODUCTION_CANARY_DETAILS_ENABLED", "GARMIN_ACTIVITY_IMPORT_ENABLED", "GARMIN_AI_BOUNDARY_VERIFIED"];
  const saved = Object.fromEntries(names.map(name => [name, process.env[name]]));
  try {
    Object.assign(process.env, { GARMIN_CLIENT_ID: "fixture", GARMIN_CLIENT_SECRET: "fixture", GARMIN_STORAGE_KEY: Buffer.alloc(32, 4).toString("base64"), GARMIN_INGRESS_SECRET: "a".repeat(43), GARMIN_LINK_ENABLED: "true", GARMIN_AI_BOUNDARY_VERIFIED: "false", GARMIN_ACTIVITY_IMPORT_ENABLED: "false", GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED: "true", GARMIN_CANARY_USER_IDS: "owner" });
    delete process.env.GARMIN_PRODUCTION_CANARY_DETAILS_ENABLED;
    assert.equal(garminConfig()!.productionCanaryDetailsEnabled, false);
    process.env.GARMIN_PRODUCTION_CANARY_DETAILS_ENABLED = "true";
    const config = garminConfig()!;
    assert.equal(config.productionCanaryDetailsEnabled, true);
    assert.equal(config.importEnabled, true);
    assert.equal(garminUserAllowed(config, "owner"), true);
    assert.equal(garminUserAllowed(config, "other"), false);
    assert.equal(garminUserAllowed({ ...config, canaryUserIds: [] }, "other"), false);
    for (const value of ["", "owner,other", "owner,", " owner", "owner,owner", "a b"]) {
      process.env.GARMIN_CANARY_USER_IDS = value;
      assert.throws(garminConfig, /canary_configuration_invalid/);
    }
    delete process.env.GARMIN_CANARY_USER_IDS;
    assert.throws(garminConfig, /canary_configuration_invalid/);
    process.env.GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED = "false";
    process.env.GARMIN_ACTIVITY_IMPORT_ENABLED = "true";
    assert.equal(garminConfig()!.importEnabled, false, "general import still needs audited boundary");
    process.env.GARMIN_AI_BOUNDARY_VERIFIED = "true";
    assert.equal(garminConfig()!.importEnabled, true);
    assert.equal(garminConfig()!.productionCanaryDetailsEnabled, false);
  } finally {
    for (const name of names) saved[name] === undefined ? delete process.env[name] : process.env[name] = saved[name];
  }
});
test("canary manual feed shares canonical envelope and rejects mixed/unapproved feeds", () => {
  const item = { userId: "fixture", summaryId: "fixture", activityType: "RUNNING", startTimeInSeconds: 1700000000, durationInSeconds: 600 };
  assert.deepEqual(normalizeGarminDeliveryEnvelope({ activities: [item] }, true), normalizeGarminDeliveryEnvelope({ manuallyUpdatedActivities: [item] }, true));
  assert.throws(() => normalizeGarminDeliveryEnvelope({ manuallyUpdatedActivities: [item] }));
  assert.throws(() => normalizeGarminDeliveryEnvelope({ manuallyUpdatedActivities: [item], activities: [item] }, true));
});
test("disabled import cannot bypass gates by calling delivery service directly", async () => {
  const service = new GarminDeliveryService({} as never, { clientId: "fixture", clientSecret: "fixture", key: Buffer.alloc(32), importEnabled: false });
  await assert.rejects(() => service.receive({}, "activities"), /import_disabled/);
  await assert.rejects(() => service.process(), /import_disabled/);
});

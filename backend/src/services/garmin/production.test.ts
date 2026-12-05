import test from "node:test";
import assert from "node:assert/strict";
import { GarminCipher, garminConfig } from "./production.js";
import { trustedGarminIngress } from "./delivery.js";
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

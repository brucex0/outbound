import test from "node:test";
import assert from "node:assert/strict";
import webhooks from "./garminWebhooks.js";
import { getPrismaClient } from "../services/prisma.js";

test("trusted webhook skips validated unsupported deliveries but rejects auth, malformed and persistence failures", async () => {
  const values = { GARMIN_CLIENT_ID: "fixture", GARMIN_CLIENT_SECRET: "fixture", GARMIN_STORAGE_KEY: Buffer.alloc(32, 4).toString("base64"),
    GARMIN_INGRESS_SECRET: "f".repeat(43), GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED: "false", GARMIN_ACTIVITY_IMPORT_ENABLED: "true", GARMIN_AI_BOUNDARY_VERIFIED: "true",
    GARMIN_ACTIVITY_DETAILS_ENABLED: "false", DATABASE_URL: "postgresql://fixture:fixture@127.0.0.1:1/fixture" };
  const saved = Object.fromEntries(Object.keys(values).map(key => [key, process.env[key]]));
  Object.assign(process.env, values);
  const db = getPrismaClient();
  const originalTransaction = db.$transaction;
  // No database can be reached; valid siblings must propagate failure as 503.
  db.$transaction = (async () => { throw new Error("fixture persistence unavailable"); }) as typeof db.$transaction;
  const item = { userId: "fixture", summaryId: "fixture", activityType: "RUNNING", startTimeInSeconds: 1700000000 };
  const send = (payload: unknown, ingress: string | undefined = values.GARMIN_INGRESS_SECRET) => webhooks.request("/activities", {
    method: "POST", headers: { "Content-Type": "application/json", ...(ingress ? { "X-Plainstride-Garmin-Ingress": ingress } : {}) }, body: JSON.stringify(payload),
  });
  try {
    assert.equal((await send({ activities: [item] }, "")).status, 401);
    assert.equal((await send({ manuallyUpdatedActivities: [item] }, "wrong")).status, 401);
    assert.equal((await send({ activities: [item] })).status, 200);
    assert.equal((await send({ manuallyUpdatedActivities: [{ ...item, durationInSeconds: 600 }] })).status, 200);
    assert.equal((await send({ activities: [item, { ...item, durationInSeconds: null }] })).status, 400);
    assert.equal((await send({ manuallyUpdatedActivities: [{ ...item, startTimeInSeconds: -1 }] })).status, 400);
    assert.equal((await send({ unrelatedFeed: [item] })).status, 400);
    assert.equal((await send({ activities: [item], manuallyUpdatedActivities: [item] })).status, 400);
    assert.equal((await send({ activities: [item, { ...item, durationInSeconds: 600 }] })).status, 503);
    process.env.GARMIN_ACTIVITY_IMPORT_ENABLED = "false";
    assert.equal((await send({ activities: [item] })).status, 503);
  } finally {
    db.$transaction = originalTransaction;
    for (const key of Object.keys(values)) saved[key] === undefined ? delete process.env[key] : process.env[key] = saved[key];
  }
});

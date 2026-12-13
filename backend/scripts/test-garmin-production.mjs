// Explicit bounded integration test; refuses existing/production databases.
import assert from "node:assert/strict";
import EmbeddedPostgres from "embedded-postgres";
import { mkdtempSync, rmSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
if (process.env.DATABASE_URL || process.env.NODE_ENV === "production" || process.env.K_SERVICE) throw new Error("Fixture requires isolated environment");
const fixture = process.argv[2] ? JSON.parse(readFileSync(process.argv[2], "utf8")) : null;
const providerId = fixture?.activities?.[0]?.userId ?? "provider";
const backendDir = resolve(fileURLToPath(new URL("..", import.meta.url)));
const dir = mkdtempSync(join(tmpdir(), "garmin-production-test-"));
const password = randomBytes(24).toString("hex");
const postgres = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "fixture", password, port: 54349, persistent: false, onLog: () => {}, onError: () => {} });
let db;
try {
  await postgres.initialise(); await postgres.start();
  process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:54349/postgres?schema=public`;
  const schema = spawnSync(join(backendDir, "node_modules/.bin/prisma"), ["db", "push", "--skip-generate"], { cwd: backendDir, env: process.env, encoding: "utf8" });
  assert.equal(schema.status, 0, "isolated schema setup");
  const migrationClient = postgres.getPgClient("postgres", "127.0.0.1");
  await migrationClient.connect();
  await migrationClient.query('DROP TABLE "GarminDelivery", "GarminOAuthState", "GarminConnection"');
  await migrationClient.query(readFileSync(join(backendDir, "prisma/garmin-production.sql"), "utf8"));
  await migrationClient.end();
  const { PrismaClient } = await import("@prisma/client");
  const { GarminProduction, GarminCipher } = await import("../dist/services/garmin/production.js");
  const { GarminDeliveryService } = await import("../dist/services/garmin/delivery.js");
  db = new PrismaClient();
  for (const id of ["one", "two"]) await db.user.create({ data: { id, username: id, displayName: "Fixture", calendarTimeZone: "UTC" } });
  let now = Date.now(), calls = 0, failRevocation = false;
  let release, wait;
  const request = async (url, init) => {
    calls++;
    if (wait) { const current = wait; wait = undefined; await current; }
    if (url.endsWith("/oauth/token")) return Response.json({ access_token: "fake-access", refresh_token: "fake-refresh", token_type: "Bearer", expires_in: 3600 });
    if (url.endsWith("/id")) return Response.json({ userId: providerId });
    if (url.endsWith("/permissions")) return Response.json({ permissions: ["ACTIVITY_EXPORT"] });
    if (url.endsWith("/registration")) return new Response(null, { status: failRevocation ? 500 : 204 });
    throw new Error("Unexpected provider URL");
  };
  const config = { clientId: "test", clientSecret: "fake", key: Buffer.alloc(32, 9), importEnabled: true, canaryUserIds: ["one", "two"] };
  let service = new GarminProduction(db, config, request, () => now);
  const query = async user => new URLSearchParams({ state: new URL((await service.start(user)).authorizationUrl).searchParams.get("state"), code: "fake-code" });
  let q = await query("one");
  // Recreating the service proves PKCE/state survive process restarts.
  service = new GarminProduction(db, config, request, () => now);
  const linked = await Promise.all([service.callback(q), service.callback(q)]);
  assert.deepEqual(linked.sort(), [false, true]);
  assert.equal((await service.status("one")).connected, true);
  assert.equal((await service.status("one")).disconnectPending, false);
  assert.equal((await service.status("two")).connected, false);
  assert.equal(await service.callback(await query("two")), false, "provider account cannot transfer users");
  q = await query("one"); now += 601000;
  const before = calls; assert.equal(await service.callback(q), false); assert.equal(calls, before);
  q = await query("one");
  wait = new Promise(resolve => { release = resolve; });
  const inflight = service.callback(q);
  // Let state consumption reach the fake provider without timing sleeps.
  while (!calls || (await db.garminOAuthState.count({ where: { userId: "one" } }))) await new Promise(resolve => setTimeout(resolve, 1));
  await service.start("one"); release();
  assert.equal(await inflight, false, "superseding start invalidates an in-flight callback");
  await service.callback(await query("one"));
  const delivery = new GarminDeliveryService(db, config);
  const payload = fixture ?? { activities: [{ userId: providerId, summaryId: "summary", activityId: "activity", activityType: "RUNNING", startTimeInSeconds: 1700000000, durationInSeconds: 1800, distanceInMeters: 5000 }] };
  await Promise.all([delivery.receive(payload, "activities"), delivery.receive(payload, "activities")]);
  assert.equal(await db.garminDelivery.count(), 1);
  assert.equal(await db.activity.count(), 0, "receipt acknowledges before health processing");
  const { durationInSeconds: _duration, timerDurationInSeconds: _timer, elapsedTimeInSeconds: _elapsed,
    movingDurationInSeconds: _moving, clockDurationInSeconds: _clock, ...missingTiming } = payload.activities[0];
  await delivery.receive({ activities: [{ ...missingTiming, activityId: "missing-timing" }, ...payload.activities] }, "activities");
  await delivery.receive({ activities: [{ ...missingTiming, activityId: "missing-timing-only" }] }, "activities");
  await delivery.receive({ manuallyUpdatedActivities: [{ ...payload.activities[0], activityId: "general-manual-update" }] }, "activities");
  assert.equal(await db.garminDelivery.count(), 1, "only valid siblings persist; skipped timing/manual records leave no raw payload or receipt");
  const rawReceipt = await db.garminDelivery.findFirstOrThrow();
  const receiptCipher = new GarminCipher(config.key);
  assert.deepEqual(receiptCipher.open(rawReceipt.encryptedPayload, `delivery:${rawReceipt.id}`),
    { activities: (await import("../dist/services/garmin/delivery.js")).normalizeGarminDeliveryEnvelope(payload).activities });
  await assert.rejects(() => delivery.receive({ activities: [...payload.activities, { ...missingTiming, durationInSeconds: null }] }, "activities"));
  assert.equal(await db.garminDelivery.count(), 1, "malformed sibling rejects before any additional receipt");

  await Promise.all([delivery.process(), delivery.process()]);
  assert.equal(await db.activity.count(), 1);
  const activity = await db.activity.findFirstOrThrow();
  assert.equal(activity.syncSource, "garmin-connect");
  if (fixture) {
    assert.equal(activity.distanceM, 4976.83); assert.equal(activity.durationSecs, 1789);
    assert.equal(activity.avgHeartRate, 144); assert.equal(activity.routeBlob, null); assert.equal(activity.routeMetadata, null);
    await delivery.receive(payload, "activities"); await delivery.process(); assert.equal(await db.activity.count(), 1);
  }
  // Same-account phones consume a shared canonical row, including cached/offline reconciliation.
  const { Hono } = await import("hono");
  const { default: activities } = await import("../dist/routes/activities.js");
  const app = new Hono();
  app.use("*", async (c, next) => { c.set("auth", { internalUserId: "one" }); await next(); });
  app.route("/activities", activities);
  for (const capability of ["ios-summary-import-v1", "android-summary-import-v1"]) {
    const headers = { "X-Plainstride-Garmin-Capability": capability };
    const list = await (await app.request("/activities", { headers })).json();
    assert.deepEqual(list.activities.map(row => row.id), [activity.id]);
    const detail = await (await app.request(`/activities/${activity.id}`, { headers })).json();
    assert.equal(detail.id, activity.id);
    const changed = await (await app.request("/activities/cached-changes", { method: "POST", headers: { ...headers, "Content-Type": "application/json" }, body: JSON.stringify({ records: [{ id: activity.id, updatedAt: null }] }) })).json();
    assert.deepEqual(changed.activities.map(row => row.id), [activity.id]);
  }
  await delivery.receive(payload, "activities");
  await Promise.all([delivery.process(), delivery.process()]);
  assert.equal(await db.activity.count(), 1, "cross-phone reads and delivery replay retain one canonical activity");
  assert.equal((await db.activity.findFirstOrThrow()).id, activity.id);
  // Owner canary: auth, status, receipt, manual-feed replay and drain each
  // independently enforce one account. A pre-existing other-account backlog is untouched.
  const ownerConfig = { ...config, productionCanaryImportEnabled: true, productionCanaryDetailsEnabled: true, canaryUserIds: ["one"] };
  const ownerService = new GarminProduction(db, ownerConfig, request, () => now);
  const ownerDelivery = new GarminDeliveryService(db, ownerConfig);
  assert.equal((await ownerService.status("two")).available, false);
  await assert.rejects(() => ownerService.start("two"), /unavailable/);
  const cipher = new GarminCipher(config.key);
  const otherPayload = { activities: [{ ...payload.activities[0], userId: "other-provider", activityId: "other-activity" }] };
  await db.garminConnection.update({ where: { userId: "two" }, data: { active: true, providerHash: cipher.hash("provider:other-provider"), generation: "other-generation", encryptedLink: cipher.seal({ providerUserId: "other-provider", permissions: ["ACTIVITY_EXPORT"] }, "connection:two") } });
  const countBeforeOther = await db.garminDelivery.count();
  await ownerDelivery.receive(otherPayload, "activities");
  await ownerDelivery.receive({ deregistrations: [{ userId: "other-provider" }] }, "deregistrations");
  await ownerDelivery.receive({ userPermissionsChange: [{ userId: "other-provider", summaryId: "other-withdraw", permissions: [] }] }, "userPermissionsChange");
  assert.equal(await db.garminDelivery.count(), countBeforeOther);
  assert.equal((await db.garminConnection.findUniqueOrThrow({ where: { userId: "two" } })).active, true);
  await db.garminDelivery.create({ data: { id: "other-pending", userId: "two", generation: "other-generation", status: "pending", encryptedPayload: cipher.seal(otherPayload, "delivery:other-pending") } });
  await ownerDelivery.receive({ manuallyUpdatedActivities: payload.activities }, "activities");
  await ownerDelivery.process();
  assert.equal(await db.activity.count(), 1, "manual replay retains canonical identity");
  const detail = { userId: providerId, summaryId: "detail-replay", activityId: payload.activities[0].activityId,
    summary: { ...payload.activities[0], startingLatitudeInDegree: 51, startingLongitudeInDegree: -114 },
    samples: [{ latitudeInDegree: 51, longitudeInDegree: -114 }] };
  await ownerDelivery.receive({ activityDetails: [detail] }, "activities");
  const detailReceipt = await db.garminDelivery.findFirstOrThrow({ where: { userId: "one", status: "pending" } });
  const retainedDetail = cipher.open(detailReceipt.encryptedPayload, `delivery:${detailReceipt.id}`);
  assert.equal(JSON.stringify(retainedDetail).includes("samples"), false);
  assert.equal(JSON.stringify(retainedDetail).includes("Latitude"), false);
  await ownerDelivery.process();
  assert.equal(await db.activity.count(), 1, "details replay uses shared stable activity identity");
  assert.equal((await db.activity.findUniqueOrThrow({ where: { id: activity.id } })).durationSecs, activity.durationSecs);

  assert.equal((await db.garminDelivery.findUniqueOrThrow({ where: { id: "other-pending" } })).status, "pending");
  await db.garminDelivery.delete({ where: { id: "other-pending" } });
  await delivery.receive({ activities: [{ ...payload.activities[0], activityId: "permission-pending" }] }, "activities");
  await delivery.receive({ userPermissionsChange: [{ userId: providerId, summaryId: "withdraw", permissions: [] }] }, "userPermissionsChange");
  assert.equal((await service.status("one")).activityImportEnabled, false);
  await delivery.receive({ userPermissionsChange: [{ userId: providerId, summaryId: "stale-grant", permissions: ["ACTIVITY_EXPORT"] }] }, "userPermissionsChange");
  assert.equal((await service.status("one")).activityImportEnabled, false, "reordered grant cannot resume imports");
  await delivery.process(); assert.equal(await db.activity.count(), 1);
  await service.callback(await query("one"));
  assert.equal(await db.workoutCompletion.count(), 0);
  assert.equal(await db.planningEvent.count(), 0);
  await db.activity.update({ where: { id: activity.id }, data: { deletedAt: new Date() } });
  await delivery.receive({ activities: [{ ...payload.activities[0], summaryId: "revision" }] }, "activities");
  await delivery.process(); assert.equal(await db.activity.count(), 1);
  assert.ok((await db.activity.findUniqueOrThrow({ where: { id: activity.id } })).deletedAt);
  await delivery.receive({ activities: [{ ...payload.activities[0], activityId: "pending-before-disconnect" }] }, "activities");
  failRevocation = true;
  service = new GarminProduction(db, { ...config, linkEnabled: false }, request, () => now);
  assert.equal((await service.status("one")).available, false);
  await assert.rejects(() => service.disconnect("one"));
  service = new GarminProduction(db, { ...config, linkEnabled: false }, request, () => now);
  const pendingStatus = await service.status("one");
  assert.equal(pendingStatus.connected, false);
  assert.equal(pendingStatus.disconnectPending, true, "revocation retry remains visible after service restart with linking disabled");
  assert.equal(pendingStatus.activityImportEnabled, false);
  const excludedService = new GarminProduction(db, { ...config, canaryUserIds: ["two"] }, request, () => now);
  assert.deepEqual(await excludedService.status("one"), { available: false, connected: false, disconnectPending: true, activityImportEnabled: false, lastImportedAt: null }, "rollout exclusion must not hide revocation retry");
  assert.ok((await db.garminConnection.findUniqueOrThrow({ where: { userId: "one" } })).encryptedLink);
  await assert.rejects(() => service.start("one"));
  await delivery.process(); assert.equal(await db.activity.count(), 1, "disconnect invalidates pending deliveries");
  failRevocation = false; await service.disconnect("one");
  assert.equal((await service.status("one")).disconnectPending, false);
  assert.equal((await db.garminConnection.findUniqueOrThrow({ where: { userId: "one" } })).encryptedLink, null);
  service = new GarminProduction(db, config, request, () => now);
  await service.callback(await query("one"));
  const freshDetails = { activityDetails: [{ ...detail, activityId: "detail-created", summary: {
    ...detail.summary, activityId: "detail-created", durationInSeconds: 720,
  } }] };
  await ownerDelivery.receive(freshDetails, "activities");
  await ownerDelivery.process();
  assert.equal(await db.activity.count(), 2, "complete details creates canonical history");
  const detailCreated = await db.activity.findFirstOrThrow({ where: { userId: "one", deletedAt: null } });
  assert.equal(detailCreated.durationSecs, 720);
  assert.equal(detailCreated.routeBlob, null);
  assert.equal(detailCreated.routeMetadata, null);
  await db.activity.update({ where: { id: detailCreated.id }, data: { title: "Owner edit", deletedAt: new Date() } });
  await ownerDelivery.receive({ activities: [{ ...freshDetails.activityDetails[0].summary, userId: providerId, summaryId: "standard-replay" }] }, "activities");
  await ownerDelivery.process();
  assert.equal(await db.activity.count(), 2, "cross-feed replay preserves details tombstone");
  assert.equal((await db.activity.findUniqueOrThrow({ where: { id: detailCreated.id } })).title, "Owner edit");
  // General details admits an account outside the singleton canary, through the
  // same authenticated identity, durable receipt and canonical importer.
  const generalDetails = new GarminDeliveryService(db, { ...config, generalDetailsEnabled: true });
  const generalPayload = { activityDetails: [{ ...detail, userId: "other-provider", activityId: "general-detail-created", summary: {
    ...detail.summary, userId: "other-provider", activityId: "general-detail-created", durationInSeconds: 900,
  } }] };
  await assert.rejects(() => delivery.receive(generalPayload, "activities"));
  const disabledDetails = new GarminDeliveryService(db, { ...config, generalDetailsEnabled: true, importEnabled: false });
  await assert.rejects(() => disabledDetails.receive(generalPayload, "activities"));
  await generalDetails.receive(generalPayload, "activities");
  await generalDetails.process();
  assert.equal(await db.activity.count(), 3, "general details creates canonical history outside owner-only canary mode");
  const generalRow = await db.activity.findFirstOrThrow({ where: { userId: "two", deletedAt: null } });
  assert.equal(generalRow.durationSecs, 900);
  assert.equal(generalRow.routeBlob, null);
  const { accountStatistics } = await import("../dist/services/statistics/service.js");
  assert.equal((await accountStatistics("two", "UTC", 2, true)).includesGarminActivities, true, "canonical imported Garmin facts declare statistics contribution");
  assert.equal((await accountStatistics("one", "UTC", 2, true)).includesGarminActivities, false, "deleted Garmin activities do not attribute current statistics");
  await generalDetails.receive(generalPayload, "activities");
  await generalDetails.process();
  assert.equal(await db.activity.count(), 3, "general details replay is idempotent");
  await delivery.receive({ deregistrations: [{ userId: providerId }] }, "deregistrations");
  await delivery.process(); assert.equal((await service.status("one")).connected, false);
  assert.equal((await db.garminConnection.findUniqueOrThrow({ where: { userId: "one" } })).encryptedLink, null);
  await db.user.delete({ where: { id: "one" } });
  assert.equal(await db.garminDelivery.count({ where: { userId: "one" } }), 0); assert.equal(await db.garminOAuthState.count({ where: { userId: "one" } }), 0);
  assert.equal(await db.activity.count({ where: { userId: "two" } }), 1, "owner deletion retains nonowner history");
  await db.user.delete({ where: { id: "two" } });
  assert.equal(await db.garminDelivery.count(), 0);
  console.info("Garmin isolated production regression passed: persistence, replay, expiry, identity, races, inbox, tombstones, disconnect and revocation.");
} catch (error) { console.error("Garmin isolated regression failed", { name: error?.name, code: error?.code, assertion: error?.actual !== undefined ? error.message : undefined }); process.exitCode = 1; }
finally { if (db) await db.$disconnect(); await postgres.stop(); rmSync(dir, { recursive: true, force: true }); }

// Bounded real-route regression. Never accepts an existing database or credentials.
import assert from "node:assert/strict";
import EmbeddedPostgres from "embedded-postgres";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
if (process.env.DATABASE_URL || process.env.NODE_ENV === "production" || process.env.K_SERVICE) throw new Error("Fixture requires isolated environment");
const backendDir = resolve(fileURLToPath(new URL("..", import.meta.url)));
const dir = mkdtempSync(join(tmpdir(), "garmin-activity-edits-"));
const password = randomBytes(24).toString("hex");
const postgres = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "fixture", password, port: 54359, persistent: false, onLog: () => {}, onError: () => {} });
let db;
try {
  await postgres.initialise(); await postgres.start();
  process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:54359/postgres?schema=public`;
  const schema = spawnSync(join(backendDir, "node_modules/.bin/prisma"), ["db", "push", "--skip-generate"], { cwd: backendDir, env: process.env, encoding: "utf8" });
  assert.equal(schema.status, 0, "isolated schema setup");
  const { Hono } = await import("hono");
  const { getPrismaClient } = await import("../dist/services/prisma.js");
  const { importGarminPush } = await import("../dist/services/garmin/activityImport.js");
  const { isDirectGarminActivity, aiEligibleActivityWhere } = await import("../dist/services/aiActivityPrivacy.js");
  const { default: activities } = await import("../dist/routes/activities.js");
  db = getPrismaClient();
  for (const id of ["one", "two"]) await db.user.create({ data: { id, username: id, displayName: "Fixture", calendarTimeZone: "UTC" } });
  const imported = await importGarminPush(db, "one", "provider", { activities: [{ userId: "provider", summaryId: "summary", activityType: "RUNNING", startTimeInSeconds: 1700000000, durationInSeconds: 1800, distanceInMeters: 5000, averageHeartRateInBeatsPerMinute: 140, activeKilocalories: 200 }] });
  const original = await db.activity.findUniqueOrThrow({ where: { id: imported[0].id } });
  const app = new Hono();
  app.use("*", async (c, next) => { c.set("auth", { internalUserId: c.req.header("X-Fixture-User") ?? "one" }); await next(); });
  app.route("/activities", activities);
  const payload = { clientActivityId: original.clientActivityId, syncSource: "ios-local-store", type: "cycling", title: "Edited run", startedAt: original.startedAt.toISOString(), durationSecs: 2000, distanceM: 6000, avgPace: 333.333,
    avgHeartRate: 1, energyKilocalories: 999, activityEventId: "must-not-be-read", followedRouteId: "unknown-route", followedRouteCompleted: true,
    clientUpdatedAt: new Date(original.clientUpdatedAt.getTime() + 10000).toISOString(), clientData: { source: original.clientData.source, gear: { shoeId: "fixture-shoe" }, guideNudge: "untrusted", recognitionBadgeIDs: ["untrusted"], performedWorkoutReference: { invalid: true }, recordingSession: { sessionUUID: randomUUID() }, activityEventID: "untrusted", followedRoute: { id: "untrusted" }, photoOrder: [randomUUID()] } };
  const calls = [];
  // Detect attempted orchestration, even when an empty fixture would hide effects.
  let guard = true;
  const allowed = new Set(["User", "Activity", "Route", "Photo"]);
  db.$use(async (params, next) => {
    if (guard && params.model && !allowed.has(params.model)) { calls.push(params.model); throw new Error(`Unexpected downstream access: ${params.model}`); }
    return next(params);
  });
  let networkCalls = 0;
  globalThis.fetch = async () => { networkCalls++; throw new Error("No external requests permitted"); };
  const post = async (data, user = "one") => {
    const response = await app.request("/activities", { method: "POST", headers: { "Content-Type": "application/json", "X-Fixture-User": user }, body: JSON.stringify(data) });
    return { status: response.status, body: await response.json() };
  };
  const initialUser = await db.user.findUniqueOrThrow({ where: { id: "one" } });
  const edited = await post(payload);
  assert.equal(edited.status, 200); assert.equal(edited.body.id, original.id); assert.equal(edited.body.clientActivityId, original.clientActivityId);
  assert.equal(edited.body.routeCompletionRecorded, false); assert.deepEqual(edited.body.groupContributions, []);
  assert.equal(edited.body.reconciliation.completion, null); assert.equal(edited.body.reconciliation.planningRevision, initialUser.planningStateRevision);
  assert.equal(edited.body.reconciliation.statisticsRevision, initialUser.statisticsRevision + 1);
  assert.ok(edited.body.serverUpdatedAt); assert.equal(edited.body.uploadedAt, edited.body.serverUpdatedAt);
  const saved = await db.activity.findUniqueOrThrow({ where: { id: original.id } });
  assert.equal(saved.title, payload.title); assert.equal(saved.durationSecs, 2000); assert.equal(saved.distanceM, 6000);
  for (const key of ["id", "clientActivityId", "importSourceKey", "syncSource", "type", "avgHeartRate", "energyKilocalories"]) assert.deepEqual(saved[key], original[key], key);
  assert.deepEqual(saved.clientData.source, original.clientData.source); assert.equal(saved.clientData.guideNudge, ""); assert.deepEqual(saved.clientData.recognitionBadgeIDs, []);
  assert.deepEqual(saved.clientData.gear, payload.clientData.gear); assert.deepEqual(saved.clientData.photoOrder, payload.clientData.photoOrder);
  assert.equal(saved.clientData.performedWorkoutReference, null); assert.ok(isDirectGarminActivity(saved));
  assert.equal(await db.activity.count({ where: aiEligibleActivityWhere() }), 0);
  // Real read serialization must retain required native ActivityClientExtras fields.
  const read = await (await app.request("/activities", { headers: { "X-Plainstride-Garmin-Capability": "ios-summary-import-v1" } })).json();
  const serialized = read.activities[0];
  assert.equal(serialized.clientActivityId, original.clientActivityId); assert.deepEqual(serialized.clientData.source, original.clientData.source);
  assert.equal(typeof serialized.clientData.guideNudge, "string"); assert.deepEqual(serialized.clientData.recognitionBadgeIDs, []);
  // Equal/older/unversioned retries do not erase a committed edit.
  for (const version of [payload.clientUpdatedAt, original.clientUpdatedAt.toISOString(), undefined]) {
    assert.equal((await post({ ...payload, title: "stale", clientUpdatedAt: version })).status, 200);
    assert.equal((await db.activity.findUniqueOrThrow({ where: { id: original.id } })).title, payload.title);
  }
  // A changed local UUID resolves by trusted existing Garmin source; it cannot duplicate.
  const alias = await post({ ...payload, clientActivityId: randomUUID() });
  assert.equal(alias.body.clientActivityId, original.clientActivityId); assert.equal(await db.activity.count(), 1);
  // Missing or relabelled provenance on a known UUID cannot escape history isolation.
  let relabelVersion = 0;
  for (const source of [undefined, { kind: "outbound" }, { kind: "appleHealth", externalID: "fake" }]) {
    relabelVersion++;
    const title = `Relabel edit ${relabelVersion}`;
    const result = await post({ ...payload, title, durationSecs: 2000 + relabelVersion, clientUpdatedAt: new Date(Date.parse(payload.clientUpdatedAt) + relabelVersion * 10000).toISOString(), clientData: { ...payload.clientData, source } });
    const edited = await db.activity.findUniqueOrThrow({ where: { id: original.id } });
    assert.equal(result.status, 200); assert.equal(edited.title, title); assert.equal(edited.durationSecs, 2000 + relabelVersion);
    assert.deepEqual(edited.clientData.source, original.clientData.source);
  }
  const beforeConcurrent = await db.user.findUniqueOrThrow({ where: { id: "one" } });
  const concurrent = await Promise.all([0, 1].map(() => post({ ...payload, clientActivityId: randomUUID(), clientUpdatedAt: new Date(Date.parse(payload.clientUpdatedAt) + 40000).toISOString() })));
  for (const result of concurrent) assert.equal(result.body.id, original.id);
  assert.equal(await db.activity.count(), 1);
  assert.equal((await db.user.findUniqueOrThrow({ where: { id: "one" } })).statisticsRevision, beforeConcurrent.statisticsRevision + 1);
  // Immutable DB marker also fences a row whose optional JSON source was lost.
  const withoutSource = { ...saved.clientData }; delete withoutSource.source;
  await db.activity.update({ where: { id: original.id }, data: { clientData: withoutSource } });
  assert.equal((await post({ ...payload, clientUpdatedAt: new Date(Date.parse(payload.clientUpdatedAt) + 50000).toISOString(), clientData: { source: { kind: "outbound" } } })).status, 200);
  const recovered = await db.activity.findUniqueOrThrow({ where: { id: original.id } });
  assert.equal(recovered.importSourceKey, original.importSourceKey); assert.equal(recovered.clientData.source.kind, "garmin");
  assert.equal(recovered.clientData.source.externalID, original.clientData.source.externalID);
  assert.deepEqual(recovered.clientData.recognitionBadgeIDs, []); assert.equal(recovered.clientData.guideNudge, "");
  assert.equal((await post({ ...payload, clientActivityId: randomUUID() }, "two")).status, 409);
  assert.equal((await post({ ...payload, clientActivityId: randomUUID(), clientData: { source: { kind: "garmin", externalID: "forged" } } })).status, 409);
  // Canonical deletion also removes private activity attachments.
  allowed.add("MeasurementPhoto");
  allowed.add("ActivityJournal");
  assert.equal((await app.request(`/activities/${original.id}`, { method: "DELETE" })).status, 200);
  allowed.delete("ActivityJournal");
  allowed.delete("MeasurementPhoto");
  assert.equal((await post({ ...payload, clientActivityId: randomUUID(), clientUpdatedAt: "2099-01-01T00:00:00.000Z" })).body.id, original.id);
  assert.ok((await db.activity.findUniqueOrThrow({ where: { id: original.id } })).deletedAt);
  assert.equal(await db.activity.count(), 1); assert.deepEqual(calls, []); assert.equal(networkCalls, 0);
  assert.equal((await db.user.findUniqueOrThrow({ where: { id: "one" } })).planningStateRevision, initialUser.planningStateRevision);
  guard = false;
  for (const model of ["post", "workoutCompletion", "planningEvent", "guideProfile", "recognitionAward", "routeCompletion"]) assert.equal(await db[model].count(), 0, model);
  // Existing native and Apple Health Garmin sources keep ordinary edit semantics.
  for (const kind of ["outbound", "garminViaHealth"]) {
    const clientActivityId = randomUUID();
    const row = await db.activity.create({ data: { userId: "one", clientActivityId, type: "running", startedAt: original.startedAt, title: "Before", clientData: { source: { kind, externalID: randomUUID() } } } });
    assert.equal((await post({ ...payload, clientActivityId })).status, 409, "native provenance cannot become direct Garmin");
    const result = await post({ clientActivityId, title: "Normal edit", startedAt: original.startedAt.toISOString(), clientUpdatedAt: "2030-01-01T00:00:00.000Z", clientData: row.clientData });
    assert.equal(result.status, 200); assert.equal((await db.activity.findUniqueOrThrow({ where: { id: row.id } })).title, "Normal edit");
  }
  console.info("Garmin activity edit regression passed: canonical identity, source, versioning, native DTO, no orchestration, forgery, tombstones, and native/Health preservation.");
} catch (error) { console.error(error); process.exitCode = 1; }
finally { if (db) await db.$disconnect(); await postgres.stop(); rmSync(dir, { recursive: true, force: true }); }

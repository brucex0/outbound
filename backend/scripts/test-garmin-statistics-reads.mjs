// Bounded real-route regression. Never accepts an existing database or credentials.
import assert from "node:assert/strict";
import EmbeddedPostgres from "embedded-postgres";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
if (process.env.DATABASE_URL || process.env.NODE_ENV === "production" || process.env.K_SERVICE) throw new Error("Fixture requires isolated environment");
const backendDir = resolve(fileURLToPath(new URL("..", import.meta.url)));
const dir = mkdtempSync(join(tmpdir(), "garmin-statistics-reads-"));
const password = randomBytes(24).toString("hex");
const postgres = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "fixture", password, port: 54361, persistent: false, onLog: () => {}, onError: () => {} });
let db;
try {
  await postgres.initialise(); await postgres.start();
  process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:54361/postgres?schema=public`;
  const schema = spawnSync(join(backendDir, "node_modules/.bin/prisma"), ["db", "push", "--skip-generate"], { cwd: backendDir, env: process.env, encoding: "utf8" });
  assert.equal(schema.status, 0, "isolated schema setup");
  const { Hono } = await import("hono");
  const { getPrismaClient } = await import("../dist/services/prisma.js");
  const { default: activities } = await import("../dist/routes/activities.js");
  const { default: statistics } = await import("../dist/routes/statistics.js");
  db = getPrismaClient();
  for (const id of ["one", "two"]) await db.user.create({ data: { id, username: id, displayName: "Fixture", calendarTimeZone: "UTC" } });
  const app = new Hono();
  app.use("*", async (c, next) => { c.set("auth", { internalUserId: c.req.header("X-Fixture-User") ?? "one" }); await next(); });
  app.route("/activities", activities);
  app.route("/statistics", statistics);
  const capability = { "X-Plainstride-Garmin-Capability": "android-summary-import-v1" };
  for (const userId of ["one", "two"]) {
    await db.trainingGoal.create({ data: { userId, type: "consistency", priority: "normal", daysPerWeekTarget: 3 } });
    for (const [suffix, distanceM, extra] of [
      ["native", 1000, { clientData: { source: { kind: "outbound" }, gear: { shoeID: "shared" } } }],
      ["key", 2000, { importSourceKey: `garmin:${userId}`, clientData: { gear: { shoeID: "shared" } } }],
      ["json", 3000, { clientData: { source: { kind: "garmin" }, gear: { shoeID: "direct" } } }],
      ["deleted", 9000, { deletedAt: new Date(), clientData: { source: { kind: "garmin" } } }],
    ]) await db.activity.create({ data: { id: `${userId}-${suffix}`, userId, type: "running", startedAt: new Date(Date.now() - 1000), durationSecs: 600, distanceM, ...extra } });
  }
  // A current-version fact with stale source attribution still honors canonical provenance.
  const { activityFact } = await import("../dist/services/statistics/facts.js");
  const staleSource = await db.activity.findUniqueOrThrow({ where: { id: "two-key" } });
  await db.activity.update({ where: { id: staleSource.id }, data: { statisticsFacts: activityFact(staleSource) } });
  const get = async (userId, capable) => {
    const response = await app.request("/statistics", { headers: { "X-Fixture-User": userId, ...(capable ? capability : {}) } });
    assert.equal(response.status, 200);
    return response.json();
  };
  // Both initial cache fill orders, then repeated alternation without revision changes.
  for (const [userId, modes] of [["one", [true, false, true, false]], ["two", [false, true, false, true]]]) {
    for (const capable of modes) {
      const snapshot = await get(userId, capable);
      assert.equal(snapshot.lifetime.activityCount, capable ? 3 : 1);
      assert.equal(snapshot.lifetime.distanceMeters, capable ? 6000 : 1000);
      assert.equal(snapshot.currentWeek.activityCount, capable ? 3 : 1);
      assert.equal(snapshot.sports.running.currentWeek.activityCount, capable ? 3 : 1);
      assert.equal(snapshot.weeklyRunGoal.completedRuns, capable ? 3 : 1);
      assert.equal(snapshot.gear.shared.distanceMeters, capable ? 3000 : 1000);
      assert.equal(snapshot.gear.direct?.distanceMeters, capable ? 3000 : undefined);
      assert.equal(snapshot.includesGarminActivities, capable);
      assert.equal(snapshot.includesDirectGarminActivities, capable);
      assert.equal(snapshot.coachingReferencePace, capable ? 300 : 600);
      assert.equal((await db.activity.findUniqueOrThrow({ where: { id: `${userId}-key` } })).importSourceKey, `garmin:${userId}`, "lazy facts preserve canonical provenance");
    }
  }
  await db.user.create({ data: { id: "health-only", username: "health-only", displayName: "Fixture", calendarTimeZone: "UTC" } });
  await db.activity.create({ data: { id: "health-only-run", userId: "health-only", type: "running", startedAt: new Date(Date.now() - 1000), durationSecs: 600, distanceM: 1000, clientData: { source: { kind: "garminViaHealth" } } } });
  for (const capable of [true, false, true, false]) {
    const snapshot = await get("health-only", capable);
    assert.equal(snapshot.lifetime.activityCount, 1);
    assert.equal(snapshot.currentWeek.distanceMeters, 1000);
    assert.equal(snapshot.includesGarminActivities, true, "Health Garmin attribution remains visible");
    assert.equal(snapshot.includesDirectGarminActivities, false, "Health-only context stays eligible for Assistant");
  }
  // Legacy canary owner has history access, but no blended automatic-assistant stats.
  process.env.GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED = "true";
  process.env.GARMIN_CANARY_USER_IDS = "one";
  assert.equal((await get("one", false)).lifetime.activityCount, 1);
  assert.equal((await get("one", true)).lifetime.activityCount, 3);
  const unsupported = await app.request("/statistics", { headers: { "X-Plainstride-Garmin-Capability": "android-summary-import-v0" } });
  assert.equal((await unsupported.json()).lifetime.activityCount, 1);

  const streakUser = "weekly-streak";
  const streakHeaders = { "X-Fixture-User": streakUser, "Content-Type": "application/json" };
  const anonymous = await new Hono().route("/statistics", statistics).request("/statistics");
  assert.equal(anonymous.status, 401, "statistics require account authentication");
  await db.user.create({ data: { id: streakUser, username: streakUser, displayName: "Fixture", calendarTimeZone: "America/Los_Angeles" } });
  await db.activity.createMany({ data: [
    { id: "streak-mobility", userId: streakUser, type: "mobility", startedAt: new Date("2020-03-02T20:00:00Z"), durationSecs: 30 },
    { id: "streak-strength", userId: streakUser, type: "strength", startedAt: new Date("2020-03-09T20:00:00Z"), durationSecs: 10, clientData: { indoor: { kind: "strength" } } },
    { id: "streak-garmin", userId: streakUser, type: "cycling", startedAt: new Date("2020-03-10T20:00:00Z"), importSourceKey: "garmin:streak-garmin" },
  ] });
  const emptyStreak = { currentWeeks: 0, longestWeeks: 0, activeDaysThisWeek: 0, targetDays: 2, lastQualifiedWeekStart: null };
  const latestWeek = "2020-03-09T07:00:00.000Z";
  const capableInitial = await get(streakUser, true);
  assert.deepEqual(capableInitial.weeklyStreak, { ...emptyStreak, longestWeeks: 1, lastQualifiedWeekStart: latestWeek });
  assert.deepEqual((await get(streakUser, false)).weeklyStreak, emptyStreak);

  const uploadHistoricalWalk = async (startedAt, clientUpdatedAt) => app.request("/activities", {
    method: "POST",
    headers: streakHeaders,
    body: JSON.stringify({
      clientActivityId: "late-walk", type: "walking", startedAt, clientUpdatedAt, durationSecs: 15,
      clientData: { source: { kind: "strava", externalID: "fixture-streak-walk" } },
    }),
  });
  const imported = await uploadHistoricalWalk("2020-03-03T20:00:00Z", "2020-05-01T00:00:00Z");
  assert.equal(imported.status, 201, "late history save accepted");
  const capableAfterImport = await get(streakUser, true);
  assert.ok(capableAfterImport.revision > capableInitial.revision, "save invalidates the cached statistics revision");
  assert.deepEqual(capableAfterImport.weeklyStreak, { ...emptyStreak, longestWeeks: 2, lastQualifiedWeekStart: latestWeek });
  assert.deepEqual((await get(streakUser, false)).weeklyStreak, {
    ...emptyStreak, longestWeeks: 1, lastQualifiedWeekStart: "2020-03-02T08:00:00.000Z",
  });

  const edited = await uploadHistoricalWalk("2020-03-02T21:00:00Z", "2020-05-02T00:00:00Z");
  assert.equal(edited.status, 200, "date edit accepted");
  const capableAfterEdit = await get(streakUser, true);
  assert.ok(capableAfterEdit.revision > capableAfterImport.revision, "edit invalidates the cached statistics revision");
  assert.deepEqual(capableAfterEdit.weeklyStreak, capableInitial.weeklyStreak);
  assert.deepEqual((await get(streakUser, false)).weeklyStreak, emptyStreak);

  const deleted = await app.request("/activities/streak-strength", { method: "DELETE", headers: streakHeaders });
  assert.equal(deleted.status, 200, "delete accepted");
  const capableAfterDelete = await get(streakUser, true);
  assert.ok(capableAfterDelete.revision > capableAfterEdit.revision, "delete invalidates the cached statistics revision");
  assert.deepEqual(capableAfterDelete.weeklyStreak, emptyStreak);
  assert.equal(capableAfterDelete.includesDirectGarminActivities, true, "streak changes preserve statistics attribution");
  console.info("Garmin statistics reads passed: both cache orders, lifetime/week/gear/goals/pace, canonical provenance, strict legacy canary exclusion");
  console.info("Weekly streak reads passed: capable/legacy scope and saved import, date edit, and deletion across warm caches");
} finally {
  if (db) await db.$disconnect();
  await postgres.stop();
  rmSync(dir, { recursive: true, force: true });
}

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
const dir = mkdtempSync(join(tmpdir(), "garmin-activity-reads-"));
const password = randomBytes(24).toString("hex");
const postgres = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "fixture", password, port: 54360, persistent: false, onLog: () => {}, onError: () => {} });
let db;
try {
  await postgres.initialise(); await postgres.start();
  process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:54360/postgres?schema=public`;
  const schema = spawnSync(join(backendDir, "node_modules/.bin/prisma"), ["db", "push", "--skip-generate"], { cwd: backendDir, env: process.env, encoding: "utf8" });
  assert.equal(schema.status, 0, "isolated schema setup");
  const { Hono } = await import("hono");
  const { getPrismaClient } = await import("../dist/services/prisma.js");
  const { default: activities } = await import("../dist/routes/activities.js");
  db = getPrismaClient();
  for (const id of ["one", "two"]) await db.user.create({ data: { id, username: id, displayName: "Fixture", calendarTimeZone: "UTC" } });
  const definitions = [
    ["key", { importSourceKey: "garmin:fixture", clientData: { source: { kind: "outbound" } } }],
    ["json", { clientData: { source: { kind: "garmin" } } }],
    ["garmin-deleted", { importSourceKey: "garmin:deleted", deletedAt: new Date() }],
    ["native", { clientData: { source: { kind: "outbound" } } }],
    ["health", { clientData: { source: { kind: "garminViaHealth" } } }],
    ["absent", {}], ["missing-path", { clientData: { guideNudge: "" } }],
    ["null-source", { clientData: { source: null } }],
    ["native-deleted", { deletedAt: new Date() }],
  ];
  for (const [index, [id, extra]] of definitions.entries()) {
    await db.activity.create({ data: { id, userId: "one", type: "running", startedAt: new Date(Date.UTC(2026, 0, 20 - index)), ...extra } });
  }
  await db.activity.create({ data: { id: "other-user", userId: "two", type: "running", startedAt: new Date() } });
  const app = new Hono();
  app.use("*", async (c, next) => { c.set("auth", { internalUserId: c.req.header("X-Fixture-User") ?? "one" }); await next(); });
  app.route("/activities", activities);
  const capability = { "X-Plainstride-Garmin-Capability": "ios-summary-import-v1" };
  const request = (path = "", headers = {}, body) => app.request(`/activities${path}`, {
    method: body ? "POST" : "GET", headers: { ...headers, ...(body ? { "Content-Type": "application/json" } : {}) },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const ids = async (path, headers, body) => (await (await request(path, headers, body)).json()).activities.map(a => a.id);
  const direct = ["key", "json", "garmin-deleted"], normal = definitions.slice(3).map(([id]) => id);
  const cached = { records: definitions.map(([id]) => ({ id, updatedAt: null })) };
  // Ordinary history never depends on valid OAuth credentials or encryption keys.
  process.env.GARMIN_LINK_ENABLED = "true";
  process.env.GARMIN_STORAGE_KEY = "invalid";
  delete process.env.GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED;
  delete process.env.GARMIN_CANARY_USER_IDS;
  for (const headers of [{}, { "X-Plainstride-Garmin-Capability": "ios-summary-import-v0" }, { "X-Plainstride-Garmin-Capability": "android-summary-import-v0" }]) {
    assert.deepEqual(await ids("", headers), normal);
    assert.deepEqual(await ids(`?ids=${definitions.map(([id]) => id).join(",")}`, headers), normal);
    assert.deepEqual((await ids("/cached-changes", headers, cached)).sort(), [...normal].sort());
    assert.equal((await request("/key", headers)).status, 404);
    assert.equal((await request("/json", headers)).status, 404);
    assert.equal((await request("/native", headers)).status, 200);
    const first = await (await request("?limit=2", headers)).json();
    assert.deepEqual(first.activities.map(a => a.id), normal.slice(0, 2));
    assert.equal(first.hasMore, true);
    const last = await (await request("?limit=2&offset=4", headers)).json();
    assert.equal(last.hasMore, false);
    assert.equal(last.nextCursor, null);
    assert.deepEqual(await ids(`?limit=2&cursor=${first.nextCursor}`, headers), normal.slice(2, 4));
    assert.deepEqual(await ids("?limit=2&offset=2", headers), normal.slice(2, 4));
  }
  assert.deepEqual(await ids("", capability), [...direct, ...normal]);
  assert.deepEqual((await ids("/cached-changes", capability, cached)).sort(), [...direct, ...normal].sort());
  // Both phones reconcile the same canonical IDs; reading never creates a server clone.
  const android = { "X-Plainstride-Garmin-Capability": "android-summary-import-v1" };
  assert.deepEqual(await ids("", android), await ids("", capability));
  assert.deepEqual(await ids("/cached-changes", android, cached), await ids("/cached-changes", capability, cached));
  assert.deepEqual(await ids("?ids=key,json", android), ["key", "json"]);
  assert.equal((await request("/json", android)).status, 200);
  assert.equal(await db.activity.count({ where: { id: "json" } }), 1);
  const keyResponse = await request("/key", capability);
  assert.equal(keyResponse.status, 200);
  assert.deepEqual((await keyResponse.json()).clientData.source, { kind: "outbound" });
  const jsonResponse = await (await request("/json", capability)).json();
  assert.deepEqual(jsonResponse.clientData.source, { kind: "garmin" });
  assert.equal((await request("/json", capability)).status, 200);
  assert.equal((await request("/garmin-deleted", capability)).status, 404);
  assert.deepEqual(await ids("?ids=key,json", capability), ["key", "json"]);
  assert.deepEqual(await ids("", { ...capability, "X-Fixture-User": "two" }), ["other-user"]);
  assert.equal((await request("/key", { ...capability, "X-Fixture-User": "two" })).status, 404);
  assert.deepEqual(await ids("/cached-changes", capability, { records: [{ id: "key", updatedAt: "2099-01-01T00:00:00Z" }] }), []);
  process.env.GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED = "true";
  for (const allowlist of ["", "one,two", " one", "one,", "one\ntwo"]) {
    process.env.GARMIN_CANARY_USER_IDS = allowlist;
    assert.deepEqual(await ids(""), normal, `reject malformed singleton ${JSON.stringify(allowlist)}`);
  }
  process.env.GARMIN_CANARY_USER_IDS = "one";
  assert.deepEqual(await ids(""), [...direct, ...normal]);
  assert.deepEqual((await ids("/cached-changes", {}, cached)).sort(), [...direct, ...normal].sort());
  assert.equal((await request("/key")).status, 200);
  process.env.GARMIN_CANARY_USER_IDS = "two";
  assert.deepEqual(await ids(""), normal);
  console.info("Garmin activity reads: capability, canary, pagination, IDs, detail, tombstones and ordinary history passed");
} finally {
  if (db) await db.$disconnect();
  await postgres.stop();
  rmSync(dir, { recursive: true, force: true });
}

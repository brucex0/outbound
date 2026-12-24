import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import EmbeddedPostgres from "embedded-postgres";
import { Hono } from "hono";
import type { AppEnv, AuthContext } from "../types/hono.js";

async function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const server = createServer();
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      const { port } = server.address() as { port: number };
      server.close(() => resolve(port));
    });
  });
}

const owner = "journal-owner";
const other = "journal-other";
const historyPath = "/v1/activities";
const capability = "ios-summary-import-v1";
const note = "journal-only synthetic note — 跑步 🏃";
const tags = ["journal-only synthetic tag", "跑步"];

test("private activity journal HTTP lifecycle", { timeout: 120_000 }, async t => {
  assert.ok(!process.env.DATABASE_URL && !process.env.K_SERVICE && process.env.NODE_ENV !== "production",
    "Journal checks require an isolated environment.");
  const dir = await mkdtemp(join(tmpdir(), "plainstride-activity-journal-"));
  const port = await freePort();
  const pg = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "postgres", password: "fixture-only", port,
    persistent: false, onLog: () => {}, onError: () => {} });
  let db: ReturnType<typeof import("../services/prisma.js")["getPrismaClient"]> | undefined;
  try {
    await pg.initialise();
    await pg.start();
    process.env.DATABASE_URL = `postgresql://postgres:fixture-only@127.0.0.1:${port}/postgres`;
    const prisma = "node_modules/.bin/prisma";
    execFileSync(prisma, ["db", "push", "--skip-generate"], { stdio: "pipe" });
    const dbClient = (await import("../services/prisma.js")).getPrismaClient();
    db = dbClient;
    await dbClient.$executeRaw`DROP TABLE "ActivityJournal"`;
    execFileSync(prisma, ["db", "execute", "--schema", "prisma/schema.prisma", "--file",
      "prisma/migrations/20261224030000_private_activity_journal/migration.sql"], { stdio: "pipe" });
    const [{ default: activities }, { default: social }, { importGarminPush }] = await Promise.all([
      import("./activities.js"), import("./social.js"), import("../services/garmin/activityImport.js"),
    ]);
    const app = new Hono<AppEnv>();
    app.use("*", async (c, next) => {
      const user = c.req.header("X-Fixture-User");
      c.set("auth", user ? { internalUserId: user } as AuthContext : null);
      await next();
    });
    app.route(historyPath, activities);
    app.route("/v1/social", social);
    const request = (method: string, path: string, body?: object, user: string | null = owner, garmin?: string) =>
      app.request(path, {
        method,
        headers: {
          ...(user ? { "X-Fixture-User": user } : {}),
          ...(body ? { "Content-Type": "application/json" } : {}),
          ...(garmin ? { "X-Plainstride-Garmin-Capability": garmin } : {}),
        },
        body: body ? JSON.stringify(body) : undefined,
      });
    const response = async (result: Response | Promise<Response>, status: number) => {
      const envelope = await result;
      assert.equal(envelope.status, status, await envelope.clone().text());
      return { body: await envelope.json(), headers: envelope.headers };
    };

    await dbClient.user.createMany({ data: [owner, other].map(id => ({
      id, username: id, displayName: "Fixture Runner", calendarTimeZone: "UTC",
    })) });
    const start = "2026-12-20T12:00:00.000Z";
    const clientActivityId = randomUUID();
    const original = await dbClient.activity.create({
      data: { userId: owner, clientActivityId, type: "running", title: "Synthetic workout", startedAt: start,
        clientUpdatedAt: start, clientData: { source: { kind: "outbound" }, guideNudge: "" }, statisticsFacts: { fixture: true } },
    });
    const path = `${historyPath}/${original.id}`;
    const journalPath = `${path}/journal`;
    const cachedChanges = `${historyPath}/cached-changes`;
    const firstMutation = { baseRevision: 0, mutationId: randomUUID(), note, tags };
    const firstJournal = { revision: 1, mutationId: firstMutation.mutationId, note, tags };
    const put = (mutation: object, user: string | null = owner) => request("PUT", journalPath, mutation, user);

    await t.test("owner-only visibility, request validation, and cached change cursor", async () => {
      const firstOwner = await dbClient.user.findUniqueOrThrow({ where: { id: owner } });
      await response(put(firstMutation, null), 401);
      await response(put(firstMutation, other), 404);
      await response(request("PUT", `${historyPath}/${clientActivityId}/journal`, firstMutation), 404);
      for (const invalid of [
        { ...firstMutation, note: "x".repeat(50_001) },
        { ...firstMutation, tags: ["x".repeat(501)] },
        { ...firstMutation, tags: Array(201).fill("tag") },
        { ...firstMutation, note: "malformed\u0000" },
        { ...firstMutation, note: "malformed\ud800" },
        { ...firstMutation, extra: "unexpected" },
      ]) {
        const rejected = await response(put(invalid), 400);
        assert.deepEqual(rejected.body, { error: "Invalid activity journal." });
      }
      assert.deepEqual((await response(request("GET", path), 200)).body.journal, null);
      const saved = await response(put(firstMutation), 200);
      assert.deepEqual(saved.body, { result: "saved", journal: firstJournal });
      assert.equal(saved.headers.get("Cache-Control"), "private, no-store");

      const activity = await dbClient.activity.findUniqueOrThrow({ where: { id: original.id } });
      assert.ok(activity.updatedAt > original.updatedAt);
      const { updatedAt: _before, ...before } = original;
      const { updatedAt: _after, ...after } = activity;
      assert.deepEqual(after, before);
      assert.deepEqual(await dbClient.user.findUniqueOrThrow({ where: { id: owner } }), firstOwner);
      assert.equal(await dbClient.post.count(), 0);
      assert.equal((await response(request("GET", path, undefined, other), 404)).body.journal, undefined);
      for (const user of [null, other]) {
        const isolated = await response(request("POST", cachedChanges, { records: [{ id: original.id }] }, user), user ? 200 : 401);
        assert.equal(JSON.stringify(isolated.body).includes(note), false);
      }
      const activityList = await response(request("GET", historyPath), 200);
      assert.equal(activityList.headers.get("Cache-Control"), "private, no-store");
      assert.deepEqual(activityList.body.activities[0].journal, firstJournal);
      assert.equal(activityList.body.activities[0].clientData.journal, undefined);
      assert.deepEqual((await response(request("GET", path), 200)).body.journal, firstJournal);
      const cached = await response(request("POST", cachedChanges, {
        records: [{ id: original.id, updatedAt: original.updatedAt.toISOString() }],
      }), 200);
      assert.equal(cached.headers.get("Cache-Control"), "private, no-store");
      assert.deepEqual(cached.body.activities[0].journal, firstJournal);
    });

    await t.test("legacy activity upload preserves journal and Social projection excludes it", async () => {
      const draft = { clientActivityId, type: "running", title: "Ordinary edit", startedAt: start,
        clientUpdatedAt: "2026-12-20T12:10:00.000Z", journal: firstJournal,
        clientData: { source: { kind: "outbound" }, journal: { note: "injected journal" } } };
      const upload = await response(request("POST", historyPath, draft), 200);
      assert.equal(upload.body.journal, undefined);
      const restored = (await response(request("GET", path), 200)).body;
      assert.deepEqual(restored.journal, firstJournal);
      assert.equal(restored.clientData.journal, undefined);
      const socialHome = (await response(request("GET", "/v1/social/home"), 200)).body;
      assert.ok(socialHome.posts.some((post: { activity?: { id: string } }) => post.activity?.id === original.id));
      assert.doesNotMatch(JSON.stringify(socialHome), /journal-only synthetic/);
    });

    await t.test("current replay, concurrent CAS and revisioned clear do not lose an accepted write", async () => {
      assert.deepEqual((await response(put(firstMutation), 200)).body, { result: "saved", journal: firstJournal });
      const before = await dbClient.activity.findUniqueOrThrow({ where: { id: original.id } });
      await response(put({ ...firstMutation, mutationId: firstMutation.mutationId.toUpperCase() }), 200);
      assert.deepEqual(await dbClient.activity.findUniqueOrThrow({ where: { id: original.id } }), before);
      const contenders = ["first contender", "second contender"].map(value => ({
        baseRevision: 1, mutationId: randomUUID(), note: value, tags: [],
      }));
      const concurrent = await Promise.all(contenders.map(async mutation => (await response(put(mutation), 200)).body));
      assert.deepEqual(concurrent.map(outcome => outcome.result).sort(), ["conflict", "saved"]);
      assert.deepEqual(concurrent[0].journal, concurrent[1].journal);
      assert.equal(concurrent[0].journal.revision, 2);

      const clear = { baseRevision: 2, mutationId: randomUUID(), note: "", tags: [] };
      const cleared = { revision: 3, mutationId: clear.mutationId, note: "", tags: [] };
      assert.deepEqual((await response(put(clear), 200)).body, { result: "saved", journal: cleared });
      assert.deepEqual((await response(put(clear), 200)).body, { result: "saved", journal: cleared });
      assert.deepEqual((await response(put(firstMutation), 200)).body, { result: "conflict", journal: cleared });
      assert.deepEqual((await response(request("GET", path), 200)).body.journal, cleared);
    });

    await t.test("direct Garmin replay and edit preserve journal, account delete cascades", async () => {
      const garminPush = { activities: [{ userId: "fixture-provider", summaryId: "summary", activityType: "RUNNING",
        startTimeInSeconds: 1_700_000_000, durationInSeconds: 1800, distanceInMeters: 5000 }] };
      const [imported] = await importGarminPush(dbClient, other, "fixture-provider", garminPush);
      assert.equal(imported.status, "created");
      const garmin = await dbClient.activity.findUniqueOrThrow({ where: { id: imported.id } });
      const garminPath = `${historyPath}/${garmin.id}`;
      await response(request("PUT", `${garminPath}/journal`, firstMutation, other), 404);
      const saved = await response(request("PUT", `${garminPath}/journal`, firstMutation, other, capability), 200);
      assert.deepEqual(saved.body.journal, firstJournal);
      await response(request("POST", historyPath, {
        clientActivityId: garmin.clientActivityId, type: "running", startedAt: garmin.startedAt.toISOString(),
        clientUpdatedAt: "2030-01-01T00:00:00.000Z", title: "Garmin edited", clientData: { journal: {} },
      }, other), 200);
      const [duplicate] = await importGarminPush(dbClient, other, "fixture-provider", garminPush);
      assert.equal(duplicate.status, "duplicate");
      const garminAfter = await response(request("GET", garminPath, undefined, other, capability), 200);
      assert.equal(garminAfter.body.title, "Garmin edited");
      assert.deepEqual(garminAfter.body.journal, firstJournal);
      assert.equal(garminAfter.body.clientData.journal, undefined);
      await dbClient.user.delete({ where: { id: other } });
      assert.equal(await dbClient.activityJournal.findUnique({ where: { activityId: garmin.id } }), null);
      assert.ok(await dbClient.activityJournal.findUnique({ where: { activityId: original.id } }));
    });

    await t.test("activity deletion clears the journal and cached tombstones never expose it", async () => {
      const mutation = { ...firstMutation, baseRevision: 3, mutationId: randomUUID() };
      await response(put(mutation), 200);
      await response(request("DELETE", path), 200);
      assert.equal(await dbClient.activityJournal.findUnique({ where: { activityId: original.id } }), null);
      await response(put(mutation), 404);
      await response(request("GET", path), 404);
      const cached = await response(request("POST", cachedChanges, { records: [{ id: original.id }] }), 200);
      assert.ok(cached.body.activities[0].deletedAt);
      assert.equal(cached.body.activities[0].journal, null);
      assert.doesNotMatch(JSON.stringify(cached.body), /journal-only synthetic/);
    });
  } finally {
    await db?.$disconnect();
    await pg.stop();
    delete process.env.DATABASE_URL;
    await rm(dir, { recursive: true, force: true });
  }
});

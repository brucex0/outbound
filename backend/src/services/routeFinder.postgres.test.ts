import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { createServer } from "node:net";
import EmbeddedPostgres from "embedded-postgres";
import { Hono } from "hono";
import type { AppEnv, AuthContext } from "../types/hono.js";
async function freePort(): Promise<number> { return new Promise(resolve => { const server = createServer(); server.listen(0, "127.0.0.1", () => { const port = (server.address() as { port: number }).port; server.close(() => resolve(port)); }); }); }
test("route finder HTTP and catalog lifecycle against isolated real Postgres", { timeout: 120000 }, async t => {
  const dir = await mkdtemp(join(tmpdir(), "plainstride-race-test-")), port = await freePort();
  const pg = new EmbeddedPostgres({ databaseDir: dir, user: "postgres", password: "fixture-only", port, persistent: false, onLog: () => {}, onError: () => {} });
  let prisma: ReturnType<typeof import("./prisma.js")["getPrismaClient"]> | undefined;
  const oldUrl = process.env.DATABASE_URL;
  try {
    await pg.initialise(); await pg.start(); await pg.createDatabase("catalog_test");
    process.env.DATABASE_URL = `postgresql://postgres:fixture-only@localhost:${port}/catalog_test`;
    execFileSync("node_modules/.bin/prisma", ["db", "push", "--skip-generate"], { env: process.env, stdio: "pipe" });
    prisma = (await import("./prisma.js")).getPrismaClient();
    const { prepareDocument } = await import("./raceCatalog/domain.js"), { collectDocument, transitionRevision, withdrawCourse } = await import("./raceCatalog/store.js");
    const { findRoutes, findSchema } = await import("./routeFinder.js");
    const router = (await import("../routes/routeFinder.js")).default;
    await prisma.user.createMany({ data: ["caller", "other"].map(id => ({ id, username: id, displayName: id, calendarTimeZone: "UTC" })) });
    let caller: string | null = "caller";
    const app = new Hono<AppEnv>(); app.use("*", async (c, next) => { c.set("auth", caller ? { internalUserId: caller } as AuthContext : null); await next(); }); app.route("/v1/routes", router);
    const request = (path: string, method = "GET", body?: unknown) => app.request(`/v1/routes${path}`, { method, headers: { "Content-Type": "application/json" }, ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
    const fixture = JSON.parse(await readFile("fixtures/race-catalog/synthetic.json", "utf8"));
    const manifest = { ...fixture, synthetic: false, evidence: { ...fixture.evidence, verified: true }, start: { latitude: 49, longitude: -123 } };
    const revision = await collectDocument(prepareDocument(manifest));
    assert.equal((await collectDocument(prepareDocument(manifest))).id, revision.id);
    await assert.rejects(() => collectDocument(prepareDocument({ ...manifest, year: 2025, evidence: { ...manifest.evidence, editionYear: 2025 } })), /course_identity_mismatch/);
    assert.equal((await request(`/race-courses/${manifest.courseId}?revisionId=${revision.id}`)).status, 404);
    await assert.rejects(() => transitionRevision(revision.id, "publish"));
    await transitionRevision(revision.id, "validate"); await transitionRevision(revision.id, "stage"); await transitionRevision(revision.id, "publish");
    await t.test("auth, validation, no-store and link-only detail", async () => {
      caller = null; assert.equal((await request("/find", "POST", {})).status, 401); caller = "caller";
      assert.equal((await request("/find", "POST", { near: { latitude: 91, longitude: 0, radiusKm: 2 } })).status, 400);
      const response = await request(`/race-courses/${manifest.courseId}`); assert.equal(response.headers.get("Cache-Control"), "private, no-store");
      const detail = await response.json(); assert.equal(detail.race.hasGeometry, false); assert.equal(detail.points, undefined);
    });
    await t.test("global aliases, year and exact distance class", async () => {
      const marathon = await collectDocument(prepareDocument({ ...manifest, courseId: "marathon-2026", name: "Vancouver Marathon", distanceCategory: "marathon" }));
      await transitionRevision(marathon.id, "validate"); await transitionRevision(marathon.id, "stage"); await transitionRevision(marathon.id, "publish");
      const find = async (q: string) => (await findRoutes("caller", findSchema.parse({ q }))).routes;
      assert.equal((await find("Van City 2026 half marathon")).length, 1);
      assert.equal((await find("Vancouver 2026 marathon")).length, 1);
      assert.equal((await find("Vancouver 2025")).length, 0);
      assert.equal((await find("温哥华 21.1km")).length, 1);
      for (const distanceCategory of ["marathon", "half_marathon"]) {
        const coastal = await collectDocument(prepareDocument({ ...manifest, courseId: `half-moon-bay-${distanceCategory}`, name: `Coastal ${distanceCategory}`, city: "Half Moon Bay", aliases: [], distanceCategory }));
        await transitionRevision(coastal.id, "validate"); await transitionRevision(coastal.id, "stage"); await transitionRevision(coastal.id, "publish");
      }
      const coastal = await find("Half Moon Bay");
      assert.equal(coastal.length, 2);
      assert.equal(coastal.some(row => row.race.distanceCategory === "marathon"), true);
      assert.deepEqual((await find("Half Moon Bay half marathon")).map(row => row.race.distanceCategory), ["half_marathon"]);
      assert.deepEqual((await find("Half Moon Bay marathon")).map(row => row.race.distanceCategory), ["marathon"]);
      const distancePage = await findRoutes("caller", findSchema.parse({ q: "21.1km", limit: 1 }));
      assert.ok(distancePage.nextCursor);
      await assert.rejects(() => findRoutes("caller", findSchema.parse({ q: "21 1km", limit: 1, cursor: distancePage.nextCursor })), /invalid_cursor/);


    });
    await t.test("visibility, stable pagination and filter/caller/tamper cursor binding", async () => {
      for (const [id, ownerId, visibility] of [["public", "other", "public"], ["private-own", "caller", "private"], ["private-other", "other", "private"]]) {
        const activity = await prisma!.activity.create({ data: { userId: ownerId, type: "running", startedAt: new Date() } });
        await prisma!.route.create({ data: { id, ownerId, visibility, sourceActivityId: activity.id, name: "SÃO-Paulo Route", activityType: "running", geometry: { type: "LineString", coordinates: [[0,0],[1,1]] }, distanceM: 1000, startLatitude: 0, startLongitude: 179.9, minLatitude: 0, maxLatitude: 1, minLongitude: 0, maxLongitude: 1 } });
      }
      await prisma!.routeBookmark.create({ data: { routeId: "private-other", userId: "caller" } });
      const community = (await findRoutes("caller", findSchema.parse({}))).routes.filter(row => row.source === "community");
      assert.equal(community.find(row => row.id === "private-own")?.isSaved, true);
      assert.equal(community.find(row => row.id === "public")?.isSaved, false);
      const seen: string[] = []; let cursor: string | null = null;
      do { const page = await findRoutes("caller", findSchema.parse({ limit: 1, ...(cursor ? { cursor } : {}) })); seen.push(...page.routes.map(r => r.id)); cursor = page.nextCursor; } while (cursor);
      assert.equal(new Set(seen).size, seen.length); assert.equal(seen.includes("private-other"), false); assert.equal(seen.includes("private-own"), true);
      assert.equal((await findRoutes("caller", findSchema.parse({ q: "sao paulo" }))).routes.length, 2);
      const first = await findRoutes("caller", findSchema.parse({ limit: 1 })); assert.ok(first.nextCursor);
      for (const input of [{ limit: 1, cursor: first.nextCursor + "x" }, { limit: 1, cursor: first.nextCursor, raceOnly: true }]) await assert.rejects(() => findRoutes("caller", findSchema.parse(input)), /invalid_cursor/);
      await assert.rejects(() => findRoutes("other", findSchema.parse({ limit: 1, cursor: first.nextCursor })), /invalid_cursor/);
      const nearby = await findRoutes("caller", findSchema.parse({ near: { latitude: 0, longitude: -179.9, radiusKm: 30 } })); assert.equal(nearby.routes.length, 2);
      const poles = await findRoutes("caller", findSchema.parse({ near: { latitude: 90, longitude: 180, radiusKm: 10 } })); assert.equal(poles.routes.length, 0);
    });
    await t.test("published geometry retains canonical direction and synthetic sources stay unpublished", async () => {
      const document = prepareDocument({ ...manifest, courseId: "geometry-2026", format: "geojson", geometryVerified: true, direction: "source_race_order", rights: { status: "permitted", url: "https://example.invalid/license", note: "Invented test permission only" } }, Buffer.from('{"type":"LineString","coordinates":[[-123,49,10],[-123.1,49.1,20]]}'));
      const geometry = await collectDocument(document);
      await transitionRevision(geometry.id, "validate"); await transitionRevision(geometry.id, "stage"); await transitionRevision(geometry.id, "publish");
      const response = await request(`/race-courses/${document.courseId}`), detail = await response.json();
      assert.equal(response.status, 200); assert.deepEqual(detail.points, document.points); assert.equal(detail.race.hasGeometry, true);
      const synthetic = await collectDocument(prepareDocument({ ...fixture, courseId: "synthetic-test-only" }));
      await transitionRevision(synthetic.id, "validate"); await transitionRevision(synthetic.id, "stage");
      await assert.rejects(() => transitionRevision(synthetic.id, "publish"), /synthetic/);
      assert.equal((await request(`/race-courses/synthetic-test-only?revisionId=${synthetic.id}`)).status, 404);
    });
    await t.test("pinned revision survives update, staged revisions unavailable, withdrawal revokes pins", async () => {
      assert.equal((await request(`/race-courses/${manifest.courseId}/bookmark`, "PUT", { revisionId: revision.id })).status, 200);
      const newer = await collectDocument(prepareDocument({ ...manifest, name: "Revised edition" }));
      assert.equal((await request(`/race-courses/${manifest.courseId}/bookmark`, "PUT", { revisionId: newer.id })).status, 404);
      await transitionRevision(newer.id, "validate"); await transitionRevision(newer.id, "stage"); await transitionRevision(newer.id, "publish");
      const saved = await findRoutes("caller", findSchema.parse({ savedOnly: true, raceOnly: true })); assert.equal(saved.routes[0].race.revisionId, revision.id);
      assert.equal((await findRoutes("other", findSchema.parse({ savedOnly: true, raceOnly: true }))).routes.length, 0);
      const currentBeforeWithdrawal = (await findRoutes("caller", findSchema.parse({ raceOnly: true }))).routes.find(row => row.id === manifest.courseId);
      assert.equal(currentBeforeWithdrawal?.race.revisionId, newer.id);
      assert.equal(currentBeforeWithdrawal?.isSaved, true);
      const detailBeforeWithdrawal = await (await request(`/race-courses/${manifest.courseId}`)).json();
      assert.equal(detailBeforeWithdrawal.race.revisionId, newer.id);
      assert.equal(detailBeforeWithdrawal.isSaved, true);

      await transitionRevision(revision.id, "withdraw");
      const currentAfterWithdrawal = (await findRoutes("caller", findSchema.parse({ raceOnly: true }))).routes.find(row => row.id === manifest.courseId);
      assert.equal(currentAfterWithdrawal?.race.revisionId, newer.id);
      assert.equal(currentAfterWithdrawal?.isSaved, false);
      const currentDetailResponse = await request(`/race-courses/${manifest.courseId}`);
      assert.equal(currentDetailResponse.status, 200);
      const detailAfterWithdrawal = await currentDetailResponse.json();
      assert.equal(detailAfterWithdrawal.race.revisionId, newer.id);
      assert.equal(detailAfterWithdrawal.isSaved, false);

      assert.equal((await findRoutes("caller", findSchema.parse({ savedOnly: true, raceOnly: true }))).routes.length, 0);
      assert.equal((await request(`/race-courses/${manifest.courseId}?revisionId=${revision.id}`)).status, 404);
      await withdrawCourse(manifest.courseId); assert.equal((await request(`/race-courses/${manifest.courseId}`)).status, 404);
      assert.equal((await request(`/race-courses/${manifest.courseId}/bookmark`, "DELETE")).status, 200);
    });
  } finally { await prisma?.$disconnect(); await pg.stop(); await rm(dir, { recursive: true, force: true }); if (oldUrl === undefined) delete process.env.DATABASE_URL; else process.env.DATABASE_URL = oldUrl; }
});

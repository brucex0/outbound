import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, readFile, writeFile, readdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { createServer } from "node:net";
import EmbeddedPostgres from "embedded-postgres";
import { Hono } from "hono";
import type { AppEnv, AuthContext } from "../types/hono.js";
import { LocalCatalogObjectStorage, type ObjectReference } from "./raceCatalog/objectStorage.js";
import type { StoredDocument } from "./raceCatalog/store.js";
async function freePort(): Promise<number> { return new Promise(resolve => { const server = createServer(); server.listen(0, "127.0.0.1", () => { const port = (server.address() as { port: number }).port; server.close(() => resolve(port)); }); }); }
test("route finder HTTP, reusable revisions, private objects and year lifecycle against isolated real Postgres", { timeout: 120000 }, async t => {
  const dir = await mkdtemp(join(tmpdir(), "plainstride-race-test-")), port = await freePort(), objectDir = join(dir, "objects");
  const pg = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "postgres", password: "fixture-only", port, persistent: false, onLog: () => {}, onError: () => {} });
  class CountingStorage extends LocalCatalogObjectStorage { reads = 0; override async read(reference: ObjectReference) { this.reads++; return super.read(reference); } }
  const storage = new CountingStorage(objectDir);
  let prisma: ReturnType<typeof import("./prisma.js")["getPrismaClient"]> | undefined;
  const oldUrl = process.env.DATABASE_URL;
  try {
    await pg.initialise(); await pg.start(); await pg.createDatabase("catalog_test");
    process.env.DATABASE_URL = `postgresql://postgres:fixture-only@localhost:${port}/catalog_test`;
    execFileSync("node_modules/.bin/prisma", ["db", "push", "--skip-generate"], { env: process.env, stdio: "pipe" });
    prisma = (await import("./prisma.js")).getPrismaClient();
    const { prepareDocument, courseYearId, associationId } = await import("./raceCatalog/domain.js");
    const { collectDocument, transitionRevision, associateYear, transitionYearAssociation, withdrawCourse, withdrawYear } = await import("./raceCatalog/store.js");
    const { findRoutes, findSchema } = await import("./routeFinder.js");
    const { createRouteFinderRouter } = await import("../routes/routeFinder.js");
    await prisma.user.createMany({ data: ["caller", "other"].map(id => ({ id, username: id, displayName: id, calendarTimeZone: "UTC" })) });
    let caller: string | null = "caller";
    const app = new Hono<AppEnv>(); app.use("*", async (c, next) => { c.set("auth", caller ? { internalUserId: caller } as AuthContext : null); await next(); }); app.route("/v1/routes", createRouteFinderRouter(() => storage));
    const request = (path: string, method = "GET", body?: unknown) => app.request(`/v1/routes${path}`, { method, headers: { "Content-Type": "application/json" }, ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
    const fixture = JSON.parse(await readFile("fixtures/race-catalog/synthetic.json", "utf8"));
    const manifest = { ...fixture, synthetic: false, start: { latitude: 49, longitude: -123 } };
    const evidence = (year: number, verified = true) => ({ url: `https://example.invalid/${year}/course`, observedAt: "2026-12-01T00:00:00Z", editionYear: year, verified, note: "Synthetic evidence used only in isolated test" });
    const publishRevision = async (id: string) => { for (const action of ["validate", "stage", "publish"] as const) await transitionRevision(id, action, storage); };
    const publishAssociation = async (id: string) => { for (const action of ["validate", "stage", "publish"] as const) await transitionYearAssociation(id, action); };
    const mapYear = async (courseId: string, revisionId: string, year: number) => { const association = await associateYear({ courseId, revisionId, year, evidence: evidence(year) }); await publishAssociation(association.id); return association; };
    const revision = await collectDocument(prepareDocument(manifest));
    const year2026 = courseYearId(manifest.courseId, 2026), year2025 = courseYearId(manifest.courseId, 2025);
    assert.equal((await collectDocument(prepareDocument(manifest))).id, revision.id);
    await assert.rejects(() => collectDocument(prepareDocument({ ...manifest, distanceCategory: "marathon" })), /identity_mismatch/);
    assert.equal((await request(`/race-courses/${year2026}?revisionId=${revision.id}`)).status, 404);
    await assert.rejects(() => transitionRevision(revision.id, "publish"));
    await publishRevision(revision.id);
    const mapping2026 = await mapYear(manifest.courseId, revision.id, 2026);
    const mapping2025 = await mapYear(manifest.courseId, revision.id, 2025);
    await t.test("same immutable revision serves two evidenced years, pending mappings cannot expose it", async () => {
      assert.equal(await prisma!.raceCourseRevision.count(), 1);
      assert.equal((await collectDocument(prepareDocument(manifest))).id, revision.id);
      const pending = await associateYear({ courseId: manifest.courseId, revisionId: revision.id, year: 2024, evidence: evidence(2024, false) });
      await transitionYearAssociation(pending.id, "validate"); await transitionYearAssociation(pending.id, "stage");
      await assert.rejects(() => transitionYearAssociation(pending.id, "publish"), /edition_evidence/);
      assert.equal((await request(`/race-courses/${pending.yearId}?revisionId=${revision.id}`)).status, 404);
      assert.equal((await request(`/race-courses/${pending.yearId}/bookmark`, "PUT", { revisionId: revision.id })).status, 404);
      for (const year of [2025, 2026]) {
        const results = (await findRoutes("caller", findSchema.parse({ q: `Van City ${year} half marathon` }))).routes;
        assert.equal(results.length, 1); assert.equal(results[0].id, courseYearId(manifest.courseId, year)); assert.equal(results[0].race.revisionId, revision.id);
      }
      assert.equal((await findRoutes("caller", findSchema.parse({ q: "2024" }))).routes.length, 0);
    });
    await t.test("auth, validation, no-store and link-only detail require no storage", async () => {
      caller = null; assert.equal((await request("/find", "POST", {})).status, 401); caller = "caller";
      assert.equal((await request("/find", "POST", { near: { latitude: 91, longitude: 0, radiusKm: 2 } })).status, 400);
      const before = storage.reads, response = await request(`/race-courses/${year2026}`); assert.equal(response.headers.get("Cache-Control"), "private, no-store");
      const detail = await response.json(); assert.equal(detail.race.hasGeometry, false); assert.equal(detail.points, undefined); assert.equal(storage.reads, before);
    });
    await t.test("global aliases and exact distance filters precede stable pagination", async () => {
      for (const distanceCategory of ["marathon", "half_marathon"]) {
        const doc = prepareDocument({ ...manifest, courseId: `half-moon-bay-${distanceCategory}`, name: `Coastal ${distanceCategory}`, city: "Half Moon Bay", aliases: [], distanceCategory });
        const row = await collectDocument(doc); await publishRevision(row.id); await mapYear(doc.courseId, row.id, 2026);
      }
      const find = async (q: string) => (await findRoutes("caller", findSchema.parse({ q }))).routes;
      assert.equal((await find("Half Moon Bay")).length, 2);
      assert.deepEqual((await find("Half Moon Bay marathon")).map(row => row.race.distanceCategory), ["marathon"]);
      assert.deepEqual((await find("Half Moon Bay 21.1km")).map(row => row.race.distanceCategory), ["half_marathon"]);
      assert.equal((await find("温哥华 2026 13.1 miles")).length, 1);
      const page = await findRoutes("caller", findSchema.parse({ q: "21.1km", limit: 1 })); assert.ok(page.nextCursor);
      await assert.rejects(() => findRoutes("caller", findSchema.parse({ q: "21 1km", limit: 1, cursor: page.nextCursor })), /invalid_cursor/);
    });
    await t.test("community visibility, aliases, stable paging and bound cursors remain unchanged", async () => {
      for (const [id, ownerId, visibility] of [["public", "other", "public"], ["private-own", "caller", "private"], ["private-other", "other", "private"]]) {
        const activity = await prisma!.activity.create({ data: { userId: ownerId, type: "running", startedAt: new Date() } });
        await prisma!.route.create({ data: { id, ownerId, visibility, sourceActivityId: activity.id, name: "SÃO-Paulo Route", activityType: "running", geometry: { type: "LineString", coordinates: [[0,0],[1,1]] }, distanceM: 1000, startLatitude: 0, startLongitude: 179.9, minLatitude: 0, maxLatitude: 1, minLongitude: 0, maxLongitude: 1 } });
      }
      await prisma!.routeBookmark.create({ data: { routeId: "private-other", userId: "caller" } });
      const community = (await findRoutes("caller", findSchema.parse({}))).routes.filter(row => row.source === "community");
      assert.equal(community.find(row => row.id === "private-own")?.isSaved, true); assert.equal(community.find(row => row.id === "public")?.isSaved, false);
      const seen: string[] = []; let cursor: string | null = null;
      do { const page = await findRoutes("caller", findSchema.parse({ limit: 1, ...(cursor ? { cursor } : {}) })); seen.push(...page.routes.map(r => r.id)); cursor = page.nextCursor; } while (cursor);
      assert.equal(new Set(seen).size, seen.length); assert.equal(seen.includes("private-other"), false); assert.equal(seen.includes(year2025), true); assert.equal(seen.includes(year2026), true);
      assert.equal((await findRoutes("caller", findSchema.parse({ q: "sao paulo" }))).routes.length, 2);
      const first = await findRoutes("caller", findSchema.parse({ limit: 1 })); assert.ok(first.nextCursor);
      for (const input of [{ limit: 1, cursor: first.nextCursor + "x" }, { limit: 1, cursor: first.nextCursor, raceOnly: true }]) await assert.rejects(() => findRoutes("caller", findSchema.parse(input)), /invalid_cursor/);
      await assert.rejects(() => findRoutes("other", findSchema.parse({ limit: 1, cursor: first.nextCursor })), /invalid_cursor/);
      assert.equal((await findRoutes("caller", findSchema.parse({ near: { latitude: 0, longitude: -179.9, radiusKm: 30 } }))).routes.length, 2);
      assert.equal((await findRoutes("caller", findSchema.parse({ near: { latitude: 90, longitude: 180, radiusKm: 10 } }))).routes.length, 0);
      // A year associated after page one must not leak into that pagination snapshot.
      const snapshot = await findRoutes("caller", findSchema.parse({ raceOnly: true, limit: 1 }));
      const added = await mapYear(manifest.courseId, revision.id, 2023); let next = snapshot.nextCursor; const snapshotIds = snapshot.routes.map(row => row.id);
      while (next) { const page = await findRoutes("caller", findSchema.parse({ raceOnly: true, limit: 1, cursor: next })); snapshotIds.push(...page.routes.map(row => row.id)); next = page.nextCursor; }
      assert.equal(snapshotIds.includes(added.yearId), false);
    });
    await t.test("objects roundtrip, originals persist, geometry deduplicates, DB contains only small refs and finder reads none", async () => {
      const original = Buffer.from('{"type":"LineString","coordinates":[[-123,49,10],[-123.1,49.1],[-123,49,10],[-123.1,49.1],[-123,49,10]]}');
      const doc = prepareDocument({ ...manifest, courseId: "geometry", format: "geojson", geometryVerified: true, direction: "source_race_order", rights: { status: "permitted", url: "https://example.invalid/license", note: "Invented test permission only" } }, original);
      const row = await collectDocument(doc, original, storage); assert.equal((await collectDocument(doc, original, storage)).id, row.id);
      await publishRevision(row.id); const association = await mapYear(doc.courseId, row.id, 2026);
      const detail = await (await request(`/race-courses/${association.yearId}`)).json(); assert.deepEqual(detail.points, doc.points); assert.equal(detail.race.hasGeometry, true);
      assert.equal(JSON.stringify(detail).includes("sha256"), false); assert.equal(JSON.stringify(detail).includes("originals/"), false);
      const stored = row.document as unknown as StoredDocument;
      assert.equal("points" in stored, false); assert.equal("artifactHash" in stored, false); assert.equal("year" in stored, false);
      assert.deepEqual(await storage.read(stored.original!), original);
      const alternateOriginal = Buffer.from(original.toString() + "\n");
      await assert.rejects(async () => collectDocument(doc, undefined, storage)); // A manifest cannot smuggle prepared geometry without its original.
      const { points: _points, artifactHash: _hash, ...input } = doc;
      const other = await collectDocument(prepareDocument({ ...input, name: "Revised provenance" }, alternateOriginal), alternateOriginal, storage);
      assert.notEqual(other.id, row.id); assert.deepEqual((other.document as unknown as StoredDocument).geometry, stored.geometry);
      assert.equal((await readdir(join(objectDir, "geometry/sha256"))).length, 1); assert.equal((await readdir(join(objectDir, "originals/sha256"))).length, 2);
      const before = storage.reads; await findRoutes("caller", findSchema.parse({})); assert.equal(storage.reads, before);
      await writeFile(join(objectDir, stored.geometry!.key), Buffer.alloc(stored.geometry!.bytes));
      assert.equal((await request(`/race-courses/${association.yearId}`)).status, 503);
      await rm(join(objectDir, stored.geometry!.key)); assert.equal((await request(`/race-courses/${association.yearId}`)).status, 503);
      await assert.rejects(() => transitionRevision(other.id, "validate", storage));
      // Repair only the isolated fixture object, then remove original: validation must still fail.
      const { encodeGeometry } = await import("./raceCatalog/geometry.js"); const encoded = encodeGeometry(doc.points!); await storage.put(encoded.reference, encoded.bytes);
      const otherStored = other.document as unknown as StoredDocument; await rm(join(objectDir, otherStored.original!.key));
      await assert.rejects(() => transitionRevision(other.id, "validate", storage));
      const synthetic = await collectDocument(prepareDocument({ ...fixture, courseId: "synthetic-only" }));
      await transitionRevision(synthetic.id, "validate"); await transitionRevision(synthetic.id, "stage"); await assert.rejects(() => transitionRevision(synthetic.id, "publish"), /synthetic/);
    });
    await t.test("year-scoped saves retain historical revisions, and year/revision/course withdrawals revoke correct pins", async () => {
      assert.equal((await request(`/race-courses/${year2026}/bookmark`, "PUT", { revisionId: revision.id })).status, 200);
      assert.equal((await request(`/race-courses/${year2026}/bookmark`, "PUT", { revisionId: revision.id })).status, 200);
      assert.equal((await (await request(`/race-courses/${year2025}`)).json()).isSaved, false);
      const newer = await collectDocument(prepareDocument({ ...manifest, name: "Revised course" })); await publishRevision(newer.id);
      // Revision published for another year cannot be acquired under 2026.
      await mapYear(manifest.courseId, newer.id, 2022);
      assert.equal((await request(`/race-courses/${year2026}?revisionId=${newer.id}`)).status, 404);
      assert.equal((await request(`/race-courses/${year2026}/bookmark`, "PUT", { revisionId: newer.id })).status, 404);
      await mapYear(manifest.courseId, newer.id, 2026);
      const saved = await findRoutes("caller", findSchema.parse({ savedOnly: true, raceOnly: true })); assert.equal(saved.routes[0].race.revisionId, revision.id); assert.equal(saved.routes[0].race.year, 2026);
      assert.equal((await findRoutes("other", findSchema.parse({ savedOnly: true, raceOnly: true }))).routes.length, 0);
      assert.equal((await (await request(`/race-courses/${year2026}`)).json()).isSaved, true);
      assert.equal((await (await request(`/race-courses/${year2026}?revisionId=${revision.id}`)).json()).race.revisionId, revision.id);
      await transitionYearAssociation(mapping2025.id, "withdraw");
      assert.equal((await request(`/race-courses/${year2025}?revisionId=${revision.id}`)).status, 404);
      assert.equal((await request(`/race-courses/${year2026}?revisionId=${revision.id}`)).status, 200);
      await transitionRevision(revision.id, "withdraw");
      assert.equal((await request(`/race-courses/${year2026}?revisionId=${revision.id}`)).status, 404);
      const current = await (await request(`/race-courses/${year2026}`)).json(); assert.equal(current.race.revisionId, newer.id); assert.equal(current.isSaved, false);
      assert.equal((await findRoutes("caller", findSchema.parse({ savedOnly: true, raceOnly: true }))).routes.length, 0);
      assert.equal((await request(`/race-courses/${year2026}/bookmark`, "PUT", { revisionId: newer.id })).status, 200);
      await withdrawYear(year2026);
      assert.equal((await request(`/race-courses/${year2026}`)).status, 404);
      assert.equal((await request(`/race-courses/${courseYearId(manifest.courseId, 2022)}`)).status, 200);
      await withdrawCourse(manifest.courseId); assert.equal((await request(`/race-courses/${courseYearId(manifest.courseId, 2022)}`)).status, 404);
      assert.equal((await request(`/race-courses/${year2026}/bookmark`, "DELETE")).status, 200);
      await assert.rejects(() => transitionYearAssociation(mapping2026.id, "publish"), /invalid_catalog/);
    });
    await t.test("year tokens filter association year even when revision names/aliases contain another year", async () => {
      const doc = prepareDocument({ ...manifest, courseId: "year-bearing-name", name: "Yearmark 2025 Half Marathon", aliases: ["Legacy 2024"] });
      const row = await collectDocument(doc); await publishRevision(row.id); await mapYear(doc.courseId, row.id, 2025); await mapYear(doc.courseId, row.id, 2026);
      for (const year of [2025, 2026]) {
        const results = (await findRoutes("caller", findSchema.parse({ q: `Yearmark ${year}` }))).routes;
        assert.equal(results.length, 1); assert.equal(results[0].race.year, year);
      }
      assert.equal((await findRoutes("caller", findSchema.parse({ q: "Yearmark 2024" }))).routes.length, 0);
    });
    await t.test("repeated same-revision bookmark preserves its valid exact association and replaces only revoked pins", async () => {
      const doc = prepareDocument({ ...manifest, courseId: "association-pin", name: "Association Pin Test" }), row = await collectDocument(doc); await publishRevision(row.id);
      const candidates = Array.from({ length: 16 }, (_, index) => ({ courseId: doc.courseId, revisionId: row.id, year: 2026,
        evidence: { ...evidence(2026), note: `Distinct synthetic applicability evidence ${index}` } }));
      candidates.sort((a, b) => associationId(a) < associationId(b) ? -1 : 1);
      const original = await associateYear(candidates.at(-1)!); await publishAssociation(original.id);
      const save = () => request(`/race-courses/${original.yearId}/bookmark`, "PUT", { revisionId: row.id });
      assert.equal((await save()).status, 200);
      const newer = await associateYear(candidates[0]); await publishAssociation(newer.id);
      assert.ok(newer.id < original.id);
      assert.equal((await save()).status, 200);
      const pin = () => prisma!.raceCourseBookmark.findUniqueOrThrow({ where: { userId_yearId: { userId: "caller", yearId: original.yearId } } });
      assert.equal((await pin()).associationId, original.id);
      await transitionYearAssociation(original.id, "withdraw");
      const saved = () => findRoutes("caller", findSchema.parse({ q: "Association Pin Test", raceOnly: true, savedOnly: true }));
      assert.equal((await saved()).routes.length, 0);
      assert.equal((await (await request(`/race-courses/${original.yearId}`)).json()).isSaved, false);
      assert.equal((await save()).status, 200);
      assert.equal((await pin()).associationId, newer.id);
      assert.equal((await saved()).routes.length, 1);
      await transitionYearAssociation(newer.id, "withdraw");
      assert.equal((await saved()).routes.length, 0); assert.equal((await save()).status, 404);
    });
    await t.test("concurrent bookmark/withdraw serializes and revision revocation covers every mapped year", async () => {
      const doc = prepareDocument({ ...manifest, courseId: "concurrent-event" }), row = await collectDocument(doc); await publishRevision(row.id);
      const first = await mapYear(doc.courseId, row.id, 2025), second = await mapYear(doc.courseId, row.id, 2026);
      await request(`/race-courses/${first.yearId}/bookmark`, "PUT", { revisionId: row.id });
      const [save] = await Promise.all([request(`/race-courses/${second.yearId}/bookmark`, "PUT", { revisionId: row.id }), transitionRevision(row.id, "withdraw")]);
      assert.ok([200, 404].includes(save.status));
      for (const year of [first, second]) {
        assert.equal((await request(`/race-courses/${year.yearId}?revisionId=${row.id}`)).status, 404);
        assert.equal((await request(`/race-courses/${year.yearId}/bookmark`, "PUT", { revisionId: row.id })).status, 404);
      }
      assert.equal((await findRoutes("caller", findSchema.parse({ savedOnly: true, raceOnly: true, q: "concurrent" }))).routes.length, 0);
    });
    await t.test("explicit race-only schema replacement preserves community routes and accounts", async () => {
      execFileSync("node_modules/.bin/prisma", ["db", "execute", "--schema", "prisma/schema.prisma", "--file", "prisma/migrations/20261218010000_course_revision_objects/migration.sql"], { env: process.env, stdio: "pipe" });
      assert.equal(await prisma!.raceCourse.count(), 0); assert.equal(await prisma!.raceCourseBookmark.count(), 0);
      assert.equal(await prisma!.user.count(), 2); assert.equal(await prisma!.route.count(), 3); assert.equal(await prisma!.routeBookmark.count(), 1);
    });
  } finally { await prisma?.$disconnect(); await pg.stop(); await rm(dir, { recursive: true, force: true }); if (oldUrl === undefined) delete process.env.DATABASE_URL; else process.env.DATABASE_URL = oldUrl; }
});

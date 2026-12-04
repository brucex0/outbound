import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { RouteGenerationCancelled } from "../dist/routePlanning/domain.js";
import { findPublicRoutes } from "../dist/routePlanning/publicRoutes.js";

test("catalog imports full trails, orients nearby starts, deduplicates and respects coverage", async t => {
  const root = await mkdtemp(join(tmpdir(), "public-route-catalog-test-"));
  const previous = process.env.PUBLIC_ROUTE_CATALOG_DIR;
  t.after(async () => {
    if (previous === undefined) delete process.env.PUBLIC_ROUTE_CATALOG_DIR;
    else process.env.PUBLIC_ROUTE_CATALOG_DIR = previous;
    await rm(root, { recursive: true, force: true });
  });
  const region = join(root, "osm.json");
  const catalog = join(root, "catalog");
  const coordinates = [[47, -122], [47, -121.99], [47, -121.98], [47.01, -121.99],
    [47.02, -121.99], [47.02, -121.98], [47.02, -121.97], [47.03, -121.99], [47.03, -121.98], [47.03, -121.97],
    [47.04, -121.99], [47.04, -121.98], [47.04, -121.97], [47, -121.979], [47, -121.978], [47, -121.977],
    [48, -123], [48, -122.99], [48, -122.98], [48.01, -123], [48.01, -122.99], [48.01, -122.98]];
  const nodes = coordinates.map(([lat, lon], index) => ({ type: "node", id: index + 1, lat, lon }));
  const way = (id, nodes, tags = { highway: "path" }) => ({ type: "way", id, nodes, tags });
  const relation = (id, name, ...ways) => ({ type: "relation", id,
    tags: { type: "route", route: "foot", ...(name ? { name } : {}) },
    members: ways.map(ref => ({ type: "way", ref, role: "" })),
  });
  await writeFile(region, JSON.stringify({ schemaVersion: 1, dataVersion: "synthetic", bounds: [-124, 46, -121, 49], elements: [
    ...nodes, way(10, [1, 2, 3]), way(11, [1, 2, 4, 1]), way(12, [1, 2, 3], { highway: "path", access: "private" }),
    relation(100, "Open Trail", 10), relation(101, "Closed Loop", 11), relation(102, "Private", 12),
    relation(103, "Missing Way", 10, 999), relation(104, null, 10),
    way(13, [5, 6, 7]), way(14, [8, 9, 10]), way(15, [11, 12, 13]), way(16, [14, 15, 16]),
    relation(105, "Disconnected Trail", 13, 14, 15, 16),
    way(17, [17, 18, 19]), way(18, [20, 21, 22]), relation(106, "Sections Only", 17, 18),
  ] }));
  execFileSync(process.execPath, ["scripts/build-public-route-catalog.mjs", catalog, region, region]);
  process.env.PUBLIC_ROUTE_CATALOG_DIR = catalog;
  const rawRoutes = JSON.parse(await readFile(join(catalog, "region-0.json"), "utf8"));
  const importedSections = rawRoutes.filter(trail => trail.section);
  assert.ok(importedSections.length >= 6, "import keeps disconnected section geometry");
  assert.ok(importedSections.some(trail => trail.name === "Sections Only" && trail.distanceM > 500));

  const start = { latitude: 47, longitude: -121.98 };
  const nearby = await findPublicRoutes(start);
  assert.equal(nearby.coverage, "available");
  assert.deepEqual(nearby.trails.map(trail => trail.name), ["Open Trail", "Closed Loop"]);
  assert.ok(nearby.trails.every(trail => !trail.section));
  assert.deepEqual(nearby.trails[0].start, start);
  assert.deepEqual(nearby.trails[0].points.at(-1), { latitude: 47, longitude: -122 });
  assert.match(nearby.trails[0].attribution, /OpenStreetMap/);
  const loopStart = { latitude: 47.01, longitude: -121.99 };
  const loop = (await findPublicRoutes(loopStart)).trails.find(trail => trail.name === "Closed Loop");
  assert.deepEqual(loop.points[0], loopStart);
  assert.deepEqual(loop.points.at(-1), loopStart);
  assert.equal(loop.points.length, 4);
  assert.deepEqual(await findPublicRoutes({ latitude: 48, longitude: -123 }), { trails: [], coverage: "available" });
  assert.deepEqual(await findPublicRoutes({ latitude: 40, longitude: -100 }), { trails: [], coverage: "unavailable" });
  await assert.rejects(findPublicRoutes(start, AbortSignal.abort()), RouteGenerationCancelled);

  delete process.env.PUBLIC_ROUTE_CATALOG_DIR;
  assert.deepEqual(await findPublicRoutes(start), { trails: [], coverage: "unavailable" });
});

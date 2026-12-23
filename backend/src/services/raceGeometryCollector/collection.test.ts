import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { runGeometryCollection, writePrivateJSON } from "./collection.js";
import { parseCollectionManifest } from "./manifest.js";
import { buildCoverageReport } from "./report.js";

const points = Array.from({ length: 21 }, (_, i) => [-122, Number((47 + i / 100).toFixed(2))]);
const geoJSON = (coordinates = points) => JSON.stringify({ type: "LineString", coordinates });
const gpx = `<gpx><trk><trkseg>${points.map(([lon, lat]) => `<trkpt lat="${lat}" lon="${lon}"><ele>42</ele></trkpt>`).join("")}</trkseg></trk></gpx>`;
const kmlLine = `<LineString><coordinates>${points.map(point => point.join(",")).join(" ")}</coordinates></LineString>`;
const kml = `<kml><Document><Placemark><Point><coordinates>-122,47</coordinates></Point></Placemark><Placemark>${kmlLine}</Placemark></Document></kml>`;
const base = { courseId: "synthetic-half-marathon", name: "Synthetic race", country: "US", region: "WA",
  year: 2024, distance: "half_marathon", evidenceUrl: "https://example.test/course" };

function manifest(...courses: unknown[]) {
  return parseCollectionManifest({ version: 1, courses });
}

async function setup(t: TestContext) {
  const directory = await mkdtemp(join(tmpdir(), "race-geometry-test-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  return { manifestDir: directory, outputDir: join(directory, "outputs"), delayMs: 0, limit: 10 };
}

test("collects catalog GPX, KML and GeoJSON in source order and separates maps and listings", async t => {
  const options = await setup(t);
  await Promise.all([
    writeFile(join(options.manifestDir, "course.gpx"), gpx),
    writeFile(join(options.manifestDir, "course.kml"), kml),
    writeFile(join(options.manifestDir, "course.json"), geoJSON([...points].reverse())),
  ]);
  const directionEvidence = { note: "Synthetic fixture anchors", start: { latitude: 47, longitude: -122 },
    finish: { latitude: 47.2, longitude: -122 } };
  const courses = manifest(
    { ...base, localPath: "course.gpx", format: "gpx", directionEvidence, yearEvidenceVerified: true },
    { ...base, year: 2025, localPath: "course.kml", format: "kml" },
    { ...base, year: 2026, localPath: "course.json", format: "geojson", directionEvidence },
    { ...base, year: 2027, mapUrl: "https://example.test/official-course-map" },
    { ...base, courseId: "synthetic-ca-marathon", country: "CA", region: "ON", distance: "marathon" },
  );
  const report = buildCoverageReport(await runGeometryCollection({ ...options, courses }));
  assert.deepEqual(report.entries.map(entry => entry.status), ["collected", "collected", "collected", "map_only", "evidence_only"]);
  assert.equal(report.totals.uniqueGeometries, 2);
  assert.equal(report.totals.duplicateGeometryRows, 1);
  assert.equal(report.totals.coursesWithGeometry, 1);
  assert.equal(report.totals.forwardAnchorMatches, 1);
  assert.equal(report.totals.operatorVerifiedYearsWithGeometry, 1);
  assert.equal(report.target.remaining, 9998);
  assert.equal(report.target.remainingFullMarathon, 10000);
  assert.equal(report.redistributionRights, "pending");
  assert.equal(report.byCountryAndDistance.find(group => group.country === "CA" && group.distance === "marathon")?.evidenceOnly, 1);
  const [first, second, third] = report.entries;
  assert(first.status === "collected" && second.status === "collected" && third.status === "collected");
  assert.equal(first.inspection.geometryHash, second.inspection.geometryHash);
  assert.notEqual(first.inspection.geometryHash, third.inspection.geometryHash);
  assert.equal(first.inspection.start.altitude, 42);
  assert.equal(first.inspection.direction.status, "anchors_match");
  assert.equal(third.inspection.direction.status, "anchors_reversed");
  assert.equal(third.inspection.start.latitude, 47.2);
  assert.equal(third.inspection.finish.latitude, 47);
  const archivePath = join(options.outputDir, first.original.key);
  assert.equal(await readFile(archivePath, "utf8"), gpx);
  assert.equal((await stat(archivePath)).mode & 0o777, 0o600);
  const reportPath = join(options.outputDir, "latest-geometry-report.json");
  await writePrivateJSON(reportPath, report, true);
  assert.equal((await stat(reportPath)).mode & 0o777, 0o600);
});

test("retries failures, resumes acquired sources and lets unattempted rows advance first", async t => {
  const options = await setup(t);
  const courses = manifest(
    { ...base, format: "geojson", geometryUrl: "https://example.test/first" },
    { ...base, year: 2025, format: "geojson", geometryUrl: "https://example.test/second" },
  );
  const requests: string[] = [];
  let firstResponse = 302;
  const fetcher: typeof fetch = async (input, init) => {
    assert.equal(init?.redirect, "manual");
    assert(init.signal);
    const url = String(input);
    requests.push(url);
    return new Response(geoJSON(), { status: url.endsWith("first") ? firstResponse : 200 });
  };
  const bounded = { ...options, limit: 1, courses, fetcher };
  const first = buildCoverageReport(await runGeometryCollection(bounded));
  assert.deepEqual(first.entries.map(entry => entry.status), ["failed", "deferred"]);
  assert.deepEqual(first.totals.failures, [{ category: "source_redirect", httpStatus: 302, count: 1 }]);
  const next = await runGeometryCollection(bounded);
  assert.deepEqual(next.entries.map(entry => entry.status), ["failed", "collected"]);
  firstResponse = 200;
  const retry = await runGeometryCollection(bounded);
  assert.equal(retry.resumed, 1);
  assert.deepEqual(retry.entries.map(entry => entry.status), ["collected", "collected"]);
  const completed = await runGeometryCollection(bounded);
  assert.equal(completed.attempted, 0);
  assert.equal(completed.resumed, 2);
  assert.deepEqual(requests, ["https://example.test/first", "https://example.test/second", "https://example.test/first"]);
});

test("revalidates changed local data and preserves rejected originals for review", async t => {
  const options = await setup(t);
  const coursePath = join(options.manifestDir, "course.json");
  const courses = manifest(
    { ...base, localPath: "course.json", format: "geojson", mapUrl: "https://example.test/map" },
    { ...base, year: 2025, localPath: "disconnected.kml", format: "kml" },
  );
  await writeFile(coursePath, geoJSON());
  await writeFile(join(options.manifestDir, "disconnected.kml"), `<kml><Placemark>${kmlLine}${kmlLine}</Placemark></kml>`);
  const first = await runGeometryCollection({ ...options, courses });
  assert.deepEqual(first.entries.map(entry => entry.status), ["collected", "failed"]);
  await writeFile(coursePath, geoJSON(points.slice(0, 3)));
  const report = buildCoverageReport(await runGeometryCollection({ ...options, courses }));
  assert.equal(report.resumed, 0);
  assert.equal(report.totals.uniqueGeometries, 0);
  assert.equal(report.totals.failedWithMap, 1);
  assert.deepEqual(report.totals.failures.map(failure => failure.category), ["distance_implausible", "single_linestring_required"]);
  const short = report.entries[0];
  assert(short.status === "failed" && short.original);
  assert.equal(await readFile(join(options.outputDir, short.original.key), "utf8"), geoJSON(points.slice(0, 3)));
});

test("rejects mixed sources, out-of-scope regions and duplicate course editions", () => {
  assert.throws(() => manifest({ ...base, region: "BC" }), /manifest_invalid_courses.0.region/);
  assert.throws(() => manifest({ ...base, localPath: "course.gpx", geometryUrl: "https://example.test/course.gpx", format: "gpx" }), /manifest_invalid_courses.0.format/);
  assert.throws(() => manifest({ ...base, geometryUrl: "https://runner:secret@example.test/course", format: "gpx" }), /manifest_invalid_courses.0.geometryUrl/);
  assert.throws(() => manifest(base, base), /manifest_duplicate_course_year/);
});

import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { prepareDocument, assertPublishable, revisionId, parseArtifact, searchTerms, normalizeSearch, raceSearch, prepareYearAssociation } from "./domain.js";
import { certificationExport, calendarInventory } from "./inventory.js";
const fixture = JSON.parse(readFileSync("fixtures/race-catalog/synthetic.json", "utf8"));
test("catalog acquisition preserves race order, altitude and hashes across formats", () => {
  const formats = {
    gpx: '<gpx><trk><trkseg><trkpt lat="49" lon="-123"><ele>10</ele></trkpt><trkpt lat="49.1" lon="-123.1"><ele>20</ele></trkpt></trkseg></trk></gpx>',
    kml: '<kml><Document><Placemark><LineString><coordinates>-123,49,10 -123.1,49.1,20</coordinates></LineString></Placemark></Document></kml>',
    geojson: JSON.stringify({ type: "LineString", coordinates: [[-123,49,10],[-123.1,49.1,20]] }),
  };
  for (const [format, input] of Object.entries(formats)) {
    const document = prepareDocument({ ...fixture, format }, Buffer.from(input));
    assert.deepEqual(document.points, [{ latitude: 49, longitude: -123, altitude: 10 }, { latitude: 49.1, longitude: -123.1, altitude: 20 }]);
    assert.equal(document.artifactHash?.length, 64);
    assert.equal(revisionId(document), revisionId(Object.fromEntries(Object.entries(document).reverse()) as typeof document));
  }
});
test("validation rejects ambiguous, malformed and blank geometry", () => {
  for (const xml of ['<gpx><rte><rtept lat="" lon="1"/><rtept lat="1" lon="2"/></rte></gpx>', '<!DOCTYPE x><gpx/>', '<gpx><trk><trkseg/><trkseg/></trk></gpx>']) assert.throws(() => parseArtifact("gpx", Buffer.from(xml)));
  assert.throws(() => parseArtifact("kml", Buffer.from('<kml><LineString><coordinates>,1 1,2</coordinates></LineString></kml>')));
  assert.throws(() => parseArtifact("geojson", Buffer.from('{"type":"LineString","coordinates":[[1,91],[2,3]]}')));
  assert.throws(() => prepareYearAssociation({ courseId: fixture.courseId, revisionId: "race_rev_" + "a".repeat(64), year: 2026, evidence: { url: fixture.sourceUrl, observedAt: "2026-12-01T00:00:00Z", editionYear: 2025, verified: true, note: "wrong year" } }));
});
test("publication gates keep synthetic, unverified and unlicensed geometry private", () => {
  assert.throws(() => assertPublishable(prepareDocument(fixture)), /synthetic/);
  const doc = prepareDocument({ ...fixture, synthetic: false }); assert.doesNotThrow(() => assertPublishable(doc));
  doc.points = [{ latitude: 49, longitude: -123 }, { latitude: 49.1, longitude: -123.1 }]; assert.throws(() => assertPublishable(doc), /rights/);
  doc.geometryVerified = true; doc.direction = "source_race_order"; doc.rights.status = "permitted"; doc.rights.url = "https://example.invalid/license"; assert.doesNotThrow(() => assertPublishable(doc));
});
test("inventory adapters require human review and retain no inferred geometry rights", () => {
  const rows = certificationExport([{ certificationId: "A1", name: "Example", city: "Vancouver", year: 2026, distanceCategory: "marathon", sourceUrl: "https://example.invalid/cert" }], "2026-12-01T00:00:00Z");
  assert.equal(rows[0].manifest.rights.status, "pending"); assert.equal(rows[0].evidence.verified, false);
  assert.equal(calendarInventory("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:abc\nSUMMARY:Example Half Marathon\nLOCATION:Vancouver\nDTSTART:20260501\nEND:VEVENT\nEND:VCALENDAR", "https://example.invalid/calendar", "2026-12-01T00:00:00Z")[0].manifest.distanceCategory, "half_marathon");
  assert.deepEqual(searchTerms("Vancouver 2026 21.1km"), ["vancouver", "2026", "half", "marathon"]);
  assert.equal(normalizeSearch("SÃO PAULO"), "sao paulo");
});

test("distance phrases preserve half in ordinary city/name tokens", () => {
  assert.deepEqual(raceSearch("Half Moon Bay"), { category: null, terms: ["half", "moon", "bay"] });
  assert.deepEqual(raceSearch("Half Moon Bay Marathon"), { category: "marathon", terms: ["half", "moon", "bay"] });
  assert.deepEqual(raceSearch("Half Moon Bay Half Marathon"), { category: "half_marathon", terms: ["half", "moon", "bay"] });
  assert.deepEqual(raceSearch("Half Moon Bay 21.1km"), { category: "half_marathon", terms: ["half", "moon", "bay"] });
});

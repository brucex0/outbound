import test from "node:test";
import assert from "node:assert/strict";
import { RaceCollectorStore, candidatesFromRace, classifyDistance, runSignupCollection, type Region } from "./raceCollector.js";

const region: Region = { country: "US", state: "WA", label: "Washington" };
const race = {
  race_id: 123, name: "Cascade City Marathon Weekend", url: "https://runsignup.com/Race/WA/City/Cascade",
  address: { city: "City", state: "WA", country_code: "US" },
  events: [
    { event_id: 1, name: "Full Marathon", distance: "26.2 Miles", event_type: "running_race", start_time: "04/18/2027 07:00" },
    { event_id: 2, name: "Half Marathon", distance: "13.1 Miles", event_type: "running_race", start_time: "04/18/2027 07:00" },
    { event_id: 3, name: "Virtual Marathon", distance: "26.2 Miles", event_type: "running_race", start_time: "04/18/2027 07:00" },
  ],
};

test("distance classifier separates full, half, virtual, and ultra events", () => {
  assert.equal(classifyDistance("City Marathon", "26.2 Miles"), "marathon");
  assert.equal(classifyDistance("City Marathon", "42.195 KM"), "marathon");
  assert.equal(classifyDistance("City Half Marathon", "13.1 Miles"), "half_marathon");
  assert.equal(classifyDistance("City Marathon", "50K"), null);
  assert.equal(classifyDistance("Virtual Marathon", "26.2 Miles"), null);
  assert.equal(classifyDistance("Houston Marathon Searchable Finish Line Video", "26.2 Miles"), null);
});

test("candidate projection keeps one event per physical race distance and leaves course evidence unverified", () => {
  const candidates = candidatesFromRace(race, region, 2027, "2026-12-21T12:00:00.000Z");
  assert.equal(candidates.length, 2);
  assert.deepEqual(candidates.map(candidate => candidate.distance).sort(), ["half_marathon", "marathon"]);
  assert.equal(candidates.find(candidate => candidate.distance === "marathon")?.courseUrl, null);
  assert.equal(candidates.find(candidate => candidate.distance === "marathon")?.courseStatus, "unverified");
  assert.deepEqual(candidates.find(candidate => candidate.distance === "half_marathon")?.sourceEventIds, ["2"]);
});

test("collector paginates, records complete source coverage, and upserts candidates", async () => {
  const store = new RaceCollectorStore(":memory:");
  let calls = 0;
  try {
    const result = await runSignupCollection({ store, regions: [region], years: [2027], limit: 10, requestDelayMs: 0,
      now: () => new Date("2026-12-21T12:00:00.000Z"),
      fetcher: async input => {
        calls++;
        const url = new URL(String(input));
        assert.equal(url.searchParams.get("country"), "US");
        assert.equal(url.searchParams.get("state"), "WA");
        assert.equal(url.searchParams.get("events"), "T");
        const races = calls === 1 ? [{ race }] : [];
        return new Response(JSON.stringify({ races: races.map(value => ({ race: value.race })) }), { status: 200 });
      },
    });
    assert.equal(result.incompleteSlices, 0);
    assert.equal(calls, 1);
    const report = store.report(result.runId, 2027, 2027);
    assert.equal(report.totals.total, 2);
    assert.equal(report.totals.marathons, 1);
    assert.equal(report.totals.half_marathons, 1);
    assert.equal(report.slices[0]?.status, "complete");
    assert.equal(report.slices[0]?.pages, 1);
  } finally { store.close(); }
});

test("collector records a capped page window as incomplete", async () => {
  const store = new RaceCollectorStore(":memory:");
  try {
    const result = await runSignupCollection({ store, regions: [region], years: [2027], limit: 1, requestDelayMs: 0,
      now: () => new Date("2026-12-21T12:00:00.000Z"),
      fetcher: async () => new Response(JSON.stringify({ races: [{ race }] }), { status: 200 }),
    });
    assert.equal(result.limitReached, true);
    assert.equal(result.incompleteSlices, 1);
    const report = store.report(result.runId, 2027, 2027);
    assert.equal(report.slices[0]?.status, "incomplete");
    assert.equal(report.slices[0]?.error_category, "collection_cap");
  } finally { store.close(); }
});

test("a complete re-scan removes stale source candidates while failed scans preserve them", () => {
  const store = new RaceCollectorStore(":memory:");
  try {
    const candidate = candidatesFromRace(race, region, 2027, "2026-12-21T12:00:00.000Z")[0]!;
    store.startSlice("first", region, 2027, candidate.observedAt);
    store.upsert([candidate], "first");
    store.finishSlice("first", region, 2027, "complete", 1, 1, 1, candidate.observedAt);
    assert.equal(store.candidates(2027,2027).length, 1);
    store.startSlice("failed", region, 2027, candidate.observedAt);
    store.finishSlice("failed", region, 2027, "incomplete", 0, 0, 0, candidate.observedAt, "network_or_payload");
    assert.equal(store.candidates(2027,2027).length, 1);
    store.startSlice("second", region, 2027, candidate.observedAt);
    store.finishSlice("second", region, 2027, "complete", 1, 0, 0, candidate.observedAt);
    assert.equal(store.candidates(2027,2027).length, 0);
  } finally { store.close(); }
});

test("Canadian race candidates retain province and country codes", () => {
  const canada: Region = { country: "CA", state: "BC", label: "British Columbia" };
  const candidates = candidatesFromRace({ ...race, address: { city: "Vancouver", state: "BC", country_code: "CA" } }, canada, 2027, "2026-12-21T12:00:00.000Z");
  assert.equal(candidates.length, 2);
  assert.ok(candidates.every(candidate => candidate.country === "CA" && candidate.state === "BC"));
});

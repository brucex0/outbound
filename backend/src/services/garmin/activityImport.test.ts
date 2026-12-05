import { test } from "node:test";
import assert from "node:assert/strict";
import { normalizeGarminPush } from "./activityImport.js";

const running = { userId: "synthetic-provider", summaryId: "synthetic-summary", activityId: 12345,
  activityType: "RUNNING", startTimeInSeconds: 1700000000, startTimeOffsetInSeconds: -25200,
  durationInSeconds: 1800, distanceInMeters: 5000, averagePaceInMinutesPerKilometer: 6,
  averageHeartRateInBeatsPerMinute: 144, totalElevationGainInMeters: 16, activeKilocalories: 300 };
const normalize = (value: unknown) => normalizeGarminPush({ activities: [value] }, running.userId, new Date("2026-12-04T00:00:00Z"))[0]!;

test("UTC instant is not shifted by device offset; metric units and optional metrics normalize", () => {
  const row = normalize(running);
  assert.equal(row.startedAt.toISOString(), "2023-11-14T22:13:20.000Z");
  assert.equal(row.endedAt.getTime() - row.startedAt.getTime(), 1800000);
  assert.equal(row.avgPace, 360); assert.equal(row.distanceM, 5000);
  assert.equal(row.avgHeartRate, 144); assert.equal(row.elevationM, 16);
  assert.equal(row.energyKilocalories, 300);
  assert.match(row.clientActivityId, /^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-a[0-9a-f]{3}-[0-9a-f]{12}$/);
});
test("numeric and string activity IDs have identical identity across replay and summary revisions", () => {
  assert.equal(normalize(running).clientActivityId, normalize({ ...running, activityId: "12345", summaryId: "revised" }).clientActivityId);
});
test("canonical Codable health metrics retain average/max HR and explicitly count no imported samples", () => {
  assert.deepEqual(normalize(running).clientData.healthMetrics, {
    averageHeartRateBPM: 144, maxHeartRateBPM: null, heartRateSampleCount: 0,
  });
  assert.deepEqual(normalize({ ...running, maxHeartRateInBeatsPerMinute: 178 }).clientData.healthMetrics, {
    averageHeartRateBPM: 144, maxHeartRateBPM: 178, heartRateSampleCount: 0,
  });
  assert.deepEqual(normalize({ ...running, averageHeartRateInBeatsPerMinute: undefined, maxHeartRateInBeatsPerMinute: 178 }).clientData.healthMetrics, {
    averageHeartRateBPM: null, maxHeartRateBPM: 178, heartRateSampleCount: 0,
  });
});
test("canonical pace derives from persisted totals even when vendor pace and speed disagree", () => {
  const row = normalize({ ...running, durationInSeconds: 1789, distanceInMeters: 4976.83,
    averagePaceInMinutesPerKilometer: 15.521924, averageSpeedInMetersPerSecond: 2.781 });
  assert.equal(row.avgPace, 1789 * 1000 / 4976.83);
  assert.ok(Math.abs(row.avgPace! - 359.47) < 0.01);
});
test("absent or zero distance falls back to positive provider pace, then positive speed", () => {
  assert.equal(normalize({ ...running, distanceInMeters: undefined, averagePaceInMinutesPerKilometer: 5.5 }).avgPace, 330);
  assert.equal(normalize({ ...running, distanceInMeters: 0, averagePaceInMinutesPerKilometer: undefined, averageSpeedInMetersPerSecond: 2.5 }).avgPace, 400);
  assert.equal(normalize({ ...running, distanceInMeters: 0, averagePaceInMinutesPerKilometer: 0, averageSpeedInMetersPerSecond: 2.5 }).avgPace, 400);
  assert.equal(normalize({ ...running, distanceInMeters: 0, averagePaceInMinutesPerKilometer: 0, averageSpeedInMetersPerSecond: 0 }).avgPace, null);
});
test("documented summary-only push has stable identity; no heuristic merge with a later activity ID", () => {
  const { activityId: _, ...summaryOnly } = running;
  const row = normalize(summaryOnly);
  assert.equal(row.clientActivityId, normalize(summaryOnly).clientActivityId);
  assert.notEqual(row.clientActivityId, normalize(running).clientActivityId);
});
test("missing optional metrics stay absent and zero speed never divides by zero", () => {
  const row = normalize({ userId: running.userId, summaryId: "minimal", activityType: "RUNNING", startTimeInSeconds: 1700000000, durationInSeconds: 60, averageSpeedInMetersPerSecond: 0 });
  assert.equal(row.distanceM, null); assert.equal(row.avgPace, null);
  assert.equal(row.avgHeartRate, null); assert.equal(row.energyKilocalories, null);
  assert.equal(row.clientData.healthMetrics, null);
});
test("rejects mixed-account batches, invalid units and imprecise numeric IDs", () => {
  assert.throws(() => normalize({ ...running, userId: "another-account" }), /identity_mismatch/);
  assert.throws(() => normalize({ ...running, distanceInMeters: -1 }));
  assert.throws(() => normalize({ ...running, activityId: Number.MAX_SAFE_INTEGER + 1 }));
});
test("identity is Garmin-account scoped; unsupported sports are skipped", () => {
  const other = normalizeGarminPush({ activities: [{ ...running, userId: "other" }] }, "other")[0]!;
  assert.notEqual(other.clientActivityId, normalize(running).clientActivityId);
  assert.equal(normalize({ ...running, activityType: "CYCLING" }), null);
});
test("raw payload fields cannot introduce prescription credit or AI context", () => {
  const row = normalize({ ...running, performedWorkoutReference: { id: "forged" }, samples: [{ latitude: 42 }], userAccessToken: "secret" });
  assert.equal("performedWorkoutReference" in row.clientData, false);
  assert.equal("samples" in row.clientData, false);
  assert.equal(JSON.stringify(row).includes("secret"), false);
});


test("measured timer duration substitutes only for absent canonical duration", () => {
  const { durationInSeconds: _, ...withoutDuration } = running;
  const row = normalize({ ...withoutDuration, timerDurationInSeconds: 720 });
  assert.equal(row.durationSecs, 720);
  assert.equal(row.endedAt.getTime() - row.startedAt.getTime(), 720000);
  assert.equal(row.avgPace, 720 * 1000 / running.distanceInMeters);
  assert.equal(normalize({ ...running, timerDurationInSeconds: 720 }).durationSecs, running.durationInSeconds);
  for (const value of [null, 0, -1, "720", 720.5, Infinity, 2147483648]) {
    assert.throws(() => normalize({ ...withoutDuration, timerDurationInSeconds: value }));
    assert.throws(() => normalize({ ...running, durationInSeconds: value, timerDurationInSeconds: 720 }));
  }
  assert.throws(() => normalize({ ...withoutDuration, movingDurationInSeconds: 720, clockDurationInSeconds: 800,
    distanceInMeters: 5000, averagePaceInMinutesPerKilometer: 6 }));
  assert.equal("timerDurationInSeconds" in row.clientData, false);
});

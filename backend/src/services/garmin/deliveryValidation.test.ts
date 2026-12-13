import test from "node:test";
import assert from "node:assert/strict";
import { z } from "zod";
import { normalizeGarminPush } from "./activityImport.js";
import { garminValidationIssues, normalizeGarminDeliveryEnvelope } from "./delivery.js";

test("validation diagnostics identify schema fields without values, messages or array positions", () => {
  try {
    normalizeGarminDeliveryEnvelope({ activities: [{ userId: "private-user", summaryId: "private-summary",
      activityType: "RUNNING", startTimeInSeconds: 1700000000, durationInSeconds: "private-value" }],
      "private-extra-key": "private-extra-value" });
    assert.fail("expected validation failure");
  } catch (error) {
    assert.ok(error instanceof z.ZodError);
    assert.deepEqual(garminValidationIssues(error), [
      { field: "$.activities[].durationInSeconds", code: "invalid_type", expected: "number", received: "string" },
      { field: "$", code: "unrecognized_keys" },
    ]);
    assert.equal(JSON.stringify(garminValidationIssues(error)).includes("private"), false);
  }
});

test("diagnostics bound output and stop at unknown path segments even for malformed errors", () => {
  const error = new z.ZodError(Array.from({ length: 30 }, () => ({
    code: z.ZodIssueCode.custom, path: ["activities", 77, "private-key", "durationInSeconds"], message: "private-message",
  })));
  const issues = garminValidationIssues(error);
  assert.equal(issues.length, 20);
  assert.deepEqual(issues[0], { field: "$.activities[]", code: "custom" });
  assert.equal(JSON.stringify(issues).includes("private"), false);
});

test("manual and security notification diagnostic fields use their declared schemas", () => {
  const error = new z.ZodError([
    { code: z.ZodIssueCode.custom, path: ["manuallyUpdatedActivities", 0, "activityId"], message: "ignored" },
    { code: z.ZodIssueCode.custom, path: ["userPermissionsChange", 3, "permissions", 9], message: "ignored" },
    { code: z.ZodIssueCode.custom, path: ["deregistrations", 4, "userId"], message: "ignored" },
  ]);
  assert.deepEqual(garminValidationIssues(error).map(issue => issue.field), [
    "$.manuallyUpdatedActivities[].activityId", "$.userPermissionsChange[].permissions[]", "$.deregistrations[].userId",
  ]);
});


test("duration diagnostics distinguish missing, null, string and fractional inputs without values", () => {
  for (const feed of ["activities", "manuallyUpdatedActivities"]) {
    for (const [value, received, type] of [[undefined, "undefined", "undefined"], [null, "null", "null"], ["720", "string", "string"], [720.5, "float", "float"]] as const) {
      const item = { userId: "private-user", summaryId: "private-summary", activityType: "RUNNING",
        startTimeInSeconds: 1700000000, ...(value === undefined ? {} : { durationInSeconds: value }),
        elapsedTimeInSeconds: 999, movingDurationInSeconds: null, timerDurationInSeconds: "private-timer", clockDurationInSeconds: 321.5,
        "private-field": "private-value" };
      const payload = { [feed]: [item] };
      try {
        normalizeGarminDeliveryEnvelope(payload, true);
        assert.fail("expected duration rejection");
      } catch (error) {
        assert.ok(error instanceof z.ZodError);
        const issues = garminValidationIssues(error, payload);
        assert.equal(issues.length, 1);
        assert.equal(issues[0].received, received);
        assert.equal(issues[0].expected, received === "float" ? "integer" : "number");
        assert.deepEqual(issues[0].durationFields, {
          durationInSeconds: { present: value !== undefined, type },
          elapsedTimeInSeconds: { present: true, type: "integer" },
          movingDurationInSeconds: { present: true, type: "null" },
          timerDurationInSeconds: { present: true, type: "string" },
          clockDurationInSeconds: { present: true, type: "float" },
        });
        assert.equal(JSON.stringify(issues).includes("private"), false);
        assert.equal(JSON.stringify(issues).includes("999"), false);
      }
    }
  }
});

test("forged issue expected and received types are allowlisted", () => {
  const error = new z.ZodError([{ code: z.ZodIssueCode.invalid_type, path: ["activities"],
    expected: "private-expected", received: "private-received", message: "private-message" } as unknown as z.ZodIssue]);
  assert.deepEqual(garminValidationIssues(error), [{ field: "$.activities", code: "invalid_type", expected: "unknown", received: "unknown" }]);
});


test("both trusted summary feeds canonicalize measured timer duration before receipt", () => {
  const item = { userId: "fixture-user", summaryId: "fixture-summary", activityType: "RUNNING",
    startTimeInSeconds: 1700000000, timerDurationInSeconds: 720 };
  const activities = normalizeGarminDeliveryEnvelope({ activities: [item] }, true);
  const manual = normalizeGarminDeliveryEnvelope({ manuallyUpdatedActivities: [item] }, true);
  assert.deepEqual(activities, manual);
  assert.equal(manual.activities[0].durationInSeconds, 720);
  assert.equal("timerDurationInSeconds" in manual.activities[0], false);
});

test("canary Activity Details uses outer identity and retains summary metrics only", () => {
  const summary = { durationInSeconds: 720, startTimeInSeconds: 1700000000,
    activityType: "RUNNING", distanceInMeters: 2000, activityId: "123", userId: "fixture-user",
    summaryId: "nested-ignored", startingLatitudeInDegree: 51, startingLongitudeInDegree: -114 };
  const payload = { activityDetails: [{ userId: "fixture-user", summaryId: "123-detail", activityId: 123,
    summary, samples: [{ latitudeInDegree: 51, longitudeInDegree: -114, heartRate: 144 }], laps: [] }] };
  assert.throws(() => normalizeGarminDeliveryEnvelope(payload));
  assert.throws(() => normalizeGarminDeliveryEnvelope(payload, true));
  assert.throws(() => normalizeGarminDeliveryEnvelope(payload, false, true));
  const normalized = normalizeGarminDeliveryEnvelope(payload, true, true);
  assert.deepEqual(normalizeGarminDeliveryEnvelope(payload, false, false, true), normalized);
  assert.equal(normalizeGarminDeliveryEnvelope({ manuallyUpdatedActivities: [summary] }, false, false, true).ignoredReasons[0], "manual_update_disabled");
  assert.deepEqual(normalized, { activities: [{ userId: "fixture-user", summaryId: "123-detail", activityId: "123",
    durationInSeconds: 720, startTimeInSeconds: 1700000000, activityType: "RUNNING", distanceInMeters: 2000 }], ignoredReasons: [] });
  const standardWithID = { activities: [{ ...summary, userId: "fixture-user", summaryId: "standard" }] };
  assert.equal(normalizeGarminDeliveryEnvelope(standardWithID, false, false, true).activities[0]!.activityId, "123");
  const summaryOnly = { activities: [{ ...standardWithID.activities[0], activityId: undefined }] };
  assert.throws(() => normalizeGarminDeliveryEnvelope(summaryOnly, false, false, true), /garmin_activity_id_required/);
  assert.equal(normalizeGarminDeliveryEnvelope(summaryOnly).activities[0]!.activityId, undefined);
  const row = normalizeGarminPush(normalized, "fixture-user")[0]!;
  assert.equal(row.durationSecs, 720);
  assert.equal(row.distanceM, 2000);
  const standard = normalizeGarminPush({ activities: [{ ...summary, summaryId: "standard" }] }, "fixture-user")[0]!;
  assert.equal(row.clientActivityId, standard.clientActivityId);
  assert.deepEqual(row.clientData.source.externalID, standard.clientData.source.externalID);
  for (const changed of [{ activityId: undefined }, { userId: undefined },
    { summary: { ...summary, activityId: "different" } }, { summary: { ...summary, userId: "different" } },
    { summary: { ...summary, durationInSeconds: undefined } }]) {
    assert.throws(() => normalizeGarminDeliveryEnvelope({ activityDetails: [{ ...payload.activityDetails[0], ...changed }] }, true, true));
  }
  assert.throws(() => normalizeGarminDeliveryEnvelope({ ...payload, activities: [] }, true, true));
  assert.throws(() => normalizeGarminDeliveryEnvelope({ ...payload, manuallyUpdatedActivities: [] }, true, true));
});

test("detail validation diagnostics keep nested schema paths without leaking payload data", () => {
  const payload = { activityDetails: [{ userId: "private-user", summaryId: "private-summary", activityId: "private-activity",
    summary: { activityType: "RUNNING", startTimeInSeconds: 1700000000 } }] };
  try {
    normalizeGarminDeliveryEnvelope(payload, true, true);
    assert.fail("expected duration rejection");
  } catch (error) {
    assert.ok(error instanceof z.ZodError);
    assert.deepEqual(garminValidationIssues(error), [{ field: "$.activityDetails[].summary.durationInSeconds", code: "invalid_type", expected: "number", received: "undefined" }]);
  }
});

const receiptSummary = { userId: "fixture-user", summaryId: "fixture-summary", activityId: "fixture-activity",
  activityType: "RUNNING", startTimeInSeconds: 1700000000 };

test("genuinely absent timing is ignored without fabricating metrics or losing valid siblings", () => {
  const valid = { ...receiptSummary, summaryId: "valid", activityId: "valid", durationInSeconds: 600 };
  const normalized = normalizeGarminDeliveryEnvelope({ activities: [receiptSummary, valid] });
  assert.deepEqual(normalized.activities, [valid]);
  assert.deepEqual(normalized.ignoredReasons, ["missing_duration"]);
  assert.deepEqual(normalizeGarminDeliveryEnvelope({ activities: [{ ...receiptSummary, activityId: undefined }] }, false, false, true),
    { activities: [], ignoredReasons: ["missing_duration"] }, "a skipped summary requires no canonical activity ID");
  assert.equal(normalizeGarminPush({ activities: normalized.activities }, receiptSummary.userId)[0]?.durationSecs, 600);
  assert.throws(() => normalizeGarminPush({ activities: [receiptSummary] }, receiptSummary.userId), z.ZodError,
    "strict importer never accepts an incomplete summary");
});

test("ignored feeds still reject malformed fields, present invalid timing and mixed envelopes", () => {
  for (const feed of ["activities", "manuallyUpdatedActivities"]) {
    for (const mutation of [{ userId: "" }, { summaryId: null }, { startTimeInSeconds: -1 }, { distanceInMeters: -1 },
      { durationInSeconds: null }, { durationInSeconds: 0 }, { durationInSeconds: "600" }, { durationInSeconds: 0.5 },
      { timerDurationInSeconds: null }, { timerDurationInSeconds: "600" }, { movingDurationInSeconds: 600 }, { clockDurationInSeconds: 600 }]) {
      assert.throws(() => normalizeGarminDeliveryEnvelope({ [feed]: [{ ...receiptSummary, ...mutation }] }), z.ZodError);
    }
  }
  for (const payload of [{ activities: [], manuallyUpdatedActivities: [receiptSummary] }, { unknownFeed: [receiptSummary] },
    { manuallyUpdatedActivities: [] }, { manuallyUpdatedActivities: Array(101).fill(receiptSummary) }]) {
    assert.throws(() => normalizeGarminDeliveryEnvelope(payload), z.ZodError);
  }
  assert.throws(() => normalizeGarminDeliveryEnvelope({ activities: [receiptSummary, { ...receiptSummary, durationInSeconds: null }] }), z.ZodError);
});

test("general manual updates never import complete records while canary retains timer normalization", () => {
  const item = { ...receiptSummary, timerDurationInSeconds: 600 };
  const general = normalizeGarminDeliveryEnvelope({ manuallyUpdatedActivities: [item] });
  assert.deepEqual(general.activities, []);
  assert.equal(general.ignoredReasons[0], "manual_update_disabled");
  const canary = normalizeGarminDeliveryEnvelope({ manuallyUpdatedActivities: [item] }, true);
  assert.equal(canary.activities[0].durationInSeconds, 600);
  assert.deepEqual(canary.ignoredReasons, []);
});

import test from "node:test";
import assert from "node:assert/strict";
import { z } from "zod";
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

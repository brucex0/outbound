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
      { field: "$.activities[].durationInSeconds", code: "invalid_type" },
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

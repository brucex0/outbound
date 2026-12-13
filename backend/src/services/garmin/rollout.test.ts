import test from "node:test";
import assert from "node:assert/strict";
import { isGarminImportClient, garminClientCanReadActivities } from "./rollout.js";
test("only explicit ready iOS and Android clients can link and read Garmin", () => {
  for (const platform of ["ios", "android"]) {
    assert.equal(isGarminImportClient(`${platform}-summary-import-v1`), true);
    assert.equal(garminClientCanReadActivities("fixture", `${platform}-summary-import-v1`), true);
    assert.equal(isGarminImportClient(`${platform}-summary-import-v0`), false);
  }
  assert.equal(isGarminImportClient(undefined), false);
  assert.equal(isGarminImportClient("android"), false);
});

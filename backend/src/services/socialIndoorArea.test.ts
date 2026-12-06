import { strict as assert } from "node:assert";
import { test } from "node:test";
import { isIndoorActivity, newSocialIndoorArea, socialIndoorPresentation } from "./socialIndoorArea.js";
import { socialFeedPhotoMetadata } from "./socialFeedPhotoMetadata.js";

const metadata = (latitude = 47.67342, longitude = -122.12345) => ({ indoor: {
  isIndoor: true, workoutLocation: { latitude, longitude, horizontalAccuracy: 5, capturedAt: "2026-12-05T12:34:56Z" },
} });

test("new share snapshots coarse bounds only, historical/edited posts stay without area", () => {
  const privateData = metadata();
  const snapshot = newSocialIndoorArea(privateData)!;
  assert.deepEqual(Object.keys(snapshot).sort(), ["east", "north", "south", "west"]);
  assert.equal(socialIndoorPresentation(privateData, null).indoorArea, null);
  assert.equal(socialIndoorPresentation(metadata(0, 0), null).indoorArea, null);
  assert.deepEqual(socialIndoorPresentation(metadata(0, 0), snapshot).indoorArea, snapshot);
  assert.equal(JSON.stringify(snapshot).includes("47.67342"), false);
  assert.equal(JSON.stringify(snapshot).includes("capturedAt"), false);
});

test("fixed cells contain source, retain minimum dimensions at high latitudes and longitude edges", () => {
  for (const latitude of [-90, -89.999, -89.97, -85, -70, 0, 47.67342, 85, 89.97, 89.999, 90]) {
    for (const longitude of [-180, -179.999, -122.12345, 0, 179.999, 180]) {
      const area = newSocialIndoorArea(metadata(latitude, longitude))!;
      assert.ok(area.south <= latitude + 1e-10 && area.north >= latitude - 1e-10);
      assert.ok(area.west <= longitude && area.east >= longitude);
      assert.ok((area.north - area.south) * 111_000 >= 2199);
      if (Math.abs(latitude) < 89.98) {
        assert.ok((area.east - area.west) * 111_000 * Math.cos(latitude * Math.PI / 180) >= 2199);
      }
    }
  }
  assert.deepEqual(newSocialIndoorArea(metadata(47.67343, -122.12346)), newSocialIndoorArea(metadata()));
});

test("indoor identity survives missing/malformed location; outdoor has no area", () => {
  for (const indoor of [true, { indoor: true }, { isIndoor: true }, { isIndoor: true, workoutLocation: { latitude: NaN } }]) {
    assert.equal(isIndoorActivity({ indoor }), true);
    assert.equal(newSocialIndoorArea({ indoor }), undefined);
  }
  for (const data of [null, {}, { indoor: false }, { indoor: { isIndoor: false, workoutLocation: metadata().indoor.workoutLocation } }]) {
    assert.equal(isIndoorActivity(data), false);
    assert.equal(newSocialIndoorArea(data), undefined);
  }
});

test("indoor Social photo outputs suppress exact coordinates including full galleries", () => {
  const photo = { id: "photo", clientPhotoId: "client", takenAt: new Date(), paceAtShot: null, hrAtShot: null,
    distAtShot: null, lat: 47.67342, lng: -122.12345, captureContext: "active" };
  for (const limit of [undefined, 100]) {
    const result = socialFeedPhotoMetadata([photo], 1, limit, metadata());
    assert.equal(result.photos[0].latitude, null);
    assert.equal(result.photos[0].longitude, null);
  }
  assert.equal(socialFeedPhotoMetadata([photo], 1).photos[0].latitude, photo.lat);
});


test("every latitude band's dateline/pole boundaries round-trip through public projection", () => {
  for (let index = 0; index <= 9000; index++) {
    const latitude = -90 + index * 0.02;
    for (const longitude of [-180, 180]) {
      const data = metadata(latitude, longitude);
      const snapshot = newSocialIndoorArea(data)!;
      assert.ok(snapshot.east <= 180 && snapshot.west >= -180);
      assert.deepEqual(socialIndoorPresentation(data, snapshot).indoorArea, snapshot);
    }
  }
  assert.equal(socialIndoorPresentation(metadata(), { south: 2, north: 1, west: 0, east: 1 }).indoorArea, null);
  assert.equal(socialIndoorPresentation(metadata(), { south: 0, north: 1, west: 1, east: 1 }).indoorArea, null);
});

import assert from "node:assert/strict";
import test from "node:test";
import sharp from "sharp";
import {
  activityPhotoThumbnailMaxEdge,
  activityPhotoThumbnailStorageKey,
  createActivityPhotoThumbnail,
  photoWithoutLocationMetadata,
} from "./activityPhotoStorage.js";

test("activity photo thumbnail key stays beside the original photo", () => {
  assert.equal(
    activityPhotoThumbnailStorageKey("activity-photos/user/activity/photo.jpg"),
    "activity-photos/user/activity/photo-thumb.jpg",
  );
});

test("activity photo thumbnail is oriented, downscaled, and remains JPEG", async () => {
  const source = await sharp({
    create: {
      width: 1_200,
      height: 800,
      channels: 3,
      background: { r: 220, g: 100, b: 20 },
    },
  }).jpeg().toBuffer();
  const thumbnail = await createActivityPhotoThumbnail(source);
  const metadata = await sharp(thumbnail).metadata();

  assert.equal(metadata.format, "jpeg");
  assert.ok((metadata.width ?? 0) <= activityPhotoThumbnailMaxEdge);
  assert.ok((metadata.height ?? 0) <= activityPhotoThumbnailMaxEdge);
  assert.ok(thumbnail.length < source.length);
});


test("protected Social photo content strips geotags and preserves its oriented full-size image", async () => {
  const source = await sharp({ create: { width: 40, height: 25, channels: 3, background: "red" } })
    .jpeg()
    .withExif({
      IFD3: { GPSLatitude: "47/1 30/1 0/1", GPSLatitudeRef: "N" },
    })
    .withMetadata({ orientation: 6 })
    .toBuffer();
  const original = await sharp(source).metadata();
  assert.equal(original.orientation, 6);
  assert.ok(original.exif);

  const protectedPhoto = await photoWithoutLocationMetadata(source);
  const result = await sharp(protectedPhoto).metadata();
  assert.equal(result.exif, undefined);
  assert.equal(result.orientation, undefined);
  assert.equal(result.width, 25);
  assert.equal(result.height, 40);
  assert.equal(await photoWithoutLocationMetadata(protectedPhoto), protectedPhoto);
});

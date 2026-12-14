import { getStorage } from "firebase-admin/storage";
import sharp from "sharp";
import { getFirebaseApp } from "./firebaseAuth.js";
const groupImageStorageKey = (groupId: string) => `groups/${groupId}/image.jpg`;
function file(groupId: string) {
  const project = process.env.FIREBASE_PROJECT_ID ?? process.env.GOOGLE_CLOUD_PROJECT ?? process.env.GCLOUD_PROJECT;
  const name = process.env.AVATAR_STORAGE_BUCKET ?? (project ? `${project}.firebasestorage.app` : undefined);
  if (!name) throw new Error("Group image storage is not configured.");
  return getStorage(getFirebaseApp()).bucket(name).file(groupImageStorageKey(groupId));
}
export async function saveGroupImage(groupId: string, data: Buffer) {
  if (!data.length || data.length > 2 * 1024 * 1024) throw new Error("Image must be between 1 byte and 2 MB.");
  // Honor EXIF orientation and remove metadata before preview/storage.
  const image = await sharp(data, { limitInputPixels: 24000000 }).rotate().resize({ width: 1600, height: 1600, fit: "inside", withoutEnlargement: true }).jpeg({ quality: 90 }).toBuffer();
  await file(groupId).save(image, { resumable: false, metadata: { contentType: "image/jpeg", cacheControl: "private, no-store" } });
  return groupImageStorageKey(groupId);
}
export async function signedGroupImage(groupId: string, marker: string | null | undefined) {
  if (!marker) return null;
  try {
    const [url] = await file(groupId).getSignedUrl({ version: "v4", action: "read", expires: Date.now() + 15 * 60000 });
    return url;
  } catch (error) {
    // Optional media must never prevent core Group reads when signing is unavailable.
    console.warn("[groupImage] signing unavailable", { operation: "sign group image", errorType: error instanceof Error ? error.name : "unknown" });
    return null;
  }
}
export async function readGroupImage(groupId: string) { const [bytes] = await file(groupId).download(); return bytes; }

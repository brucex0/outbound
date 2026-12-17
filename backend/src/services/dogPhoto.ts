import { createHash } from "node:crypto";
import sharp from "sharp";

const maximumBytes = 256 * 1024;
const maximumPixels = 512;
export const maximumDogPhotoBase64Length = Math.ceil(maximumBytes / 3) * 4;

export async function decodeDogPhoto(base64: string) {
  const incoming = Buffer.from(base64, "base64");
  if (!incoming.length || incoming.length > maximumBytes || incoming.toString("base64") !== base64) return null;

  try {
    const image = sharp(incoming, { limitInputPixels: maximumPixels ** 2, failOn: "warning" });
    const { format, width, height } = await image.metadata();
    if (format !== "jpeg" || !width || !height || width > maximumPixels || height > maximumPixels) return null;
    // Auto-orient before Sharp drops EXIF and other source metadata on export.
    const jpeg = await image.rotate().toColourspace("srgb").jpeg({ quality: 84 }).toBuffer();
    if (jpeg.length > maximumBytes) return null;
    return { jpeg, revision: createHash("sha256").update(jpeg).digest("hex") };
  } catch {
    // Undecodable images are invalid user input and have no persisted side effects.
    return null;
  }
}

import sharp from "sharp";

export const maximumMeasurementJPEGBytes = 4 * 1024 * 1024;
export const maximumMeasurementBase64Length = Math.ceil(maximumMeasurementJPEGBytes / 3) * 4;

/** Decode actual JPEG pixels, bake in EXIF orientation, and omit source metadata. */
export async function normalizeMeasurementJPEG(data: Buffer): Promise<Buffer | null> {
  const image = sharp(data, { limitInputPixels: 16_000_000, failOn: "warning" });
  const { format, width, height } = await image.metadata();
  if (format !== "jpeg" || !width || !height || width < 64 || height < 64 || width > 8192 || height > 8192) return null;
  return image.autoOrient().resize({ width: 2048, height: 2048, fit: "inside", withoutEnlargement: true })
    .jpeg({ quality: 90 }).toBuffer();
}

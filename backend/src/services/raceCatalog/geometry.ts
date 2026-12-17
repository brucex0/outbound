import { gzipSync, gunzipSync } from "node:zlib";
import { z } from "zod";
import { pointSchema, sha256, type Point } from "./domain.js";
import { objectReference, verifyObject, type CatalogObjectStorage, type ObjectReference } from "./objectStorage.js";

export const GEOMETRY_CODEC = "coordinate-array-f64le-gzip-v1";
export type GeometryReference = ObjectReference & { codec: string; geometryHash: string; pointCount: number };
const MAX_POINTS = 100_000, MAX_DECODED_BYTES = 4 + MAX_POINTS * 25;
/** Point count followed by [altitude-presence byte, latitude f64, longitude f64, altitude? f64]. */
export function encodeGeometry(input: Point[]) {
  const points = z.array(pointSchema).min(2).max(MAX_POINTS).parse(input);
  const raw = Buffer.alloc(4 + points.reduce((n, p) => n + (p.altitude === undefined ? 17 : 25), 0)); raw.writeUInt32LE(points.length);
  let offset = 4;
  for (const p of points) { raw.writeUInt8(p.altitude === undefined ? 0 : 1, offset++); raw.writeDoubleLE(p.latitude, offset); offset += 8; raw.writeDoubleLE(p.longitude, offset); offset += 8; if (p.altitude !== undefined) { raw.writeDoubleLE(p.altitude, offset); offset += 8; } }
  const bytes = gzipSync(raw, { level: 9 });
  return { bytes, reference: { ...objectReference("geometry", bytes), codec: GEOMETRY_CODEC, geometryHash: sha256(raw), pointCount: points.length } };
}
export function decodeGeometry(reference: GeometryReference, bytes: Buffer): Point[] {
  verifyObject(reference, bytes);
  if (reference.codec !== GEOMETRY_CODEC) throw new Error("geometry_codec_unsupported");
  if (!Number.isInteger(reference.pointCount) || reference.pointCount < 2 || reference.pointCount > MAX_POINTS) throw new Error("geometry_point_limit");
  const raw = gunzipSync(bytes, { maxOutputLength: MAX_DECODED_BYTES });
  if (raw.length < 4 || sha256(raw) !== reference.geometryHash || raw.readUInt32LE() !== reference.pointCount) throw new Error("geometry_integrity_failed");
  const points: Point[] = []; let offset = 4;
  for (let i = 0; i < reference.pointCount; i++) {
    if (offset + 17 > raw.length) throw new Error("geometry_integrity_failed");
    const altitude = raw.readUInt8(offset++); if (altitude !== 0 && altitude !== 1) throw new Error("geometry_integrity_failed");
    const latitude = raw.readDoubleLE(offset); offset += 8; const longitude = raw.readDoubleLE(offset); offset += 8;
    let value: number | undefined;
    if (altitude) { if (offset + 8 > raw.length) throw new Error("geometry_integrity_failed"); value = raw.readDoubleLE(offset); offset += 8; }
    points.push(pointSchema.parse({ latitude, longitude, ...(altitude ? { altitude: value } : {}) }));
  }
  if (offset !== raw.length) throw new Error("geometry_integrity_failed"); return points;
}
export async function readGeometry(storage: CatalogObjectStorage, reference: GeometryReference) {
  let bytes: Buffer;
  try { bytes = await storage.read(reference); }
  catch (error) {
    if (error instanceof Error && /^(object_reference_invalid|object_integrity_failed|object_too_large|object_read_timeout)$/.test(error.message)) throw error;
    const code = (error as { code?: unknown })?.code;
    throw new Error(code === "ENOENT" || Number(code) === 404 ? "object_missing" : "object_read_failed");
  }
  try { return decodeGeometry(reference, bytes); }
  catch (error) {
    if (error instanceof Error && /^(object_reference_invalid|object_integrity_failed|geometry_codec_unsupported|geometry_point_limit|geometry_integrity_failed)$/.test(error.message)) throw error;
    throw new Error("geometry_decode_failed");
  }
}

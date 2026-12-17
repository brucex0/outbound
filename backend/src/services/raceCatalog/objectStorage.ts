import { randomUUID } from "node:crypto";
import { mkdir, open, link, unlink } from "node:fs/promises";
import { Readable } from "node:stream";
import { dirname, join } from "node:path";
import { getStorage } from "firebase-admin/storage";
import { getFirebaseApp } from "../firebaseAuth.js";
import { sha256 } from "./domain.js";

export const MAX_OBJECT_BYTES = 8_000_000;
export type ObjectReference = { key: string; sha256: string; bytes: number };
/** Private create-only objects. Implementations must bound reads and verify collisions. */
export interface CatalogObjectStorage {
  put(reference: ObjectReference, bytes: Buffer): Promise<void>;
  read(reference: ObjectReference): Promise<Buffer>;
}
export function objectReference(kind: "originals" | "geometry", bytes: Buffer): ObjectReference {
  const hash = sha256(bytes); return { key: `${kind}/sha256/${hash}`, sha256: hash, bytes: bytes.length };
}
export function verifyReference(reference: ObjectReference) {
  if (!/^(originals|geometry)\/sha256\/[a-f0-9]{64}$/.test(reference.key) || reference.key.split("/").at(-1) !== reference.sha256 || !Number.isInteger(reference.bytes) || reference.bytes < 1 || reference.bytes > MAX_OBJECT_BYTES) throw new Error("object_reference_invalid");
}
export function verifyObject(reference: ObjectReference, bytes: Buffer) {
  verifyReference(reference);
  if (bytes.length !== reference.bytes || sha256(bytes) !== reference.sha256) throw new Error("object_integrity_failed");
}
export async function boundedObjectStream(stream: Readable, max: number, timeoutMs?: number) {
  const timeout = timeoutMs === undefined ? undefined : setTimeout(() => stream.destroy(new Error("object_read_timeout")), timeoutMs);
  try {
  const parts: Buffer[] = []; let length = 0;
  for await (const part of stream) { const bytes = Buffer.isBuffer(part) ? part : Buffer.from(part); length += bytes.length; if (length > max) throw new Error("object_too_large"); parts.push(bytes); }
  return Buffer.concat(parts);
  } finally { if (timeout) clearTimeout(timeout); stream.destroy(); }
}
export class LocalCatalogObjectStorage implements CatalogObjectStorage {
  constructor(private readonly root: string) {}
  async read(reference: ObjectReference) {
    verifyReference(reference); const file = await open(join(this.root, reference.key), "r");
    try { if ((await file.stat()).size !== reference.bytes) throw new Error("object_integrity_failed"); const bytes = await boundedObjectStream(file.createReadStream({ autoClose: false }), reference.bytes); verifyObject(reference, bytes); return bytes; } finally { await file.close(); }
  }
  async put(reference: ObjectReference, bytes: Buffer) {
    verifyObject(reference, bytes); const path = join(this.root, reference.key); await mkdir(dirname(path), { recursive: true, mode: 0o700 });
    const temporary = `${path}.${randomUUID()}.tmp`, file = await open(temporary, "wx", 0o600);
    try {
      try { await file.writeFile(bytes); await file.sync(); } finally { await file.close(); }
      try { await link(temporary, path); } catch (error) { if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error; await this.read(reference); }
    } finally { await unlink(temporary); }
  }
}
export class GcsCatalogObjectStorage implements CatalogObjectStorage {
  constructor(private readonly bucketName: string, private readonly bucket = () => getStorage(getFirebaseApp()).bucket(bucketName)) {
    if (!/^[a-z0-9][a-z0-9._-]{1,220}[a-z0-9]$/.test(bucketName)) throw new Error("catalog_bucket_invalid");
  }
  private file(reference: ObjectReference) { verifyReference(reference); return this.bucket().file(reference.key); }
  async read(reference: ObjectReference) {
    const bytes = await boundedObjectStream(this.file(reference).createReadStream({ decompress: false, validation: "crc32c" }), reference.bytes, 12000);
    verifyObject(reference, bytes); return bytes;
  }
  async put(reference: ObjectReference, bytes: Buffer) {
    verifyObject(reference, bytes);
    try {
      await this.file(reference).save(bytes, { resumable: false, validation: "crc32c", preconditionOpts: { ifGenerationMatch: 0 },
        metadata: { contentType: "application/octet-stream", cacheControl: "private, no-store", metadata: { sha256: reference.sha256 } } });
    } catch (error) { if (Number((error as { code?: unknown }).code) !== 412) throw error; await this.read(reference); }
  }
}
export function getCatalogObjectStorage(): CatalogObjectStorage {
  if (process.env.RACE_CATALOG_LOCAL_OBJECT_DIR) {
    if (process.env.NODE_ENV === "production" || process.env.K_SERVICE) throw new Error("local_catalog_storage_forbidden");
    return new LocalCatalogObjectStorage(process.env.RACE_CATALOG_LOCAL_OBJECT_DIR);
  }
  if (!process.env.RACE_CATALOG_STORAGE_BUCKET) throw new Error("catalog_storage_not_configured");
  return new GcsCatalogObjectStorage(process.env.RACE_CATALOG_STORAGE_BUCKET);
}

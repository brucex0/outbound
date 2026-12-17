import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, readFile, writeFile, readdir } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { gzipSync } from "node:zlib";
import { encodeGeometry, decodeGeometry, readGeometry } from "./geometry.js";
import { LocalCatalogObjectStorage, objectReference, getCatalogObjectStorage } from "./objectStorage.js";
import { sha256 } from "./domain.js";

test("lossless ordered Float64 geometry with altitude absence, loops and repeated laps", () => {
  const lap = [{ latitude: -0, longitude: -123.12345678901234 }, { latitude: 49.123456789012345, longitude: -123, altitude: -0 }, { latitude: 49.2, longitude: -123.1, altitude: 400.1234567890123 }];
  const points = [...lap, lap[0], ...lap, lap[0]];
  const { bytes, reference } = encodeGeometry(points);
  assert.deepEqual(decodeGeometry(reference, bytes), points);
  assert.deepEqual(encodeGeometry(points), { bytes, reference });
  assert.throws(() => decodeGeometry({ ...reference, codec: "future" }, bytes), /unsupported/);
  assert.throws(() => decodeGeometry({ ...reference, pointCount: 100001 }, bytes), /point_limit/);
  assert.throws(() => decodeGeometry({ ...reference, geometryHash: "0".repeat(64) }, bytes), /integrity/);
  assert.throws(() => decodeGeometry(reference, Buffer.from("corrupt")), /integrity/);
  const bomb = gzipSync(Buffer.alloc(3_000_000));
  assert.throws(() => decodeGeometry({ ...reference, ...objectReference("geometry", bomb) }, bomb));
  const invalid = Buffer.alloc(38); invalid.writeUInt32LE(2); invalid[4] = 2;
  const packed = gzipSync(invalid);
  assert.throws(() => decodeGeometry({ ...reference, ...objectReference("geometry", packed), geometryHash: sha256(invalid) }, packed), /integrity/);
});
test("private local objects are immutable, bounded, atomically readable and verified", async () => {
  const directory = await mkdtemp(join(tmpdir(), "race-objects-"));
  try {
    const storage = new LocalCatalogObjectStorage(directory), original = Buffer.from("exact-original\r\n"), reference = objectReference("originals", original);
    await Promise.all(Array.from({ length: 8 }, () => storage.put(reference, original)));
    assert.deepEqual(await storage.read(reference), original);
    assert.deepEqual(await readFile(join(directory, reference.key)), original);
    assert.equal((await readdir(join(directory, "originals/sha256"))).length, 1);
    await assert.rejects(() => storage.put(reference, Buffer.from("replacement")), /integrity/);
    await assert.rejects(() => storage.read({ ...reference, key: "../escape" }), /reference_invalid/);
    const geometry = encodeGeometry([{ latitude: 49, longitude: -123 }, { latitude: 49.1, longitude: -123.1, altitude: 2 }]);
    await storage.put(geometry.reference, geometry.bytes); assert.equal((await readGeometry(storage, geometry.reference)).length, 2);
    await writeFile(join(directory, reference.key), Buffer.alloc(original.length));
    await assert.rejects(() => storage.read(reference), /integrity/);
    await assert.rejects(() => storage.put(reference, original), /integrity/);
    await assert.rejects(() => storage.read(objectReference("originals", Buffer.from("missing"))), { code: "ENOENT" });
  } finally { await rm(directory, { recursive: true, force: true }); }
});
test("local adapter cannot be configured on production runtime", () => {
  const prior = { dir: process.env.RACE_CATALOG_LOCAL_OBJECT_DIR, node: process.env.NODE_ENV };
  try { process.env.RACE_CATALOG_LOCAL_OBJECT_DIR = "/tmp/local-only"; process.env.NODE_ENV = "production"; assert.throws(getCatalogObjectStorage, /forbidden/); }
  finally { for (const [key, value] of [["RACE_CATALOG_LOCAL_OBJECT_DIR", prior.dir], ["NODE_ENV", prior.node]]) { if (value === undefined) delete process.env[key!]; else process.env[key!] = value; } }
});

test("GCS uses create-only preconditions, private opaque bytes and verifies conflicting objects", async () => {
  const { GcsCatalogObjectStorage, boundedObjectStream } = await import("./objectStorage.js");
  const { Readable } = await import("node:stream");
  const bytes = Buffer.from("private compressed or original bytes"), reference = objectReference("originals", bytes);
  let saved: Buffer | undefined, saveOptions: any, downloadOptions: any, conflict = false;
  const fakeBucket = { file: (key: string) => { assert.equal(key, reference.key); return {
    save: async (data: Buffer, options: unknown) => { saveOptions = options; if (saved) throw { code: 412 }; saved = data; },
    createReadStream: (options: unknown) => { downloadOptions = options; return Readable.from([conflict ? Buffer.alloc(bytes.length) : saved]); },
  }; } };
  const storage = new GcsCatalogObjectStorage("private-race-fixture", () => fakeBucket as never);
  await storage.put(reference, bytes); await storage.put(reference, bytes);
  assert.equal(saveOptions.preconditionOpts.ifGenerationMatch, 0); assert.equal(saveOptions.metadata.contentType, "application/octet-stream"); assert.equal(saveOptions.metadata.contentEncoding, undefined); assert.equal(saveOptions.metadata.cacheControl, "private, no-store");
  assert.equal(downloadOptions.decompress, false);
  conflict = true; await assert.rejects(() => storage.put(reference, bytes), /integrity/);
  const stalled = new Readable({ read() {} }); await assert.rejects(() => boundedObjectStream(stalled, 10, 5), /object_read_timeout/); assert.equal(stalled.destroyed, true);
  const oversized = Readable.from([Buffer.alloc(11)]); await assert.rejects(() => boundedObjectStream(oversized, 10), /object_too_large/); assert.equal(oversized.destroyed, true);
});

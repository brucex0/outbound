import { randomUUID } from "node:crypto";
import { constants } from "node:fs";
import { mkdir, open, readFile, rename, stat, unlink } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { canonicalJSON, parseArtifact, sha256 } from "../raceCatalog/domain.js";
import {
  boundedObjectStream, LocalCatalogObjectStorage, MAX_OBJECT_BYTES, objectReference, type ObjectReference,
} from "../raceCatalog/objectStorage.js";
import { inspectGeometry, type GeometryInspection } from "./inspection.js";
import { MAX_MANIFEST_BYTES, parseCollectionManifest, type Course } from "./manifest.js";

type Failure = { category: string; httpStatus?: number };
type Collected = { status: "collected"; original: ObjectReference; inspection: GeometryInspection };
type Failed = { status: "failed"; failure: Failure; original?: ObjectReference; inspection?: GeometryInspection };
type Checkpoint = Collected | Failed;
type Outcome = Checkpoint | { status: "map_only" | "evidence_only" | "deferred" };
export type CollectionEntry = Outcome & { course: Course };

class CollectionError extends Error {
  constructor(readonly category: string, readonly httpStatus?: number) { super(category); }
}

const CHECKPOINT_VERSION = 1;
const REQUEST_TIMEOUT_MS = 12_000;
const FILE_TIMEOUT_MS = 12_000;

async function readLocal(path: string, maximum: number) {
  const file = await open(path, constants.O_RDONLY | constants.O_NONBLOCK);
  try {
    const info = await file.stat();
    if (!info.isFile()) throw new CollectionError("source_not_regular_file");
    if (info.size > maximum) throw new CollectionError("source_too_large");
    return await boundedObjectStream(file.createReadStream({ autoClose: false }), maximum, FILE_TIMEOUT_MS);
  } finally {
    await file.close();
  }
}

export async function loadManifest(path: string) {
  const bytes = await readLocal(path, MAX_MANIFEST_BYTES);
  let value: unknown;
  try { value = JSON.parse(bytes.toString("utf8").replace(/^\uFEFF/, "")); }
  catch { throw new CollectionError("manifest_invalid_json"); }
  return parseCollectionManifest(value);
}

async function downloadGeometry(url: string, fetcher: typeof fetch) {
  const signal = AbortSignal.timeout(REQUEST_TIMEOUT_MS);
  try {
    const response = await fetcher(url, { redirect: "manual", signal });
    if (response.status !== 200) {
      await response.body?.cancel();
      const category = response.status >= 300 && response.status < 400 ? "source_redirect" : "source_http";
      throw new CollectionError(category, response.status);
    }
    if (Number(response.headers.get("content-length")) > MAX_OBJECT_BYTES) {
      await response.body?.cancel();
      throw new CollectionError("source_too_large");
    }
    if (!response.body) throw new CollectionError("source_empty");
    const reader = response.body.getReader();
    const chunks: Uint8Array[] = [];
    let byteCount = 0;
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        byteCount += value.byteLength;
        if (byteCount > MAX_OBJECT_BYTES) {
          await reader.cancel();
          throw new CollectionError("source_too_large");
        }
        chunks.push(value);
      }
    } finally {
      reader.releaseLock();
    }
    return Buffer.concat(chunks, byteCount);
  } catch (error) {
    if (error instanceof CollectionError) throw error;
    throw new CollectionError(signal.aborted ? "source_timeout" : "source_network");
  }
}

export async function writePrivateJSON(path: string, value: unknown, formatted = false) {
  await mkdir(dirname(path), { recursive: true, mode: 0o700 });
  const temporary = join(dirname(path), `${randomUUID()}.tmp`);
  const file = await open(temporary, "wx", 0o600);
  try {
    try {
      await file.writeFile(`${JSON.stringify(value, null, formatted ? 2 : undefined)}\n`);
      await file.sync();
    } finally {
      await file.close();
    }
    await rename(temporary, path);
  } finally {
    await unlink(temporary).catch(error => {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    });
  }
}

async function localFingerprint(path: string) {
  const info = await stat(path, { bigint: true });
  return [info.dev, info.ino, info.size, info.mtimeNs, info.ctimeNs].join(":");
}

function sourceFailure(error: unknown): Failure {
  if (error instanceof CollectionError) {
    return { category: error.category, ...(error.httpStatus == null ? {} : { httpStatus: error.httpStatus }) };
  }
  const code = (error as NodeJS.ErrnoException)?.code;
  if (code === "ENOENT") return { category: "source_file_missing" };
  if (code === "EACCES" || code === "EPERM") return { category: "source_file_inaccessible" };
  if (error instanceof Error && error.message === "object_too_large") return { category: "source_too_large" };
  if (error instanceof Error && error.message === "object_read_timeout") return { category: "source_timeout" };
  return { category: "source_file_read_failed" };
}

async function readCheckpoint<T extends Checkpoint>(path: string) {
  try {
    return JSON.parse(await readFile(path, "utf8")) as { outcome: T; fingerprint?: string };
  } catch (error) {
    if (error instanceof SyntaxError || (error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
    throw error;
  }
}

async function collectCourse(options: {
  course: Course;
  path?: string;
  storage: LocalCatalogObjectStorage;
  fetcher: typeof fetch;
}): Promise<{ outcome: Checkpoint; fingerprint?: string }> {
  const { course, path, storage, fetcher } = options;
  let bytes: Buffer;
  let fingerprint: string | undefined;
  try {
    if (path) {
      fingerprint = await localFingerprint(path);
      bytes = await readLocal(path, MAX_OBJECT_BYTES);
      if (fingerprint !== await localFingerprint(path)) throw new CollectionError("source_file_changed");
    } else {
      bytes = await downloadGeometry(course.geometryUrl!, fetcher);
    }
    if (!bytes.length) throw new CollectionError("source_empty");
  } catch (error) {
    return { outcome: { status: "failed", failure: sourceFailure(error) } };
  }

  const original = objectReference("originals", bytes);
  try { await storage.put(original, bytes); }
  catch { return { outcome: { status: "failed", failure: { category: "archive_write_or_integrity_failed" } } }; }

  let inspection: GeometryInspection;
  try {
    inspection = inspectGeometry(parseArtifact(course.format, bytes), course);
  } catch (error) {
    const category = error instanceof Error && /^(single_continuous_track_required|single_linestring_required|invalid_coordinate|degenerate_geometry|invalid_xml)$/.test(error.message)
      ? error.message : "invalid_artifact";
    return { outcome: { status: "failed", failure: { category }, original } };
  }
  if (!inspection.distancePlausible) {
    return { outcome: { status: "failed", failure: { category: "distance_implausible" }, original, inspection } };
  }
  return { outcome: { status: "collected", original, inspection }, fingerprint };
}

type CollectionOptions = {
  courses: Course[];
  manifestDir: string;
  outputDir: string;
  limit: number;
  delayMs: number;
  fetcher?: typeof fetch;
};

export async function runGeometryCollection(options: CollectionOptions) {
  const { courses, manifestDir, outputDir, limit, delayMs, fetcher = fetch } = options;
  const checkpointDir = join(outputDir, "checkpoints", `v${CHECKPOINT_VERSION}`);
  const storage = new LocalCatalogObjectStorage(outputDir);
  const entries = new Array<CollectionEntry>(courses.length);
  const pending: Array<{ index: number; course: Course; path?: string; successPath: string; failurePath: string; retry: boolean }> = [];
  let resumed = 0;
  for (const [index, course] of courses.entries()) {
    if (!course.format) {
      entries[index] = { course, status: course.mapUrl ? "map_only" : "evidence_only" };
      continue;
    }
    const path = course.localPath ? resolve(manifestDir, course.localPath) : undefined;
    const key = sha256(canonicalJSON([course, path ?? null]));
    const successPath = join(checkpointDir, `${key}.json`);
    const failurePath = join(checkpointDir, `${key}.failure.json`);
    const cached = await readCheckpoint<Collected>(successPath);
    if (cached?.outcome?.status === "collected" && cached.outcome.inspection) {
      try {
        if (path && await localFingerprint(path) !== cached.fingerprint) throw new CollectionError("source_file_changed");
        await storage.read(cached.outcome.original);
        entries[index] = { course, ...cached.outcome };
        resumed++;
        continue;
      } catch {
        // A stale source or unavailable original is reacquired within the attempt budget.
      }
    }
    const previousFailure = (await readCheckpoint<Failed>(failurePath))?.outcome;
    const retry = previousFailure?.status === "failed";
    pending.push({ index, course, path, successPath, failurePath, retry });
    entries[index] = retry ? { course, ...previousFailure } : { course, status: "deferred" };
  }

  // New entries make progress even when a previous source keeps failing.
  const attempts = [...pending.filter(entry => !entry.retry), ...pending.filter(entry => entry.retry)].slice(0, limit);
  let lastRequest = Number.NEGATIVE_INFINITY;
  const pacedFetch: typeof fetch = async (...args) => {
    const waitMs = delayMs - (performance.now() - lastRequest);
    if (waitMs > 0) await delay(waitMs);
    lastRequest = performance.now();
    return fetcher(...args);
  };
  for (const item of attempts) {
    const result = await collectCourse({ ...item, storage, fetcher: pacedFetch });
    const { outcome } = result;
    await writePrivateJSON(outcome.status === "collected" ? item.successPath : item.failurePath, result);
    entries[item.index] = { course: item.course, ...outcome };
  }
  return { entries, attempted: attempts.length, resumed };
}

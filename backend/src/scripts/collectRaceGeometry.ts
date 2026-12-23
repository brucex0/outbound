import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { loadManifest, runGeometryCollection, writePrivateJSON } from "../services/raceGeometryCollector/collection.js";
import { MAX_COURSES } from "../services/raceGeometryCollector/manifest.js";
import { buildCoverageReport } from "../services/raceGeometryCollector/report.js";

function integer(value: string, name: string, min: number, max: number) {
  const parsed = Number(value);
  if (!/^\d+$/.test(value) || parsed < min || parsed > max) throw new Error(`invalid_${name}`);
  return parsed;
}

async function main() {
  if (process.env.K_SERVICE || process.env.NODE_ENV === "production") throw new Error("local_collector_only");
  const { values } = parseArgs({ options: {
    manifest: { type: "string" },
    out: { type: "string", default: join(homedir(), "Documents/PlainstrideRouteCatalog/collector/geometry") },
    limit: { type: "string", default: "250" },
    "delay-ms": { type: "string", default: "350" },
    help: { type: "boolean" },
  } });
  if (values.help) {
    console.log("npm run race-collect-geometry -- --manifest PATH [--out DIR] [--limit N] [--delay-ms N]");
    return;
  }
  if (!values.manifest) throw new Error("manifest_required");
  const manifestPath = resolve(values.manifest);
  const outputDir = resolve(values.out);
  const limit = integer(values.limit, "limit", 1, MAX_COURSES);
  const delayMs = integer(values["delay-ms"], "delay_ms", 250, 10_000);
  const courses = await loadManifest(manifestPath);
  const collection = await runGeometryCollection({ courses, manifestDir: dirname(manifestPath), outputDir, limit, delayMs });
  const report = buildCoverageReport(collection);
  await writePrivateJSON(join(outputDir, "latest-geometry-report.json"), report, true);
  const partial = report.totals.failed > 0 || report.totals.deferred > 0;
  console.log(JSON.stringify({
    operation: "race_geometry_collection", result: partial ? "partial" : "success",
    attempted: report.attempted, resumed: report.resumed, counts: report.totals, target: report.target,
  }));
  if (partial) process.exitCode = 2;
}

main().catch(error => {
  const safe = (value: unknown): value is string => typeof value === "string" && /^[a-z0-9_.-]+$/i.test(value);
  const code = (error as NodeJS.ErrnoException)?.code;
  const category = safe(code) ? code : error instanceof Error && safe(error.message) ? error.message : "unexpected";
  console.error(JSON.stringify({ operation: "race_geometry_collection", result: "failed", category }));
  process.exitCode = 1;
});

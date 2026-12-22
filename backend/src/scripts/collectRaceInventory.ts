import { mkdir, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { homedir } from "node:os";
import { canadianProvinces, northAmericanRegions, RaceCollectorStore, runSignupCollection, usStates } from "../services/raceCollector.js";

function option(name: string, fallback?: string) {
  const index = process.argv.indexOf(name);
  if (index < 0) return fallback;
  const value = process.argv[index + 1];
  if (!value || value.startsWith("--")) throw new Error(`missing_${name.slice(2)}`);
  return value;
}
function integer(name: string, fallback: number, min: number, max: number) {
  const raw = option(name);
  if (raw == null) return fallback;
  const value = Number(raw);
  if (!Number.isInteger(value) || value < min || value > max) throw new Error(`invalid_${name.slice(2)}`);
  return value;
}

async function main() {
  if (process.env.K_SERVICE || process.env.NODE_ENV === "production") throw new Error("local_collector_only");
  const now = new Date();
  const currentYear = now.getUTCFullYear();
  const fromYear = integer("--from-year", currentYear - 1, 2000, 2200);
  const throughYear = integer("--through-year", currentYear + 1, fromYear, 2200);
  if (throughYear - fromYear > 10) throw new Error("year_window_too_large");
  const limit = integer("--limit", 10000, 1, 10000);
  const delayMs = integer("--delay-ms", 350, 100, 10000);
  const dbPath = resolve(option("--db", `${homedir()}/Documents/PlainstrideRouteCatalog/collector/race-collector.sqlite`)!);
  const reportPath = resolve(option("--report", `${homedir()}/Documents/PlainstrideRouteCatalog/collector/latest-report.json`)!);
  const candidatesPath = resolve(option("--candidates", `${homedir()}/Documents/PlainstrideRouteCatalog/collector/latest-candidates.json`)!);
  const regionArg = option("--regions");
  let regions = northAmericanRegions;
  if (regionArg) {
    const available = [...usStates, ...canadianProvinces];
    const requested = new Set(regionArg.split(",").map(value => value.trim().toUpperCase()));
    regions = available.filter(region => requested.has(`${region.country}-${region.state}`));
    if (regions.length !== requested.size || regions.length === 0) throw new Error("invalid_regions");
  }
  const store = new RaceCollectorStore(dbPath);
  try {
    const result = await runSignupCollection({ store, regions, years: Array.from({ length: throughYear - fromYear + 1 }, (_, index) => fromYear + index), limit, requestDelayMs: delayMs });
    const report = store.report(result.runId, fromYear, throughYear);
    await mkdir(dirname(reportPath), { recursive: true, mode: 0o700 });
    await writeFile(reportPath, `${JSON.stringify({ ...result, ...report }, null, 2)}\n`, { mode: 0o600 });
    await mkdir(dirname(candidatesPath), { recursive: true, mode: 0o700 });
    await writeFile(candidatesPath, `${JSON.stringify(store.candidates(fromYear, throughYear), null, 2)}\n`, { mode: 0o600 });
    console.log(JSON.stringify({ operation: "race_collection", result: result.incompleteSlices ? "partial" : "success", ...result, uniqueCandidates: report.totals }));
    if (result.incompleteSlices) process.exitCode = 2;
  } finally { store.close(); }
}

main().catch(error => {
  const category = error instanceof Error && /^[a-z0-9_-]+$/.test(error.message) ? error.message : "unexpected";
  console.error(JSON.stringify({ operation: "race_collection", result: "failed", category }));
  process.exitCode = 1;
});

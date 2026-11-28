# Bounded AI route comparison prototype

Open for the operator-only experiment comparing current route generation, direct Trail Router and grounded AI planning. No API/mobile behavior, page storage, database or deployment changes.

## Run

Build only (no test suite):

```sh
cd backend
npm run build
BENCHMARK_REVISION=$(git rev-parse HEAD) node scripts/compare-ai-routes.mjs \
  --reference /Users/brucexia/Documents/PlainstrideBenchmarks/trail-router-2026-11-26 \
  --output /Users/brucexia/Documents/PlainstrideBenchmarks/ai-route-comparison-2026-11-28
```

Requires existing private `~/.config/plainstride/{ors,routes}.env`, Trail Router, Google Vertex application-default credentials (default project `outbound-494602`, global) or `GEMINI_API_KEY`. Default `--model gemini-3.8-flash` uses the existing app structured-generation abstraction, one attempt, no fallback/SDK retry, 45s deadline, 3000 output tokens. No new credential or shared API changes. Only the three fixed public starts from `cases.json` are admitted; never substitute private address fixtures.

Use a fresh output directory for a new experiment; the runner refuses nonempty output without `--resume`. Resume requires both retained result files and matching resolved reference, model and fixed public fixture intents before any output writes or live calls. Output is owner-only. `results.json` records base revision, runner SHA256, model source/identity, calls, usage and failures. Latencies include neither billing nor safety guarantees. Public OSM/provider geometries remain outside Git.

Generate report/plot with Python `shapely`, `pyproj`, `matplotlib` installed in a private venv:

```sh
python3 scripts/report-ai-routes.py /path/to/output
```

## Arms and boundaries

- Current: actual provider-only `routingProvider`/`generateLoops`, up to six HTTP calls/25s, production ranking; report top three.
- Direct: one Trail Router ten-route batch, independently geometry-validated, then provider-order diversity filtering. No production rank truncation before restoring vendor order.
- AI rerank ablation: selects only among current/direct top-three valid candidates with measured provider/geometry evidence.
- AI generated: model sees a bounded named OSM-way catalog; proposes three ordered 3–8-anchor circuits using IDs only. Tool resolves midpoint coordinates and asks Trail Router for connected point-to-point geometry start→anchors→start, never straight-line stitching. No valid geometry permits one adaptive repair/model+HTTP call; initial rejected attempts remain evidence. Invalid initial schemas permit one simpler repair strategy instead.
- AI combined: selects only from the validated diverse baseline/new pool; IDs retain `baseline-*`/`generated-*` provenance. A selected baseline is not an AI generation win.

Every generated geometry runs unchanged distance ±10%, start/snap/closure, restriction-flag, shape and diversity gates plus every requested anchor within100m of a segment. Model cannot override rejection. Those gates are not proof of pedestrian access, closures or safety; explicit catalog `foot/access=no/private` is excluded, missing access is unknown. Production enrichment stays disabled.

Independent evaluator uses retained park/corridor references from the earlier report. It sums each traversed segment's intersection so repeats retain distance. Park5m and named-corridor20m tolerance, unique reference coverage, path/road/vendor greenery, independently sampled repetition and unknown crossing coverage are recorded separately. Held-out park/corridor scores are never sent to planning/selection. Previously curated reference data and unequal source coverage limit generalization; Stanley discovery itself contains only seawall names. This is not a generic geographic search evaluation.

## Replay and recovery

Raw generated HTTP JSON and normalized direct adapter candidates are retained; direct originals are not captured. No raw keys/response bodies enter operational console logs. Catalogs record OSM IDs/tags/points; they are dated retained evidence, not live access assertions.

`--resume` is an operator recovery path: first retain the complete initial `results.json` as `initial-results.json`. It replays baseline/direct/initial strategy fixtures, recomputes corrected validation/selection, and records replay provenance. A fully completed repaired case is retained. Existing successful plans need matching `*-plan.json`/strategy JSON; failed schemas get one repair. Prior initial model telemetry is carried separately. This is not a zero-network replay: revised model selections and repair geometry are live. Keep logs and intermediate artifacts to account for interrupted partial model calls. Do not overwrite an unrelated run.

## Retained experiment

Local report: `/Users/brucexia/Documents/PlainstrideBenchmarks/ai-route-comparison-2026-11-28/REPORT.md`; image `comparison.png`; initial/revised accepted geometry and attempted strategies in adjacent JSON. Interpret the actual measured report before considering any product change. No promotion or deployment is authorized by this prototype.

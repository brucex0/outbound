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

## GPT context and autonomous-tool experiment

`backend/scripts/compare-chatgpt-routes.mjs` is a separate operator runner; it leaves the Gemini runner and all production transports unchanged. The approved account-supported model is `gpt-6.1-sol`, medium reasoning, default service, Responses API with `store:false`. The initial `gpt-6.2-astra` availability probe returned `model_not_found`; no silent substitution occurred. Credentials are read from existing `OPENAI_API_KEY` or the private raw-key file `~/.config/plainstride/oai.env`, never saved in artifacts.

```sh
npm run build --prefix backend
BENCHMARK_REVISION=$(git rev-parse HEAD) node backend/scripts/compare-chatgpt-routes.mjs \
  --output /path/to/fresh-private-output
/path/to/benchmark-venv/bin/python backend/scripts/report-chatgpt-routes.py /path/to/output
```

- A receives retained named-way IDs, coordinates/relative positions, available lengths and endpoint node IDs, baseline simplified geometry/extents and nearby-way evidence. Prior Central Gemini geometry is labeled as prior evidence; selecting it is not new generation. Waypoint routing honors the ordered anchors and must visit each within100m.
- B starts with only the public goal/start/preferences and generic web search, public HTTPS, response inspection, geometry check and finish tools. It receives no prior catalog or preferred provider names, including after tool calls. The model may independently discover the same services.
- Each case/arm has180s including model reasoning/search, all custom tools/errors and final validation, eight model turns and twelve network/search calls. Three public starts are fixed. Exact pre-call requests/tool schemas and context hashes, usage, actual model and tool choices are retained outside Git. Built-in search duration is included in model time; separate search duration is unavailable.
- HTTPS resolves and pins public addresses, rejects private/local addresses, manually surfaces redirects, caps responses at2MB, and permits only GET or read-only search/routing POST queries. No code execution or external account actions are exposed. Generic tool payloads never receive credentials.
- Geometry must originate in an actual tool response, then pass unchanged `generateLoops` gates. Geometry validity is separate from supported pedestrian routing semantics; unknown suitability is not a completed running-route success. Closures/access/crossings remain unknown. Known restriction classifications are retained for rejection.
- `--prepare-only` writes all context packs without model calls; `--run-prepared` only admits an unstarted matching prepared output. It is not a resume/retry mechanism for completed or interrupted runs.

The retained Nov28 output is `/Users/brucexia/Documents/PlainstrideBenchmarks/chatgpt-route-comparison-2026-11-28`. A separate sibling `...-transport-pilot` preserves the initial DNS callback defect and its model costs; availability probes are separate from route latency. Some final-model HTTP requests failed after tool validation. The one-time offline recovery command `node backend/scripts/recover-chatgpt-candidates.mjs /path/to/output` preserves original completed results and reconstructs candidates with retained live acceptance feedback or a recorded successful route-check invocation, then revalidates raw geometry with zero network calls. When the final acceptance response was not persisted, the report identifies the weaker invocation evidence and offline revalidation explicitly. It does not convert a missing final model selection into a success. Historical current/Gemini comparisons reuse earlier runs, with unequal model/context/provider budgets; this is not a controlled model-only study.

Pedestrian evidence for independently discovered `routing.openstreetmap.de/routed-foot/route/v1` is documented by the [operator](https://routing.openstreetmap.de/about.html) and [frontend mapping](https://raw.githubusercontent.com/fossgis-routing-server/osrm-frontend/master/src/leaflet_options.js). The backend prefix selects foot routing even when a conventional URL profile token says `driving`. Observe the operator's one-request/second and no-heavy-usage guidance; model turns in this bounded experiment naturally space those requests. Do not infer pedestrian support from a `foot` token sent to an arbitrary driving-only backend.

The executed script is retained as `executed-runner.mjs` with the `results.json` SHA256; later source improvements checkpoint every accepted candidate/tool result and measure failed model requests in `finally`. Those improvements were syntax/build checked without rerunning the paid experiment. Historical failed-request breakdowns explicitly retain unknown residual time rather than inventing an exact model duration. The historical recovery helper is unnecessary for newly checkpointed runs.

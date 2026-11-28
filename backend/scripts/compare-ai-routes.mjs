// Operator-only public-fixture experiment. Never imported by the API.
import {
  readFileSync,
  readdirSync,
  writeFileSync,
  mkdirSync,
  chmodSync,
  existsSync,
} from "node:fs";
import { createHash } from "node:crypto";
import { homedir } from "node:os";
import { resolve, join } from "node:path";
import { generateStructuredAI } from "../dist/services/aiReliability/structuredGeneration.js";
import { generateLoops } from "../dist/routePlanning/generateLoops.js";
import { routingProvider } from "../dist/routePlanning/hybrid.js";
import { TrailRouter } from "../dist/routePlanning/trailRouter.js";
import {
  RoutingTransport,
  providerJSON,
} from "../dist/routePlanning/transport.js";
import {
  distance,
  lineDistance,
  segmentDistance,
} from "../dist/routePlanning/domain.js";
const args = process.argv.slice(2),
  get = (k, d) => (args.includes(k) ? args[args.indexOf(k) + 1] : d);
const reference = resolve(
  get(
    "--reference",
    "/Users/brucexia/Documents/PlainstrideBenchmarks/trail-router-2026-11-26",
  ),
);
const output = resolve(
  get(
    "--output",
    "/Users/brucexia/Documents/PlainstrideBenchmarks/ai-route-comparison-2026-11-28",
  ),
);
process.umask(0o077);
if (
  !args.includes("--resume") &&
  existsSync(output) &&
  readdirSync(output).length
) {
  throw Error(
    "Output directory is not empty; use a fresh directory or --resume.",
  );
}
const save = (name, v) =>
  writeFileSync(join(output, name), JSON.stringify(v, null, 2), {
    mode: 0o600,
  });
for (const file of ["ors.env", "routes.env"]) {
  const p = join(homedir(), ".config/plainstride", file);
  if (existsSync(p)) process.loadEnvFile(p);
}
process.env.ROUTE_HYBRID_ENABLED = "true";
process.env.ROUTE_ENRICHMENT_ENABLED = "false";
process.env.TRAIL_ROUTER_BASE_URL ||= "https://trailrouter.com";
const model = get("--model", "gemini-3.8-flash");
if (!model.startsWith("gemini-"))
  throw Error("This experiment supports existing Gemini transport only");
const connection = {
  project: process.env.GEMINI_VERTEX_PROJECT_ID || "outbound-494602",
  location: process.env.GEMINI_VERTEX_LOCATION || "global",
  ...(process.env.GEMINI_API_KEY ? { apiKey: process.env.GEMINI_API_KEY } : {}),
};
const manifest = JSON.parse(
  readFileSync(join(reference, "data/cases.json")),
).cases.filter((c) => ["stanley", "golden", "central"].includes(c.id));
const files = {
  stanley: ["stanley.json", "stanley-park-boundary.json"],
  golden: [
    "osm-golden-east.json",
    "osm-golden-west.json",
    "osm-golden-northwest.json",
  ],
  central: ["osm-central-south.json", "osm-central-north.json"],
};
const previous =
  args.includes("--resume") && existsSync(join(output, "initial-results.json"))
    ? JSON.parse(readFileSync(join(output, "initial-results.json")))
    : null;
const resumed =
  args.includes("--resume") && existsSync(join(output, "results.json"))
    ? JSON.parse(readFileSync(join(output, "results.json")))
    : null;
// Validate retained identity before changing output or making any live call.
const fixedFixtures = {
  stanley: [-123.134898, 49.3011, 10000],
  golden: [-122.4607, 37.7719, 8000],
  central: [-73.9779, 40.7687, 10000],
};
if (
  manifest.length !== 3 ||
  new Set(manifest.map((c) => c.id)).size !== 3 ||
  manifest.some(
    (c) =>
      JSON.stringify([...c.coordinates, c.target_m]) !==
      JSON.stringify(fixedFixtures[c.id]),
  )
) {
  throw Error(
    "Reference does not match the three fixed public benchmark intents.",
  );
}
if (args.includes("--resume")) {
  if (!previous || !resumed)
    throw Error("Resume requires initial-results.json and results.json.");
  if (
    previous.cases?.length !== 3 ||
    new Set(previous.cases.map((c) => c.id)).size !== 3
  ) {
    throw Error(
      "Resume initial ledger must contain the three fixed public cases.",
    );
  }
  for (const retained of [previous, resumed]) {
    if (
      typeof retained.reference !== "string" ||
      resolve(retained.reference) !== reference ||
      retained.model !== model ||
      !Array.isArray(retained.cases)
    ) {
      throw Error(
        "Resume identity mismatch: reference or model differs from retained run.",
      );
    }
    for (const c of retained.cases) {
      const fixed = fixedFixtures[c.id];
      if (
        !fixed ||
        c.request?.start?.longitude !== fixed[0] ||
        c.request?.start?.latitude !== fixed[1] ||
        c.request?.targetDistanceM !== fixed[2] ||
        c.request?.activityType !== "running" ||
        c.request?.shape !== "loop" ||
        c.request?.variationSeed !== 271128 ||
        c.request?.via
      ) {
        throw Error(
          "Resume identity mismatch: retained public fixture intent differs.",
        );
      }
    }
  }
}
mkdirSync(output, { recursive: true, mode: 0o700 });
chmodSync(output, 0o700);
const summary = {
  scriptSHA256: createHash("sha256")
    .update(readFileSync(new URL(import.meta.url)))
    .digest("hex"),
  resumedFrom: previous?.completedAt || null,
  priorModelCalls: resumed?.priorModelCalls || previous?.modelCalls || [],
  actualExperimentTotals: resumed?.actualExperimentTotals,
  startedAt: new Date().toISOString(),
  sourceRevision: process.env.BENCHMARK_REVISION || "working-tree",
  model,
  connectionSource: connection.apiKey
    ? "existing API key"
    : "Vertex application default credentials",
  modelCalls: resumed?.modelCalls || [],
  cases: [],
  budgets: {
    cases: 3,
    currentHTTPPerCase: 6,
    directHTTPPerCase: 1,
    newAIHTTPPerCase: 4,
    modelCallsPerCase: 4,
    modelAttemptsPerCall: 1,
    modelDeadlineMs: 45000,
    maxOutputTokens: 3000,
  },
  reference,
  notes: [
    "Retained Nov26 OSM: stale bounded discovery, no live access/safety guarantee.",
    "Provider-only production ranking and unchanged geometry acceptance; no DB/page store.",
    "AI receives named-way catalog and measured geometry/provider evidence, never held-out corridor or park scores.",
    "AI gets three extra routing calls and model latency: unequal exploration budget.",
  ],
};
async function ai(cid, stage, prompt, validate) {
  const started = Date.now(),
    record = { cid, stage, requestedModel: model, attempts: 1, retries: 0 };
  summary.modelCalls.push(record);
  try {
    const r = await generateStructuredAI({
      operation: "assistant",
      model,
      connection,
      deadlineMilliseconds: 45000,
      policy: { fallbackModel: null, primaryAttempts: 1, circuit: false },
      parameters: {
        contents: prompt,
        config: {
          responseMimeType: "application/json",
          temperature: 0,
          maxOutputTokens: 3000,
        },
      },
      validate: (r) => {
        record.finishReason = r.candidates?.[0]?.finishReason;
        record.usage = r.usageMetadata;
        try {
          return validate(JSON.parse(r.text));
        } catch (error) {
          record.validationStage =
            error instanceof SyntaxError
              ? "json"
              : [
                    "strategies",
                    "ungrounded anchors",
                    "ungrounded repair",
                    "invalid ID",
                  ].includes(error.message)
                ? error.message
                : "schema";
          throw error;
        }
      },
    });
    Object.assign(record, {
      outcome: "success",
      actualModel: r.model,
      elapsedMs: Date.now() - started,
      usage: r.response.usageMetadata,
    });
    save(`${cid}-${stage}.json`, r.value);
    return r.value;
  } catch (e) {
    Object.assign(record, {
      outcome: "failure",
      category: e.category || e.name,
      validation: e.validation,
      status: e.status,
      elapsedMs: Date.now() - started,
    });
    return null;
  }
}
function catalog(c) {
  const els = new Map();
  for (const f of files[c.id])
    for (const e of JSON.parse(readFileSync(join(reference, "reference", f)))
      .elements)
      els.set(`${e.type}/${e.id}`, e);
  const nodes = new Map(
    [...els.values()]
      .filter((e) => e.type === "node")
      .map((e) => [e.id, [e.lon, e.lat]]),
  );
  const groups = new Map();
  for (const e of els.values()) {
    const t = e.tags || {};
    if (
      e.type !== "way" ||
      !t.name ||
      !t.highway ||
      ["no", "private"].includes(t.foot) ||
      ["no", "private"].includes(t.access)
    )
      continue;
    const coords =
      e.geometry?.map((p) => [p.lon, p.lat]) ||
      e.nodes?.map((n) => nodes.get(n));
    if (
      !coords ||
      coords.some((p) => !p) ||
      (e.nodes && coords.length !== e.nodes.length)
    )
      continue;
    const mid = coords[Math.floor(coords.length / 2)],
      p = { longitude: mid[0], latitude: mid[1] };
    if (distance(p, c.start) > c.targetDistanceM / 2.1) continue;
    const row = {
      id: `way/${e.id}`,
      name: t.name,
      highway: t.highway,
      foot: t.foot || "unknown",
      access: t.access || "unknown",
      point: p,
      northM: Math.round((p.latitude - c.start.latitude) * 111195),
      eastM: Math.round(
        (p.longitude - c.start.longitude) *
          111195 *
          Math.cos((c.start.latitude * Math.PI) / 180),
      ),
    };
    if (!groups.has(t.name)) groups.set(t.name, []);
    groups.get(t.name).push(row);
  }
  const result = [];
  for (const rows of groups.values()) {
    rows.sort((a, b) => a.northM - b.northM || a.eastM - b.eastM);
    for (let i = 0; i < Math.min(10, rows.length); i++)
      result.push(
        rows[Math.floor((i * rows.length) / Math.min(10, rows.length))],
      );
  }
  return result.slice(0, 180);
}
async function validatePool(request, routes) {
  let done = false;
  return generateLoops(
    request,
    {
      name: "retained-pool",
      generateBatch: async () => (done ? [] : ((done = true), routes)),
    },
    new AbortController().signal,
    30,
  );
}
function evidence(routes) {
  return routes.map((r, i) => ({
    id: r.experimentId || String(i),
    distanceM: Math.round(r.distanceM),
    pathFraction: r.quality?.pathFraction ?? null,
    roadFraction: r.quality?.roadFraction ?? null,
    greenScore: r.quality?.trailRouterGreenScore ?? null,
    provider: r.provenance?.provider,
    qualityCoverage: r.quality?.coverage ?? "unknown",
    name: r.provenance?.trailName ?? null,
    repetition: repetition(r.points),
  }));
}
function cellsFor(points, reference) {
  const result = [];
  const cell = (p) =>
    `${Math.floor(((p.longitude - reference.longitude) * 111320 * Math.cos((reference.latitude * Math.PI) / 180)) / 50)},${Math.floor(((p.latitude - reference.latitude) * 111320) / 50)}`;
  let carried = 0;
  result.push(cell(points[0]));
  for (let i = 1; i < points.length; i++) {
    const length = distance(points[i - 1], points[i]);
    for (let at = 25 - carried; at <= length; at += 25) {
      const t = at / length,
        key = cell({
          latitude:
            points[i - 1].latitude +
            t * (points[i].latitude - points[i - 1].latitude),
          longitude:
            points[i - 1].longitude +
            t * (points[i].longitude - points[i - 1].longitude),
        });
      if (result.at(-1) !== key) result.push(key);
    }
    carried = (carried + length) % 25;
  }
  return result;
}
function repetition(points) {
  const cells = cellsFor(points, points[0]);
  return 1 - new Set(cells).size / Math.max(1, cells.length);
}
async function directOrdered(request, raw) {
  const accepted = [];
  for (const route of raw) {
    const valid = await validatePool(request, [route]);
    if (!valid.length) continue;
    const cells = new Set(cellsFor(route.points, request.start));
    if (
      accepted.some(
        (old) =>
          [...cells].filter((c) => old.cells.has(c)).length /
            Math.max(1, Math.min(cells.size, old.cells.size)) >
          0.8,
      )
    )
      continue;
    accepted.push({ route: valid[0], cells });
  }
  return accepted.map((r) => r.route);
}
for (const fixture of manifest) {
  const completed = resumed?.cases.find(
    (c) => c.id === fixture.id && c.finalized === true,
  );
  if (completed) {
    summary.cases.push(completed);
    continue;
  }
  const startTime = Date.now(),
    request = {
      start: {
        longitude: fixture.coordinates[0],
        latitude: fixture.coordinates[1],
      },
      targetDistanceM: fixture.target_m,
      activityType: "running",
      shape: "loop",
      variationSeed: 271128,
    };
  const row = {
    id: fixture.id,
    name: fixture.name,
    request,
    arms: {},
    plans: [],
  };
  summary.cases.push(row);
  const cat = catalog({ ...request, id: fixture.id });
  save(`${fixture.id}-catalog.json`, cat);
  const prior = previous?.cases.find((c) => c.id === fixture.id);
  let p = routingProvider(new AbortController().signal),
    t = Date.now();
  try {
    row.arms.current = prior
      ? { ...prior.arms.current, replayedFrom: previous.startedAt }
      : {
          routes: await generateLoops(
            request,
            p,
            new AbortController().signal,
            6,
          ),
        };
  } catch (e) {
    row.arms.current = {
      routes: [],
      failure: e.category || e.name,
      status: e.status,
    };
  }
  Object.assign(row.arms.current, {
    httpCalls: prior ? prior.arms.current.httpCalls : p.remoteCalls,
    elapsedMs: prior ? prior.arms.current.elapsedMs : Date.now() - t,
  });
  const transport = new RoutingTransport(new AbortController().signal, 1),
    tr = new TrailRouter(transport, process.env.TRAIL_ROUTER_BASE_URL);
  t = Date.now();
  try {
    const raw = prior
      ? JSON.parse(readFileSync(join(output, `${fixture.id}-direct-raw.json`)))
      : await tr.generateBatch(request, 0, transport.signal);
    save(`${fixture.id}-direct-raw.json`, raw);
    const valid = await directOrdered(request, raw);
    valid.sort(
      (a, b) =>
        a.quality.trailRouterRecommendationRank -
        b.quality.trailRouterRecommendationRank,
    );
    row.arms.direct = { routes: valid, rawCount: raw.length };
  } catch (e) {
    row.arms.direct = {
      routes: [],
      failure: e.category || e.name,
      status: e.status,
    };
  }
  Object.assign(row.arms.direct, {
    httpCalls: prior ? prior.arms.direct.httpCalls : transport.calls,
    elapsedMs: prior ? prior.arms.direct.elapsedMs : Date.now() - t,
    ...(prior ? { replayedFrom: previous.startedAt } : {}),
  });
  const baseline = [
    ...row.arms.current.routes.slice(0, 3),
    ...row.arms.direct.routes.slice(0, 3),
  ].map((r, i) => ({ ...r, experimentId: `baseline-${i}` }));
  const objective =
    "Choose attractive continuous running loops with low repetition and little road exposure using only supplied evidence. Unknown crossing/access data is not safety evidence. Do not invent locations or claim safety.";
  const pick = async (stage, pool) => {
    if (!pool.length) return null;
    return ai(
      fixture.id,
      stage,
      `${objective} Select one valid candidate, returning JSON {"id":"supplied ID","reason":"short evidence-based reason"}. All candidates pass geometry gates. Evidence: ${JSON.stringify(evidence(pool))}`,
      (v) => {
        if (
          !pool.some((r) => r.experimentId === v.id) ||
          typeof v.reason !== "string"
        )
          throw Error("invalid ID");
        return v;
      },
    );
  };
  const rerank = await pick("rerank", baseline);
  row.arms.aiRerank = {
    routes: rerank ? baseline.filter((r) => r.experimentId === rerank.id) : [],
    selection: rerank,
    offeredCandidateIds: baseline.map((r) => r.experimentId),
    httpCalls: 0,
  };
  let plan = prior
    ? existsSync(join(output, `${fixture.id}-plan.json`))
      ? JSON.parse(readFileSync(join(output, `${fixture.id}-plan.json`)))
      : { strategies: [] }
    : await ai(
        fixture.id,
        "plan",
        `${objective} Public start ${fixture.name}, target ${request.targetDistanceM}m. Grounded nearby named OSM way midpoint catalog follows. Coordinates are tool-owned; use IDs only. Return JSON {"strategies":[{"anchorIds":["way/ID",...],"reason":"..."},...]}, exactly three different ordered circuits of 3 to 8 distinct anchors, start and return handled by tool. Order anchors to form a spatial circuit with perimeter close to target, use named trails/park paths; avoid detours and backtracking. Each anchor must be visited. Catalog (east/north meters relative to public start): ${JSON.stringify(cat.map(({ point, ...r }) => r))}`,
        (v) => {
          if (!Array.isArray(v.strategies) || v.strategies.length !== 3)
            throw Error("strategies");
          for (const s of v.strategies)
            if (
              !Array.isArray(s.anchorIds) ||
              s.anchorIds.length < 3 ||
              s.anchorIds.length > 8 ||
              new Set(s.anchorIds).size !== s.anchorIds.length ||
              s.anchorIds.some((id) => !cat.some((r) => r.id === id))
            )
              throw Error("ungrounded anchors");
          return v;
        },
      );
  plan ||= { strategies: [] };
  const generated = [];
  t = Date.now();
  let calls = 0;
  if (plan && !plan.strategies.length) {
    const repaired = await ai(
      fixture.id,
      "repair",
      `${objective} Previous planning produced invalid structured output, so no geometry was attempted. Return ONE grounded strategy JSON {"anchorIds":[3 to 8 existing way IDs],"reason":"short"}. Target ${request.targetDistanceM}m. Catalog ${JSON.stringify(cat.map(({ point, ...r }) => r))}`,
      (v) => {
        if (
          !Array.isArray(v.anchorIds) ||
          v.anchorIds.length < 3 ||
          v.anchorIds.length > 8 ||
          new Set(v.anchorIds).size !== v.anchorIds.length ||
          v.anchorIds.some((id) => !cat.some((r) => r.id === id))
        )
          throw Error("ungrounded repair");
        return v;
      },
    );
    if (repaired) plan.strategies.push({ ...repaired, repair: true });
  }

  for (const [index, strategy] of (plan?.strategies || []).entries()) {
    const anchors = strategy.anchorIds.map(
        (id) => cat.find((r) => r.id === id).point,
      ),
      coords = [request.start, ...anchors, request.start];
    const attempt = { ...strategy, index, rawCount: 0, validCount: 0 };
    row.plans.push(attempt);
    const tx = new RoutingTransport(new AbortController().signal, 1);
    try {
      const url = new URL(
        `${process.env.TRAIL_ROUTER_BASE_URL}/ors/experimentalroutes`,
      );
      Object.entries({
        coordinates: coords
          .map((p) => `${p.longitude},${p.latitude}`)
          .join("|"),
        roundtrip: "false",
        target_distance: "0",
        green_preference: "0.8",
        hills_preference: "0",
        avoid_repetition: "true",
        route_count: "1",
        output: "json",
      }).forEach(([k, v]) => url.searchParams.set(k, v));
      const raw =
        prior && !strategy.repair && index < 3
          ? JSON.parse(
              readFileSync(
                join(output, `${fixture.id}-strategy-${index}-raw.json`),
              ),
            )
          : await providerJSON(await tx.fetch(url));
      save(`${fixture.id}-strategy-${index}-raw.json`, raw);
      const routes = (raw.routes || []).map((r) => {
        const types = r.wayTypes || {},
          points = r.geometry.coordinates.map((p) => ({
            longitude: p[0],
            latitude: p[1],
          }));
        return {
          points,
          distanceM: lineDistance(points),
          attribution: "Trail Router | © OpenStreetMap contributors",
          provenance: {
            provider: "trailrouter",
            canonical: false,
            attribution: "Trail Router | © OpenStreetMap contributors",
          },
          quality: {
            policyVersion: "hybrid-v1",
            algorithmVersion: "provider-only-v1",
            coverage: "unknown",
            coverageFraction: 0,
            confidence: "unknown",
            surfaceEvidence: "provider",
            ...(r.wayTypes
              ? {
                  pathFraction:
                    ((types.footway || 0) +
                      (types.cycleway || 0) +
                      (types.path || 0)) /
                    100,
                  roadFraction: ((types.road || 0) + (types.street || 0)) / 100,
                }
              : {}),
            ...(Number.isFinite(r.greenScore)
              ? { trailRouterGreenScore: r.greenScore }
              : {}),
            restricted: Object.entries(types).some(
              ([k, v]) => /ferry|motorway|restricted/.test(k) && v > 0,
            ),
          },
        };
      });
      attempt.replayed = !!(prior && !strategy.repair && index < 3);
      attempt.rawCount = routes.length;
      attempt.rawDistancesM = routes.map((r) => Math.round(r.distanceM));
      const anchored = routes.filter((r) =>
        anchors.every((a) =>
          r.points
            .slice(1)
            .some((b, i) => segmentDistance(a, r.points[i], b) <= 100),
        ),
      );
      attempt.anchorRejected = routes.length - anchored.length;
      const valid = await validatePool(request, anchored);
      attempt.validCount = valid.length;
      attempt.geometryOrDiversityRejected = anchored.length - valid.length;
      generated.push(
        ...valid.map((r, j) => ({
          ...r,
          experimentId: `generated-${index}-${j}`,
        })),
      );
    } catch (e) {
      attempt.failure = e.category || e.name;
      attempt.status = e.status;
    }
    calls += tx.calls;
    if (index === 2 && !generated.length) {
      const repaired = await ai(
        fixture.id,
        "repair",
        `${objective} Your three grounded circuits failed geometry acceptance. Target ${request.targetDistanceM}m ±10%. Failures: ${JSON.stringify(row.plans)}. Return ONE repaired strategy JSON {"anchorIds":[3 to 8 existing way IDs],"reason":"..."}. Adjust circuit extent using measured route distances, preserving low repetition. Catalog: ${JSON.stringify(cat.map(({ point, ...r }) => r))}`,
        (v) => {
          if (
            !Array.isArray(v.anchorIds) ||
            v.anchorIds.length < 3 ||
            v.anchorIds.length > 8 ||
            new Set(v.anchorIds).size !== v.anchorIds.length ||
            v.anchorIds.some((id) => !cat.some((r) => r.id === id))
          )
            throw Error("ungrounded repair");
          return v;
        },
      );
      if (repaired) plan.strategies.push(repaired);
    }
  }
  const diverse = await validatePool(request, generated);
  row.arms.aiGenerated = {
    routes: diverse,
    httpCalls: calls,
    replayedHTTPCalls: prior ? prior.plans.length : 0,
    elapsedMs: Date.now() - t,
  };
  const pool = await validatePool(request, [...baseline, ...diverse]);
  const selection = await pick("select", pool);
  row.arms.aiCombined = {
    routes: selection
      ? pool.filter((r) => r.experimentId === selection.id)
      : [],
    selection,
    offeredCandidateIds: pool.map((r) => r.experimentId),
    httpCalls: 0,
  };
  row.elapsedMs = Date.now() - startTime;
  row.finalized = true;
  save("results.json", summary);
  console.info("comparison_case_complete", {
    case: fixture.id,
    counts: Object.fromEntries(
      Object.entries(row.arms).map(([a, v]) => [a, v.routes.length]),
    ),
    elapsedMs: row.elapsedMs,
  });
}
summary.completedAt = new Date().toISOString();
save("results.json", summary);

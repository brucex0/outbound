// Operator-only public experiment; never imported by application code.
import {
  readFileSync,
  writeFileSync,
  mkdirSync,
  readdirSync,
  existsSync,
} from "node:fs";
import { createHash } from "node:crypto";
import { homedir } from "node:os";
import { resolve, join } from "node:path";
import { lookup } from "node:dns/promises";
import https from "node:https";
import { isIP } from "node:net";
import { generateLoops } from "../dist/routePlanning/generateLoops.js";
import {
  lineDistance,
  distance,
  segmentDistance,
  validGeometry,
} from "../dist/routePlanning/domain.js";
const args = process.argv.slice(2),
  arg = (k, d) => (args.includes(k) ? args[args.indexOf(k) + 1] : d);
const priorDir = resolve(
  arg(
    "--prior",
    "/Users/brucexia/Documents/PlainstrideBenchmarks/ai-route-comparison-2026-11-28",
  ),
);
const output = resolve(
  arg(
    "--output",
    "/Users/brucexia/Documents/PlainstrideBenchmarks/chatgpt-route-comparison-2026-11-28",
  ),
);
const model = arg("--model", "gpt-6.1-sol");
if (model !== "gpt-6.1-sol")
  throw Error(
    "Only explicitly approved account model gpt-6.1-sol is supported.",
  );
process.umask(0o077);
if (existsSync(output) && readdirSync(output).length) {
  if (!args.includes("--run-prepared"))
    throw Error("Use a fresh output directory or explicit --run-prepared.");
  const old = JSON.parse(readFileSync(join(output, "results.json")));
  if (
    old.model !== model ||
    old.priorDir !== priorDir ||
    old.cases.some((c) => Object.keys(c.arms).length)
  )
    throw Error("Prepared run identity mismatch or already started.");
}
mkdirSync(output, { recursive: true, mode: 0o700 });
const save = (n, v) => {
  const s = JSON.stringify(v, null, 2);
  writeFileSync(join(output, n), s, { mode: 0o600 });
  return createHash("sha256").update(s).digest("hex");
};
const hash = (s) => createHash("sha256").update(s).digest("hex");
const keyFile = join(homedir(), ".config/plainstride/oai.env");
const secret =
  process.env.OPENAI_API_KEY || readFileSync(keyFile, "utf8").trim();
if (!secret.startsWith("sk-"))
  throw Error(
    "Expected existing raw OpenAI key or OPENAI_API_KEY environment.",
  );
process.env.ROUTE_ENRICHMENT_ENABLED = "false";
const prior = JSON.parse(readFileSync(join(priorDir, "results.json")));
const fixtures = {
  golden: [-122.4607, 37.7719, 8000],
  stanley: [-123.134898, 49.3011, 10000],
  central: [-73.9779, 40.7687, 10000],
};
const result = {
  startedAt: new Date().toISOString(),
  sourceRevision: process.env.BENCHMARK_REVISION || "working-tree",
  scriptSHA256: hash(readFileSync(new URL(import.meta.url))),
  model,
  reasoning: { effort: "medium" },
  serviceTier: "default",
  reference: prior.reference,
  priorDir,
  priorResultsSHA256: hash(readFileSync(join(priorDir, "results.json"))),
  budgets: {
    armMs: 180000,
    modelTurns: 8,
    networkCalls: 12,
    maxOutputTokens: 4000,
  },
  cases: [],
};
const fn = (
  name,
  description,
  properties,
  required = Object.keys(properties),
) => ({
  type: "function",
  name,
  description,
  strict: true,
  parameters: {
    type: "object",
    properties,
    required,
    additionalProperties: false,
  },
});
const str = { type: "string" };
const commonTools = [
  { type: "web_search" },
  fn(
    "public_http",
    "Read a public HTTPS resource or send a read-only search/routing query. GET or POST only; no messaging, account changes or purchases. Response bodies are retained; returned geometry arrays receive route handles. No credentials in arguments.",
    {
      url: str,
      method: { type: "string", enum: ["GET", "POST"] },
      body: { type: ["string", "null"] },
    },
  ),
  fn(
    "inspect_response",
    "Inspect a retained public response by JSON pointer; no code execution.",
    { responseId: str, pointer: str },
  ),
  fn(
    "check_route",
    "Validate an actual geometry handle from a tool response against start, distance, closure and repetition gates. Returns measured feedback. Hand-drawn coordinates cannot be submitted.",
    { handle: str },
  ),
  fn(
    "finish",
    "Finish with a validated route handle or null and concise evidence/limitations.",
    { handle: { type: ["string", "null"] }, reason: str },
  ),
];
const aTools = [
  ...commonTools,
  fn(
    "connected_circuit",
    "Calculate connected point-to-point running geometry using 3–8 supplied grounded anchor IDs in order, starting/ending at the fixed start. Trail Router roundtrip ignores anchors; this tool uses direct routing to honor order. Distances are measured, not guessed.",
    { anchorIds: { type: "array", items: str, minItems: 3, maxItems: 8 } },
  ),
];
const objective =
  "Find a pleasant coherent pedestrian/running loop from this exact public start. Distance within ±10%; both ends within50m of start; closure within100m; low repetition. Prefer nearby parks, waterfront and trails over roads. Access, closures, pedestrian permissions and crossings may be unknown; never claim safety from missing data. Use actual connected route geometry obtained from tools; finish with a checked handle or an honest failure. You have180s,8model turns,12network/search calls. Research and choose your tools as needed. No arbitrary code execution, external messages, publishing, purchases or account/data changes.";
// B has a fresh independent input and generic tools: no A context or provider hints.
function context(c, arm) {
  const basic = {
    name: c.name,
    start: c.request.start,
    targetDistanceM: c.request.targetDistanceM,
    preferences:
      "pleasant parks/waterfront/trails, low road exposure and low repetition",
  };
  if (arm === "B")
    return {
      instructions: objective,
      input: [{ role: "user", content: JSON.stringify(basic) }],
      tools: commonTools,
    };
  const catalog = JSON.parse(
    readFileSync(join(priorDir, `${c.id}-catalog.json`)),
  );
  const baseline = [
    ...c.arms.current.routes.slice(0, 3),
    ...c.arms.direct.routes.slice(0, 3),
  ].map((r, i) => ({
    handle: `prior-${i}`,
    origin: "prior provider baseline (not new generation)",
    ...evidence(r, catalog),
  }));
  const previous =
    c.id === "central"
      ? c.arms.aiGenerated.routes.slice(0, 1).map((r) => ({
          handle: "prior-gemini-central",
          origin:
            "PRIOR Gemini geometry; selecting this is not a new GPT generation win",
          retainedWayTypes:
            JSON.parse(
              readFileSync(join(priorDir, "central-strategy-0-raw.json")),
            ).routes?.[0]?.wayTypes || null,
          ...evidence(r, catalog),
        }))
      : [];
  return {
    instructions:
      objective +
      " Grounded experiment: use named IDs only for waypoint circuits. Retained catalog is incomplete/stale Nov26 map evidence. Tool returns actual geometry and measured distance; a failed schema or wrong-distance candidate should lead to measured correction, not an invented route. Held-out benchmark evaluation is intentionally unavailable.",
    input: [
      {
        role: "user",
        content: JSON.stringify({
          ...basic,
          context: {
            catalog,
            baseline,
            previous,
            geographicContext: grounding(c, catalog),
            limitations:
              "Catalog points are way midpoints, not verified junctions. Way lengths/topology may be absent. Trail Router ten-route roundtrip ignores anchors; connected_circuit honors ordered anchors. Prior experiments produced wrong-distance routes and malformed structured plans; validate feedback before finishing. No crossing or access guarantees.",
          },
        }),
      },
    ],
    tools: aTools,
  };
}
function grounding(c, cat) {
  const dir = join(prior.reference, "reference");
  const sources = {
    stanley: ["stanley.json", "stanley-park-boundary.json"],
    golden: [
      "osm-golden-east.json",
      "osm-golden-west.json",
      "osm-golden-northwest.json",
    ],
    central: ["osm-central-south.json", "osm-central-north.json"],
  }[c.id];
  const wanted = new Set(cat.map((x) => x.id));
  const out = [];
  for (const file of sources) {
    const raw = JSON.parse(readFileSync(join(dir, file)));
    const nodes = new Map(
      (raw.elements || [])
        .filter((x) => x.type === "node")
        .map((x) => [x.id, [x.lon, x.lat]]),
    );
    for (const e of raw.elements || []) {
      if (e.type !== "way" || !wanted.has(`way/${e.id}`)) continue;
      const coords =
        e.geometry?.map((p) => [p.lon, p.lat]) ||
        e.nodes?.map((n) => nodes.get(n));
      if (!coords || coords.some((p) => !p)) continue;
      out.push({
        id: `way/${e.id}`,
        lengthM: Math.round(
          lineDistance(
            coords.map((p) => ({ longitude: p[0], latitude: p[1] })),
          ),
        ),
        endpointNodeIds: e.nodes ? [e.nodes[0], e.nodes.at(-1)] : null,
        geometry: coords.filter(
          (_, i) => i % Math.max(1, Math.floor(coords.length / 30)) === 0,
        ),
      });
    }
  }
  return {
    source:
      "Retained Nov26 named-way discovery only; no held-out scores/boundaries used",
    ways: out,
  };
}
function evidence(r, cat) {
  const sample = r.points.filter(
    (_, i) => i % Math.max(1, Math.floor(r.points.length / 100)) === 0,
  );
  return {
    distanceM: Math.round(r.distanceM),
    geometrySimplified: sample,
    extent: [
      Math.min(...r.points.map((p) => p.longitude)),
      Math.min(...r.points.map((p) => p.latitude)),
      Math.max(...r.points.map((p) => p.longitude)),
      Math.max(...r.points.map((p) => p.latitude)),
    ],
    quality: r.quality,
    nearbyNamedWays: cat
      .filter((a) =>
        r.points
          .slice(1)
          .some((p, i) => segmentDistance(a.point, r.points[i], p) < 100),
      )
      .map((a) => ({ id: a.id, name: a.name }))
      .slice(0, 40),
  };
}
// Reject all non-public address families; pin the DNS-resolved address in HTTPS lookup.
function publicIP(ip) {
  if (isIP(ip) === 6)
    return !/^(::|fc|fd|fe[89ab]|ff)/i.test(ip) && !ip.includes(".");
  if (isIP(ip) !== 4) return false;
  const [a, b] = ip.split(".").map(Number);
  return !(
    a === 0 ||
    a === 10 ||
    a === 127 ||
    a >= 224 ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 100 && b >= 64 && b <= 127) ||
    (a === 198 && (b === 18 || b === 19))
  );
}
async function publicHTTP(url, method, body, signal) {
  const u = new URL(url);
  if (
    u.protocol !== "https:" ||
    (u.port && u.port !== "443") ||
    u.username ||
    u.password ||
    u.hostname === "localhost"
  )
    throw Error("public_https_only");
  const ips = await lookup(u.hostname, { all: true });
  if (!ips.length || ips.some((x) => !publicIP(x.address)))
    throw Error("private_address_rejected");
  const pinned = ips[0];
  return new Promise((yes, no) => {
    const req = https.request(
      u,
      {
        method,
        signal,
        lookup: (_h, options, cb) =>
          options.all
            ? cb(null, [pinned])
            : cb(null, pinned.address, pinned.family),
        headers: {
          "User-Agent": "Plainstride-public-route-experiment/1.0",
          ...(method === "POST"
            ? {
                "Content-Type": body?.trim().startsWith("{")
                  ? "application/json"
                  : "application/x-www-form-urlencoded",
              }
            : {}),
        },
      },
      (r) => {
        let data = "",
          bytes = 0;
        r.on("data", (c) => {
          bytes += c.length;
          if (bytes > 2000000) {
            req.destroy(Error("response_size_cap"));
            return;
          }
          data += c;
        });
        r.on("end", () =>
          yes({
            status: r.statusCode,
            contentType: r.headers["content-type"],
            body: data,
            redirect: r.headers.location || null,
          }),
        );
      },
    );
    req.on("error", no);
    req.end(method === "POST" ? body || "" : undefined);
  });
}
for (const id of ["golden", "stanley", "central"]) {
  const c = prior.cases.find((c) => c.id === id),
    f = fixtures[id];
  if (
    !c ||
    JSON.stringify([
      c.request.start.longitude,
      c.request.start.latitude,
      c.request.targetDistanceM,
    ]) !== JSON.stringify(f)
  )
    throw Error("Public fixture mismatch");
  const row = {
    id,
    name: c.name,
    request: c.request,
    historical: {
      current: c.arms.current,
      geminiGenerated: c.arms.aiGenerated,
      geminiCombined: c.arms.aiCombined,
    },
    arms: {},
  };
  result.cases.push(row);
  for (const arm of ["A", "B"]) {
    const pack = context(c, arm);
    save(`${id}-${arm}-context.json`, pack);
  }
}
save("results.json", result);
if (args.includes("--prepare-only")) {
  console.log(JSON.stringify({ outcome: "prepared", output }));
  process.exit(0);
}
for (const row of result.cases) {
  const c = prior.cases.find((c) => c.id === row.id);
  for (const arm of ["A", "B"]) {
    const pack = context(c, arm),
      start = Date.now(),
      deadline = AbortSignal.timeout(180000),
      ledger = {
        routes: [],
        modelCalls: [],
        toolCalls: [],
        firstValidMs: null,
        networkCalls: 0,
        outcome: "incomplete",
      };
    row.arms[arm] = ledger;
    const handles = new Map(),
      responses = new Map(),
      valid = new Map();
    let serial = 0,
      done = false;
    const catalog =
      arm === "A"
        ? JSON.parse(readFileSync(join(priorDir, `${row.id}-catalog.json`)))
        : [];
    if (arm === "A") {
      [
        ...c.arms.current.routes.slice(0, 3),
        ...c.arms.direct.routes.slice(0, 3),
      ].forEach((r, i) =>
        handles.set(`prior-${i}`, { route: r, origin: "prior baseline" }),
      );
      if (row.id === "central" && c.arms.aiGenerated.routes[0])
        handles.set("prior-gemini-central", {
          route: c.arms.aiGenerated.routes[0],
          origin: "prior Gemini",
        });
    }
    function collect(value, origin, path = "") {
      const found = [];
      function visit(x, p, depth, metadata = {}) {
        if (depth > 15 || !x || typeof x !== "object") return;
        if (
          x.type === "LineString" &&
          Array.isArray(x.coordinates) &&
          x.coordinates.every(
            (p) =>
              Array.isArray(p) && p.length >= 2 && p.every(Number.isFinite),
          )
        ) {
          const points = x.coordinates.map((p) => ({
            longitude: p[0],
            latitude: p[1],
          }));
          if (validGeometry(points)) {
            const handle = `route-${++serial}`;
            handles.set(handle, {
              route: {
                points,
                distanceM: lineDistance(points),
                attribution: origin,
                quality: {
                  policyVersion: "hybrid-v1",
                  algorithmVersion: "provider-only-v1",
                  coverage: "unknown",
                  coverageFraction: 0,
                  confidence: "unknown",
                  restricted: Object.entries(metadata.wayTypes || {}).some(
                    ([k, v]) =>
                      /ferry|motorway|restricted/.test(k) &&
                      typeof v === "number" &&
                      v > 0,
                  ),
                  ...(metadata.wayTypes
                    ? {
                        pathFraction: Math.min(
                          1,
                          ((metadata.wayTypes.footway || 0) +
                            (metadata.wayTypes.cycleway || 0) +
                            (metadata.wayTypes.path || 0)) /
                            100,
                        ),
                        roadFraction: Math.min(
                          1,
                          ((metadata.wayTypes.road || 0) +
                            (metadata.wayTypes.street || 0)) /
                            100,
                        ),
                      }
                    : {}),
                },
              },
              origin,
              path: p,
            });
            found.push({
              handle,
              points: points.length,
              distanceM: Math.round(lineDistance(points)),
              sourcePath: p,
            });
          }
          return;
        }
        if (Array.isArray(x)) {
          x.slice(0, 100).forEach((v, i) => visit(v, `${p}/${i}`, depth + 1));
        } else
          for (const [k, v] of Object.entries(x))
            visit(v, `${p}/${k}`, depth + 1, x);
      }
      visit(value, path, 0);
      return found;
    }
    async function check(handle) {
      const found = handles.get(handle);
      if (!found) throw Error("unknown_geometry_handle");
      if (found.anchorRejected) throw Error("requested_anchor_not_visited");
      let sent = false;
      const routes = await generateLoops(
        row.request,
        {
          name: "operator-public-geometry",
          generateBatch: async () =>
            sent ? [] : ((sent = true), [found.route]),
        },
        deadline,
        1,
      );
      if (routes.length) {
        valid.set(handle, routes[0]);
        ledger.firstValidMs ??= Date.now() - start;
        ledger.validatedCandidates = [...valid].map(([id, route]) => ({
          handle: id,
          route,
          origin: handles.get(id).origin,
          generation: id.startsWith("prior-") ? "retained" : "new",
          runningSuitability: handles.get(id).suitability || "unverified",
          profileEvidence: handles.get(id).profileEvidence || null,
        }));
        save("results.json", result);
      }
      return {
        handle,
        accepted: !!routes.length,
        distanceM: Math.round(lineDistance(found.route.points)),
        startOffsetM: distance(found.route.points[0], row.request.start),
        endOffsetM: distance(found.route.points.at(-1), row.request.start),
        closureM: distance(found.route.points[0], found.route.points.at(-1)),
        origin: found.origin,
        runningSuitability: found.suitability || "unverified",
        access: "unknown",
        crossings: "unknown",
        ...evidence(found.route, catalog),
      };
    }
    async function network(url, method, body) {
      if (ledger.networkCalls >= 12) throw Error("network_call_cap");
      ledger.networkCalls++;
      const host = new URL(url).hostname;
      const wait = Math.max(
        0,
        (network.lastHostCalls?.get(host) || 0) + 1000 - Date.now(),
      );
      if (wait) await new Promise((resolve) => setTimeout(resolve, wait));
      network.lastHostCalls ||= new Map();
      network.lastHostCalls.set(host, Date.now());
      const raw = await publicHTTP(
        url,
        method,
        body,
        AbortSignal.any([deadline, AbortSignal.timeout(15000)]),
      );
      const responseId = `response-${responses.size + 1}`;
      let value;
      try {
        value = JSON.parse(raw.body);
      } catch {
        value = raw.body;
      }
      responses.set(responseId, value);
      save(`${row.id}-${arm}-${responseId}.json`, { url, method, ...raw });
      const geometry = collect(value, url);
      return {
        responseId,
        status: raw.status,
        redirect: raw.redirect,
        geometry,
        content:
          typeof value === "string"
            ? value.slice(0, 30000)
            : JSON.stringify(value).slice(0, 30000),
        truncated: raw.body.length > 30000,
      };
    }
    async function execute(name, a) {
      if (name === "public_http") {
        if (!["GET", "POST"].includes(a.method)) throw Error("method_rejected");
        if (
          a.method === "POST" &&
          !/rout|directions|search|query|interpreter/i.test(
            new URL(a.url).pathname,
          )
        )
          throw Error("post_requires_readonly_search_routing_path");
        const r = await network(a.url, a.method, a.body);
        const selected = new URL(a.url),
          knownWalking =
            (selected.hostname === "trailrouter.com" &&
              selected.pathname === "/ors/experimentalroutes") ||
            (selected.hostname === "routing.openstreetmap.de" &&
              selected.pathname.startsWith("/routed-foot/route/v1/"));
        const profile = knownWalking
          ? "supported"
          : /driving|car|automobile/i.test(a.url + " " + (a.body || ""))
            ? "driving-profile"
            : "unverified";
        for (const g of r.geometry) {
          handles.get(g.handle).suitability = profile;
          handles.get(g.handle).profileEvidence = knownWalking
            ? {
                selectedEndpoint: selected.origin + selected.pathname,
                source:
                  selected.hostname === "routing.openstreetmap.de"
                    ? "https://routing.openstreetmap.de/about.html"
                    : "https://trailrouter.com",
              }
            : {
                selectedEndpoint: selected.origin + selected.pathname,
                status: "pedestrian profile not established",
              };
        }
        return { ...r, runningSuitability: profile };
      }
      if (name === "inspect_response") {
        let v = responses.get(a.responseId);
        if (v === undefined) throw Error("unknown_response");
        for (const k of a.pointer.split("/").slice(1))
          v = v?.[k.replace(/~1/g, "/").replace(/~0/g, "~")];
        return { value: JSON.stringify(v)?.slice(0, 30000) || null };
      }
      if (name === "check_route") return check(a.handle);
      if (name === "connected_circuit" && arm === "A") {
        if (
          !Array.isArray(a.anchorIds) ||
          a.anchorIds.length < 3 ||
          a.anchorIds.length > 8 ||
          new Set(a.anchorIds).size !== a.anchorIds.length
        )
          throw Error("invalid_anchor_schema");
        const anchors = a.anchorIds.map(
          (id) => catalog.find((r) => r.id === id)?.point,
        );
        if (anchors.some((p) => !p)) throw Error("ungrounded_anchor");
        const u = new URL("https://trailrouter.com/ors/experimentalroutes");
        Object.entries({
          coordinates: [row.request.start, ...anchors, row.request.start]
            .map((p) => `${p.longitude},${p.latitude}`)
            .join("|"),
          roundtrip: "false",
          target_distance: "0",
          green_preference: "0.8",
          hills_preference: "0",
          avoid_repetition: "true",
          route_count: "1",
          output: "json",
        }).forEach(([k, v]) => u.searchParams.set(k, v));
        const r = await network(u.href, "GET", null);
        for (const g of r.geometry) {
          handles.get(g.handle).suitability = "supported";
          handles.get(g.handle).profileEvidence = {
            selectedEndpoint: "https://trailrouter.com/ors/experimentalroutes",
            source: "https://trailrouter.com",
            mode: "connected ordered running circuit",
          };
          const route = handles.get(g.handle).route;
          if (
            !anchors.every((a) =>
              route.points
                .slice(1)
                .some((p, i) => segmentDistance(a, route.points[i], p) <= 100),
            )
          ) {
            g.anchorValidation = "failed";
            handles.get(g.handle).anchorRejected = true;
          } else g.validation = await check(g.handle);
        }
        return r;
      }
      if (name === "finish") {
        done = true;
        if (a.handle) {
          if (!valid.has(a.handle)) await check(a.handle);
          if (valid.has(a.handle)) {
            ledger.routes = [valid.get(a.handle)];
            ledger.selectedHandle = a.handle;
            ledger.origin = handles.get(a.handle).origin;
            ledger.geometryAccepted = true;
            ledger.runningSuitability =
              handles.get(a.handle).suitability || "unverified";
            ledger.outcome =
              ledger.runningSuitability === "supported"
                ? "valid"
                : "geometry_valid_suitability_unverified";
          } else ledger.outcome = "rejected_final";
        } else ledger.outcome = "no_route";
        ledger.reason = a.reason;
        return { finished: true, outcome: ledger.outcome };
      }
      throw Error("unknown_tool");
    }
    let input = structuredClone(pack.input);
    try {
      for (let turn = 0; turn < 8 && !done && !deadline.aborted; turn++) {
        const remainingNetworkCalls = Math.max(0, 12 - ledger.networkCalls);
        const req = {
          model,
          reasoning: { effort: "medium" },
          service_tier: "default",
          store: false,
          instructions: pack.instructions,
          input,
          tools: remainingNetworkCalls
            ? pack.tools
            : pack.tools.filter((tool) => tool.type !== "web_search"),
          ...(remainingNetworkCalls
            ? { max_tool_calls: remainingNetworkCalls }
            : {}),
          include: ["reasoning.encrypted_content"],
          max_output_tokens: 4000,
          parallel_tool_calls: false,
        };
        const contextFile = `${row.id}-${arm}-turn-${turn}-request.json`,
          contextSHA256 = save(contextFile, req),
          t = Date.now(),
          call = { turn, contextFile, contextSHA256, requestedModel: model };
        ledger.modelCalls.push(call);
        save("results.json", result);
        let response, b;
        try {
          response = await fetch("https://api.openai.com/v1/responses", {
            method: "POST",
            headers: {
              Authorization: `Bearer ${secret}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify(req),
            signal: deadline,
          });
          b = await response.json();
        } catch (error) {
          call.error = {
            operation: "openai.responses.create",
            name: error.name,
            causeCode: error.cause?.code || null,
          };
          throw error;
        } finally {
          call.elapsedMs = Date.now() - t;
        }
        Object.assign(call, {
          elapsedMs: Date.now() - t,
          status: response.status,
          actualModel: b.model,
          usage: b.usage,
          responseStatus: b.status,
        });
        if (!response.ok) {
          call.error = { code: b.error?.code, type: b.error?.type };
          ledger.outcome = "model_unavailable";
          done = true;
          break;
        }
        save(`${row.id}-${arm}-turn-${turn}-response.json`, b);
        const searches = (b.output || []).filter(
          (x) => x.type === "web_search_call",
        );
        ledger.networkCalls += searches.length;
        ledger.toolCalls.push(
          ...searches.map((s) => ({
            name: "web_search",
            action: s.action,
            status: s.status,
            timing: "included in model request; separate duration unavailable",
          })),
        );
        if (searches.length > remainingNetworkCalls) {
          ledger.outcome = "budget_failure";
          ledger.failure = {
            operation: "openai.responses.web_search",
            category: "server_exceeded_requested_tool_budget",
            requested: remainingNetworkCalls,
            actual: searches.length,
          };
          break;
        }
        input.push(...b.output);
        const functions = (b.output || []).filter(
          (x) => x.type === "function_call",
        );
        if (!functions.length) {
          ledger.finalText = (b.output || []).filter(
            (x) => x.type === "message",
          );
          ledger.outcome = "no_geometry_submission";
          break;
        }
        for (const f of functions) {
          const t = Date.now(),
            entry = { name: f.name, arguments: f.arguments };
          ledger.toolCalls.push(entry);
          let value;
          try {
            value = await execute(f.name, JSON.parse(f.arguments));
            entry.outcome = "success";
          } catch (e) {
            value = { error: e.name, category: e.message };
            entry.outcome = "failure";
            entry.error = value;
          }
          entry.elapsedMs = Date.now() - t;
          if (value.handle)
            entry.validation = {
              handle: value.handle,
              accepted: value.accepted ?? null,
            };
          entry.resultFile = `${row.id}-${arm}-turn-${turn}-${f.call_id}-tool.json`;
          save(entry.resultFile, value);
          input.push({
            type: "function_call_output",
            call_id: f.call_id,
            output: JSON.stringify(value),
          });
          if (done) break;
        }
        save("results.json", result);
      }
    } catch (e) {
      ledger.outcome = deadline.aborted ? "deadline" : "failure";
      ledger.failure = {
        name: e.name,
        category: e.message,
        causeCode: e.cause?.code || null,
      };
    }
    ledger.validatedCandidates ||= [];
    ledger.elapsedMs = Date.now() - start;
    ledger.modelMs = ledger.modelCalls.reduce(
      (s, x) => s + (x.elapsedMs || 0),
      0,
    );
    ledger.customToolMs = ledger.toolCalls.reduce(
      (s, x) => s + (x.elapsedMs || 0),
      0,
    );
    if (ledger.outcome === "incomplete") ledger.outcome = "budget_exhausted";
    save("results.json", result);
    console.log(
      JSON.stringify({
        case: row.id,
        arm,
        outcome: ledger.outcome,
        elapsedMs: ledger.elapsedMs,
        networkCalls: ledger.networkCalls,
      }),
    );
    if (ledger.outcome === "model_unavailable") {
      result.availabilityBlocker = ledger.modelCalls.at(-1);
      break;
    }
  }
  if (result.availabilityBlocker) break;
}
result.completedAt = new Date().toISOString();
save("results.json", result);

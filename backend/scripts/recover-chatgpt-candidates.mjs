// Offline recovery for interrupted runs made before candidate ledgers were persisted.
// Retains original result; never makes network or model calls.
import { readFileSync, writeFileSync, readdirSync } from "node:fs";
import { join, resolve } from "node:path";
import { generateLoops } from "../dist/routePlanning/generateLoops.js";
import { lineDistance, validGeometry } from "../dist/routePlanning/domain.js";
process.env.ROUTE_ENRICHMENT_ENABLED = "false";
const out = resolve(process.argv[2]);
const r = JSON.parse(readFileSync(join(out, "results.json")));
if (!r.completedAt) throw Error("Do not modify active runs");
const files = readdirSync(out);
writeFileSync(
  join(out, "initial-completed-results.json"),
  JSON.stringify(r, null, 2),
  { mode: 0o600, flag: "wx" },
);
for (const c of r.cases)
  for (const [arm, v] of Object.entries(c.arms)) {
    const prefix = `${c.id}-${arm}-`,
      handles = new Map();
    let serial = 0;
    const raws = files
      .filter((n) => n.startsWith(prefix + "response-"))
      .sort(
        (a, b) =>
          Number(a.match(/response-(\d+)/)[1]) -
          Number(b.match(/response-(\d+)/)[1]),
      );
    for (const file of raws) {
      const raw = JSON.parse(readFileSync(join(out, file)));
      let value;
      try {
        value = JSON.parse(raw.body);
      } catch {
        continue;
      }
      function visit(x, path = "", depth = 0, meta = {}) {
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
            const known = raw.url.startsWith(
                "https://trailrouter.com/ors/experimentalroutes",
              ),
              foot = raw.url.startsWith(
                "https://routing.openstreetmap.de/routed-foot/",
              );
            handles.set(handle, {
              handle,
              sourceFile: file,
              sourcePath: path,
              origin: raw.url,
              runningSuitability: known || foot ? "supported" : "unverified",
              suitabilityEvidence: known
                ? "Trail Router documented running/walking route service"
                : foot
                  ? "FOSSGIS routing.openstreetmap.de routed-foot endpoint; /route/v1/ profile token does not select backend mode"
                  : "No supported pedestrian routing profile established",
              route: {
                points,
                distanceM: lineDistance(points),
                attribution: raw.url,
                quality: {
                  policyVersion: "hybrid-v1",
                  algorithmVersion: "provider-only-v1",
                  coverage: "unknown",
                  coverageFraction: 0,
                  confidence: "unknown",
                  restricted: Object.entries(meta.wayTypes || {}).some(
                    ([k, v]) => /ferry|motorway|restricted/.test(k) && v > 0,
                  ),
                },
              },
            });
          }
          return;
        }
        if (Array.isArray(x))
          x.slice(0, 100).forEach((e, i) =>
            visit(e, `${path}/${i}`, depth + 1),
          );
        else
          for (const [k, e] of Object.entries(x))
            visit(e, `${path}/${k}`, depth + 1, x);
      }
      visit(value);
    }
    const checks = new Map();
    for (const f of files.filter(
      (n) => n.startsWith(prefix + "turn-") && n.endsWith("-request.json"),
    )) {
      const req = JSON.parse(readFileSync(join(out, f)));
      for (const item of req.input || []) {
        if (item.type !== "function_call_output") continue;
        let value;
        try {
          value = JSON.parse(item.output);
        } catch {
          continue;
        }
        if (value.handle && value.accepted === true)
          checks.set(value.handle, value);
        for (const geo of value.geometry || [])
          if (geo.validation?.accepted) checks.set(geo.handle, geo.validation);
      }
    }
    for (const tool of v.toolCalls || []) {
      if (tool.name === "check_route" && tool.outcome === "success") {
        const a = JSON.parse(tool.arguments);
        if (!checks.has(a.handle))
          checks.set(a.handle, {
            handle: a.handle,
            recovery:
              "Successful live check invocation; acceptance independently revalidated offline. Final tool output was not persisted before run ended.",
          });
      }
    }
    v.validatedCandidates = [];
    for (const [handle, feedback] of checks) {
      const candidate = handles.get(handle);
      if (!candidate) continue;
      let sent = false;
      const accepted = await generateLoops(
        c.request,
        {
          name: "offline-retained-geometry",
          generateBatch: async () =>
            sent ? [] : ((sent = true), [candidate.route]),
        },
        new AbortController().signal,
        1,
      );
      if (accepted.length)
        v.validatedCandidates.push({
          ...candidate,
          route: accepted[0],
          liveFeedback: feedback,
          offlineRevalidated: true,
        });
    }
    if (
      v.selectedHandle &&
      handles.get(v.selectedHandle)?.runningSuitability === "supported"
    ) {
      v.originalOutcome = v.outcome;
      v.originalRunningSuitability = v.runningSuitability;
      v.runningSuitability = "supported";
      v.suitabilityEvidence = {
        assessment:
          "offline endpoint semantics; no model prompt or route geometry changed",
        source: "https://routing.openstreetmap.de/about.html",
        mapping:
          "https://raw.githubusercontent.com/fossgis-routing-server/osrm-frontend/master/src/leaflet_options.js",
        detail: handles.get(v.selectedHandle).suitabilityEvidence,
      };
      if (v.outcome === "geometry_valid_suitability_unverified")
        v.outcome = "valid_after_offline_profile_verification";
    }
    v.candidateRecovery = {
      mode: "offline from retained raw responses and exact model-visible live validation feedback",
      networkCalls: 0,
      modelCalls: 0,
    };
    if (v.modelCalls.at(-1) && v.modelCalls.at(-1).elapsedMs === undefined) {
      v.unattributedMs = Math.max(0, v.elapsedMs - v.modelMs - v.customToolMs);
      v.modelBreakdown =
        "Known successful model requests only; failed request duration was not captured. Residual includes failed request and local orchestration.";
      v.modelCalls.at(-1).error = {
        operation: "openai.responses.create",
        name: v.failure?.name,
        category: v.failure?.category,
        networkCause: "not captured by initial runner",
      };
    }
  }
r.candidateRecoveryAt = new Date().toISOString();
writeFileSync(join(out, "results.json"), JSON.stringify(r, null, 2), {
  mode: 0o600,
});

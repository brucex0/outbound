"""Held-out report only. Never imported by planning or passed to a model."""

import argparse, hashlib, json, math, pathlib
import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D
from shapely.geometry import LineString, shape
from shapely.ops import transform, unary_union
from pyproj import Transformer

p = argparse.ArgumentParser()
p.add_argument("output", type=pathlib.Path)
a = p.parse_args()
out = a.output
r = json.loads((out / "results.json").read_text())
contexts = json.loads(
    (pathlib.Path(r["reference"]) / "reference/contexts.json").read_text()
)
fig, axes = plt.subplots(3, 5, figsize=(23, 13))
metrics = []
lines = [
    "# GPT running-route experiment",
    "",
    f"Model `{r['model']}`, medium reasoning, default service; actual identities and tokens in results.json. Started {r['startedAt']}; completed {r.get('completedAt','interrupted')}. Runner SHA256 `{r['scriptSHA256']}`; source base `{r['sourceRevision']}`.",
    "",
    "A = rich retained geographic context, provider candidates and connected waypoint tool. B = fresh provider-neutral goal, generic web search/HTTPS tools; providers chosen by the model. GPT may select retained routes in A; that is not a new generation win. Historical current/Gemini arms are outputs from an earlier retained run, not new timed runs. Unequal models, context, tools and provider exploration mean this is not a controlled model-only comparison.",
    "",
    "Each new arm has 180s end-to-end, eight model turns, twelve network/search calls, no billing retry. Total includes model reasoning, built-in search, custom network, errors and geometry checks. Built-in search duration cannot be separated from model request time. Where failed model HTTP request durations were not captured: model ms lists known completed requests and unattributed residual includes the failed request and local orchestration. First-valid measures geometry gates only; routing suitability is reported separately. Missing pedestrian access, current closures and crossings remain unknown. Park/corridor references are stale/incomplete curated Nov26 data; scores were withheld from prompts.",
    "",
    "Maps use the same per-case extent. Gray = retained reference; blue = first/selected route, faint blue = alternatives, red = start. Panels marked partial show a validated candidate retained before an interrupted final selection; they are not completed model wins. No route means no retained accepted geometry.",
    "",
    "| Start | Arm | Outcome | Distance m | Corridor % | Park % | Repeat % | Total ms | Model ms incl search | Custom tools ms | Unattributed ms | First valid ms | Calls model/network | Tokens in/out/reasoning |",
    "|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|---|",
]
fmt = lambda x: "unknown" if x is None else str(round(x, 1))
for ci, c in enumerate(r["cases"]):
    context = contexts[c["id"]]
    proj = Transformer.from_crs(
        "EPSG:4326",
        "EPSG:32618" if c["id"] == "central" else "EPSG:32610",
        always_xy=True,
    ).transform
    refs = unary_union([transform(proj, shape(g)) for g in context["corridor"]])
    parks = unary_union([transform(proj, shape(g)) for g in context["park"]])
    if c["id"] == "stanley" and not parks.is_empty:
        refs = refs.intersection(parks.buffer(30))
    arms = {**c["historical"], **c["arms"]}
    for av in c["arms"].values():
        if not av.get("routes") and av.get("validatedCandidates"):
            av["routes"] = [x["route"] for x in av["validatedCandidates"][:1]]
            av["displayPartial"] = True
    order = ["current", "geminiGenerated", "geminiCombined", "A", "B"]
    allpoints = [
        p
        for arm in order
        for route in arms.get(arm, {}).get("routes", [])[:3]
        for p in route["points"]
    ] + [c["request"]["start"]]
    xs = [p["longitude"] for p in allpoints]
    ys = [p["latitude"] for p in allpoints]
    px = max(0.002, (max(xs) - min(xs)) * 0.07)
    py = max(0.002, (max(ys) - min(ys)) * 0.07)
    for ai, arm in enumerate(order):
        v = arms.get(arm, {})
        routes = v.get("routes", [])[:3]
        mm = {}
        for rank, route in enumerate(routes):
            line = transform(
                proj,
                LineString([(p["longitude"], p["latitude"]) for p in route["points"]]),
            )
            segments = [
                LineString([x, y])
                for x, y in zip(line.coords, list(line.coords)[1:])
                if x != y
            ]
            fraction = lambda geom: (
                None
                if geom.is_empty
                else 100
                * sum(s.intersection(geom).length for s in segments)
                / line.length
            )
            cells = [
                (int(line.interpolate(i).x // 50), int(line.interpolate(i).y // 50))
                for i in range(0, int(line.length) + 1, 25)
            ]
            cells = [v for i, v in enumerate(cells) if not i or cells[i - 1] != v]
            m = {
                "case": c["id"],
                "arm": arm,
                "rank": rank + 1,
                "distanceM": round(route["distanceM"]),
                "corridorPct": fraction(refs.buffer(20)),
                "parkPct": fraction(parks.buffer(5)),
                "repeatPct": 100 * (1 - len(set(cells)) / max(1, len(cells))),
                "crossings": "unknown",
                "pedestrianAccess": "unknown",
                "quality": route.get("quality"),
                "origin": v.get("origin", "historical"),
            }
            metrics.append(m)
            if rank == 0:
                mm = m
        calls = v.get("modelCalls", [])
        usage = [call.get("usage") or {} for call in calls]
        tok = [
            sum(u.get("input_tokens", 0) for u in usage),
            sum(u.get("output_tokens", 0) for u in usage),
            sum(
                u.get("output_tokens_details", {}).get("reasoning_tokens", 0)
                for u in usage
            ),
        ]
        outcome = v.get("outcome", "historical retained") + (
            " (partial geometry; no final selection)" if v.get("displayPartial") else ""
        )
        distance = mm.get("distanceM", "—")
        lines.append(
            "| "
            + " | ".join(
                map(
                    str,
                    [
                        c["id"],
                        arm,
                        outcome,
                        distance,
                        fmt(mm.get("corridorPct")),
                        fmt(mm.get("parkPct")),
                        fmt(mm.get("repeatPct")),
                        v.get("elapsedMs", "unknown"),
                        v.get("modelMs", "historical"),
                        v.get("customToolMs", "unknown"),
                        v.get("unattributedMs", 0) if arm in ["A", "B"] else "unknown",
                        v.get("firstValidMs", "unknown"),
                        f"{len(calls) if arm in ['A','B'] else 'historical'}/{v.get('networkCalls',v.get('httpCalls','unknown'))}",
                        "/".join(map(str, tok)) if calls else "historical",
                    ],
                )
            )
            + " |"
        )
        ax = axes[ci, ai]
        for feature in context["features"]:
            g = feature["geometry"]
            coords = g["coordinates"][0] if g["type"] == "Polygon" else g["coordinates"]
            if g["type"] in ["Polygon", "LineString"]:
                ax.plot(
                    [p[0] for p in coords],
                    [p[1] for p in coords],
                    color="#d4dbd5",
                    lw=0.35,
                    zorder=0,
                )
        for rank, route in enumerate(routes):
            ax.plot(
                [p["longitude"] for p in route["points"]],
                [p["latitude"] for p in route["points"]],
                color="#1f77b4",
                lw=1.8 if rank == 0 else 1,
                alpha=1 if rank == 0 else 0.35,
            )
        ax.scatter(
            c["request"]["start"]["longitude"],
            c["request"]["start"]["latitude"],
            c="red",
            s=12,
            zorder=5,
        )
        ax.set_title(f"{c['id']} / {arm}\n{distance}m; {outcome}", fontsize=8)
        ax.set_xlim(min(xs) - px, max(xs) + px)
        ax.set_ylim(min(ys) - py, max(ys) + py)
        ax.set_aspect(1 / math.cos(math.radians(c["request"]["start"]["latitude"])))
        ax.tick_params(labelsize=6)
        ax.ticklabel_format(useOffset=False, style="plain")
lines += ["", "## Choices, failures and provenance", ""]
for c in r["cases"]:
    for arm, v in c["arms"].items():
        lines.append(
            f"- {c['id']} {arm}: {v.get('reason',v.get('failure',v.get('outcome')))}; selected {v.get('selectedHandle','none')}; origin {v.get('origin','none')}; running suitability {v.get('runningSuitability','unknown')}; retained validated new candidates {len(v.get('validatedCandidates',[]))}."
        )
        for candidate in v.get("validatedCandidates", []):
            feedback = candidate.get("liveFeedback", {})
            evidence = (
                "Offline revalidated from retained raw geometry; model check invocation recorded, but the final acceptance response was not persisted."
                if feedback.get("recovery")
                else (
                    "Persisted live acceptance feedback; raw geometry also revalidated offline."
                    if candidate.get("offlineRevalidated")
                    else "Live validation checkpoint retained by the runner."
                )
            )
            lines.append(f"  - Candidate {candidate['handle']} evidence: {evidence}")
        for tool in v.get("toolCalls", []):
            if tool["name"] == "web_search":
                detail = tool.get("action")
            else:
                detail = tool.get("arguments")
            lines.append(
                f"  - {tool['name']}: {detail}; {tool.get('outcome',tool.get('status'))}; {tool.get('elapsedMs','included in model')}ms; {tool.get('error','')}"
            )
lines += [
    "",
    "## Audit and interpretation",
    "",
    f"Reporter SHA256 `{hashlib.sha256(pathlib.Path(__file__).read_bytes()).hexdigest()}`. Every exact request/context and returned public response is retained owner-only; SHA256 in each model-call ledger. No credentials are saved. Raw geometry and corpus stay outside Git.",
    "",
    "No production API, app, data or deployment changed.",
]
pilot = out.with_name(out.name + "-transport-pilot")
if pilot.is_dir():
    lines += [
        "",
        f"A separate transport pilot is retained at `{pilot}`. Its recorded model/tool costs are excluded from final-arm latency and belong in operator experiment cost accounting; inspect its ledger and logs for outcomes.",
    ]
if (out / "availability-probes.json").is_file():
    lines += [
        "",
        "Availability probes are recorded separately in `availability-probes.json` and excluded from route-generation latency.",
    ]
(out / "REPORT.md").write_text("\n".join(lines) + "\n")
(out / "metrics.json").write_text(json.dumps(metrics, indent=2))
fig.legend(
    handles=[
        Line2D([0], [0], color="#1f77b4", label="Selected / first route"),
        Line2D([0], [0], color="#d4dbd5", label="Retained reference"),
        Line2D([0], [0], marker="o", color="red", lw=0, label="Public start"),
    ],
    loc="lower center",
    ncol=3,
)
fig.tight_layout(rect=(0, 0.025, 1, 1))
fig.savefig(out / "comparison.png", dpi=150)
print(out / "REPORT.md")

"""Independent held-out evaluation; never feeds these measures to model selection."""

import argparse, json, pathlib, math, hashlib
from shapely.geometry import LineString, shape
from shapely.ops import transform, unary_union
from pyproj import Transformer
import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D

p = argparse.ArgumentParser()
p.add_argument("output", type=pathlib.Path)
a = p.parse_args()
out = a.output
result = json.loads((out / "results.json").read_text())
contexts = json.loads(
    (pathlib.Path(result["reference"]) / "reference/contexts.json").read_text()
)
metrics = []
arms = ["current", "direct", "aiRerank", "aiGenerated", "aiCombined"]
fig, axes = plt.subplots(3, 5, figsize=(22, 13))
lines = [
    "# AI route comparison — public starts",
    "",
    f"Started: {result['startedAt']}; completed: {result.get('completedAt','interrupted')}",
    f"Source revision at run: `{result['sourceRevision']}`; runner SHA256 `{result.get('scriptSHA256','unknown')}`. Model: `{result['model']}`; {result['connectionSource']}.",
    "",
    "## Method and limitations",
    "",
    "Current = production provider-only pipeline, top three of up to six retained candidates. Direct = one ten-route Trail Router batch, first three geometrically valid routes in vendor order. AI rerank = selection from current/direct top-three pool without new geometry. AI generated = three model-proposed ordered grounded waypoint circuits; route geometry calculated by Trail Router point-to-point. AI combined = selects among diverse validated baseline/new routes.",
    "",
    "All new routes pass existing ±10%, closure, exact-start, restriction-flag, repetition and diversity checks plus every selected waypoint within 100 m of a route segment. These checks do not establish legal or safe access. The OSM catalog excludes explicit private/no foot/access, but missing tags and bike-path pedestrian access remain unknown. No runtime network topology assessment or current closures verified.",
    "",
    "Held-out criteria locked from Nov26 analysis before model plans: Stanley named Seawall, Golden Gate JFK/Middle/Overlook drives, Central East/West/Center drives, Bridle/Reservoir/Running Track. Park intersection uses +5m, corridor uses 20m; traversed intersections sum per segment to preserve repeated distance. Named reference coverage is unique. These bounded OSM extracts are incomplete and stale; parallel cycleway proximity can overcount pedestrian corridor coverage. Park boundaries absent in source remain unknown. Scores never enter AI prompts.",
    "",
    "Budgets are unequal: current ≤6 routing calls/25s, direct 1 batch, AI up to 4 additional routing calls (three initial + one adaptive repair, each ≤8s) and ≤4 model calls/case (45s each, one attempt, no retry/fallback, 3000 output-token cap). Fresh-run caps differ from this retained experiment: interrupted recovery repeated Stanley model stages; complete prior and revised call ledgers are retained. Arm elapsed includes repair model time, while reused baseline elapsed comes from the original live call. Model input/output token usage is recorded when available; dollar spend unavailable (no billing estimate invented). Discovery is deterministic retrieval from retained, previously curated OSM ways, not live web search. Catalog coverage is unequal: Stanley contains only seawall names (25 anchors), while Central/Golden cap at180 named-way anchors. This is not generic nearby discovery. Capped source order can omit useful ways. AI chooses IDs and order; it cannot invent coordinates.",
    "",
    "Results use fresh provider requests with retained discovery/evaluation references; not a randomized performance study. Production code, database and apps unchanged.",
    "",
    "## Side-by-side results",
    "",
    "| Start | Arm | Valid pool | Selected/top distance m | Corridor % | Park % | Unique named m | Path % | Road % | Green | Repeat % | Routing calls | Arm elapsed ms |",
    "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
]


def val(v):
    return "unknown" if v is None else str(round(v, 1))


for ci, c in enumerate(result["cases"]):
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

    def metric(r):
        xy = [(p["longitude"], p["latitude"]) for p in r["points"]]
        line = transform(proj, LineString(xy))
        segs = [
            LineString([x, y])
            for x, y in zip(line.coords, list(line.coords)[1:])
            if x != y
        ]
        frac = lambda geom: (
            None
            if geom.is_empty
            else 100 * sum(s.intersection(geom).length for s in segs) / line.length
        )
        samples = [
            line.interpolate(i).coords[0] for i in range(0, int(line.length) + 1, 25)
        ]
        cells = [(int(x // 50), int(y // 50)) for x, y in samples]
        cells = [v for i, v in enumerate(cells) if not i or cells[i - 1] != v]
        repeat = 100 * (1 - len(set(cells)) / max(1, len(cells)))
        q = r.get("quality", {})
        return {
            "case": c["id"],
            "routeId": r.get("experimentId", r["id"]),
            "origin": (
                "AI-generated"
                if r.get("experimentId", "").startswith("generated")
                else "baseline"
            ),
            "repeatPct": repeat,
            "distanceM": round(r["distanceM"]),
            "corridorPct": frac(refs.buffer(20)),
            "parkPct": frac(parks.buffer(5)),
            "uniqueNamedM": (
                None
                if refs.is_empty
                else round(refs.intersection(line.buffer(20)).length)
            ),
            "pathPct": (
                q.get("pathFraction") * 100
                if q.get("pathFraction") is not None
                else None
            ),
            "roadPct": (
                q.get("roadFraction") * 100
                if q.get("roadFraction") is not None
                else None
            ),
            "green": q.get("trailRouterGreenScore"),
            "crossings": q.get("mappedCrossings"),
            "coverage": q.get("coverage", "unknown"),
        }

    allpoints = [
        p
        for arm in arms
        for route in c["arms"][arm]["routes"][:3]
        for p in route["points"]
    ]
    xs = [p["longitude"] for p in allpoints]
    ys = [p["latitude"] for p in allpoints]
    pad_x = max(0.002, (max(xs) - min(xs)) * 0.07)
    pad_y = max(0.002, (max(ys) - min(ys)) * 0.07)
    for ai, arm in enumerate(arms):
        v = c["arms"][arm]
        routes = v["routes"]
        rr = [metric(r) for r in routes]
        metrics.extend(dict(m, arm=arm, rank=i + 1) for i, m in enumerate(rr))
        m = rr[0] if rr else {}
        lines.append(
            "| "
            + " | ".join(
                map(
                    str,
                    [
                        c["id"],
                        arm,
                        len(routes),
                        m.get("distanceM", "—"),
                        val(m.get("corridorPct")),
                        val(m.get("parkPct")),
                        val(m.get("uniqueNamedM")),
                        val(m.get("pathPct")),
                        val(m.get("roadPct")),
                        val(m.get("green")),
                        val(m.get("repeatPct")),
                        v.get("httpCalls", 0) + v.get("replayedHTTPCalls", 0),
                        v.get("elapsedMs", "model selection"),
                    ],
                )
            )
            + " |"
        )
        ax = axes[ci, ai]
        for f in context["features"]:
            g = f["geometry"]
            coords = g["coordinates"][0] if g["type"] == "Polygon" else g["coordinates"]
            if g["type"] not in ["Polygon", "LineString"]:
                continue
            ax.plot(
                [p[0] for p in coords],
                [p[1] for p in coords],
                color="#d4dbd5",
                linewidth=0.35,
                zorder=0,
            )
        for rank, r in enumerate(routes[:3]):
            pts = r["points"]
            ax.plot(
                [p["longitude"] for p in pts],
                [p["latitude"] for p in pts],
                linewidth=1.8 if rank == 0 else 1,
                alpha=1 if rank == 0 else 0.35,
                label=str(rank + 1),
            )
        ax.scatter(
            c["request"]["start"]["longitude"],
            c["request"]["start"]["latitude"],
            c="red",
            s=12,
            zorder=5,
        )
        ax.set_aspect(1 / math.cos(math.radians(c["request"]["start"]["latitude"])))
        ax.set_title(
            f"{c['id']} / {arm}\n"
            + (
                f"{m.get('distanceM')}m; corridor {val(m.get('corridorPct'))}%"
                if routes
                else "No validated generated route"
            ),
            fontsize=9,
        )
        ax.tick_params(labelsize=6)
        ax.ticklabel_format(useOffset=False, style="plain")
        ax.set_xlim(min(xs) - pad_x, max(xs) + pad_x)
        ax.set_ylim(min(ys) - pad_y, max(ys) + pad_y)
lines += ["", "## All generated attempts", ""]
for c in result["cases"]:
    lines.append(f"### {c['id']}")
    for plan in c["plans"]:
        lines.append(
            f"- Strategy {plan['index']}: {plan['anchorIds']}; raw={plan['rawCount']}, valid={plan['validCount']}, distances={plan.get('rawDistancesM',[])}, anchor rejects={plan.get('anchorRejected',0)}, other gate/diversity rejects={plan.get('geometryOrDiversityRejected',0)}, failure={plan.get('failure','none')}, HTTP={plan.get('status','—')}. Reason: {plan.get('reason','')}"
        )
    for arm, v in c["arms"].items():
        if v.get("failure"):
            lines.append(
                f"- {arm} failed: {v['failure']}; HTTP {v.get('status','unknown')}"
            )
        if v.get("selection"):
            lines.append(
                f"- {arm} selected {v['selection']['id']}: {v['selection']['reason']}"
            )
lines += [
    "",
    "## Model calls",
    "",
    "| Case | Stage | Actual/requested model | Outcome | Latency ms | Prompt tokens | Output tokens |",
    "|---|---|---|---|---:|---:|---:|",
]
for r in result.get("priorModelCalls", []) + result["modelCalls"]:
    u = r.get("usage") or {}
    lines.append(
        "| "
        + " | ".join(
            map(
                str,
                [
                    r["cid"],
                    r["stage"],
                    r.get("actualModel", r["requestedModel"]),
                    r["outcome"]
                    + (f"/{r.get('category')}" if r["outcome"] != "success" else ""),
                    r["elapsedMs"],
                    u.get("promptTokenCount", "unknown"),
                    u.get("candidatesTokenCount", "unknown"),
                ],
            )
        )
        + " |"
    )
for case in result["cases"]:
    combined = case["arms"]["aiCombined"]
    offered = combined.get("offeredCandidateIds")
    selected = (combined.get("selection") or {}).get("id")
    if offered is None or selected is None:
        continue
    generated_offered = [
        candidate for candidate in offered if candidate.startswith("generated-")
    ]
    lines.append(
        f"{case['id']} combined selection: generated candidates offered={generated_offered}; selected={selected}."
    )
    for candidate in generated_offered:
        measured = next(
            (
                m
                for m in metrics
                if m["case"] == case["id"]
                and m["arm"] == "aiGenerated"
                and m["routeId"] == candidate
            ),
            None,
        )
        if measured:
            lines.append(
                f"Offered {candidate}: corridor {val(measured['corridorPct'])}%, park {val(measured['parkPct'])}%, provider path {val(measured['pathPct'])}%."
            )

lines += [
    "",
    "Actual cumulative experiment calls: "
    + json.dumps(result.get("actualExperimentTotals", {})),
    "For any failed model call without detailed schema or finish-reason diagnostics, the output-failure cause remains unresolved.",
    "## Interpretation",
    "",
    "This is a feasibility comparison, not proof that AI is better. Check AI-generated provenance separately from selected unchanged baselines. A zero valid generated pool is a failed generation experiment even when AI selects a good baseline. Repeat % is independently resampled at25m in projected50m cells; close to but not bit-identical to the production WGS84 gate. Pairwise diversity uses production >80% smaller-corridor overlap rejection before selection. Raw direct fixture files contain normalized adapter candidates, not original HTTP bodies; generated-strategy files contain original bounded parsed JSON. Grounded names and attractive vendor greenery do not establish route usefulness. Results preserve unknown crossings and partial reference coverage. More routing/model budget and order effects prevent attributing gains to AI alone.",
    "",
    "Artifacts: `results.json` retains accepted geometries, every strategy and model telemetry; `*-raw.json` retain provider attempts; `*-catalog.json` retain grounded discovery; `metrics.json` retains every accepted candidate metric; `comparison.png` shows top-three routes with top route strongest. Background: retained OSM, © OpenStreetMap contributors; routes Trail Router / ORS as recorded.",
]
lines += [
    "",
    f"Reporter SHA256: `{hashlib.sha256(pathlib.Path(__file__).read_bytes()).hexdigest()}`. Initial model calls: {len(result.get('priorModelCalls',[]))}; revised/resumed model calls: {len(result['modelCalls'])}.",
]
(out / "REPORT.md").write_text("\n".join(lines) + "\n")
(out / "metrics.json").write_text(json.dumps(metrics, indent=2))
fig.legend(
    handles=[
        Line2D([0], [0], color="#1f77b4", lw=2, label="Selected / first route"),
        Line2D(
            [0],
            [0],
            color="#1f77b4",
            lw=1,
            alpha=0.35,
            label="Other valid alternatives",
        ),
        Line2D([0], [0], marker="o", color="red", lw=0, label="Public start"),
    ],
    loc="lower center",
    ncol=3,
)
fig.tight_layout(rect=(0, 0.025, 1, 1))
fig.savefig(out / "comparison.png", dpi=160)
print(out / "REPORT.md")

# Laptop race collector

Use the geometry collector to acquire known US and Canadian marathon and half-marathon course files. Use the RunSignup listing inventory to find races whose course evidence still needs investigation. Both commands run on the laptop. Publication uses the separate [race catalog workflow](race-course-catalog.md).

## Collect route geometry

From `backend/`, with Node.js 22.13 or later:

```sh
npm ci
npm run race-collect-geometry -- --manifest /private/archive/courses.json --out /private/archive/collection
# After a build, run the same command without rebuilding TypeScript:
node dist/scripts/collectRaceGeometry.js --manifest /private/archive/courses.json --out /private/archive/collection
```

The manifest is operator-curated. Review the source terms for local acquisition before including a download. Use verified organizer map URLs for `mapUrl` and record any limitations in `evidenceNote`. Use an official source or dated evidence for that specific course year wherever possible. Historical editions work the same way. Each row represents one year of a stable event-and-distance course.

```json
{
  "version": 1,
  "courses": [
    {
      "courseId": "example-marathon",
      "name": "Example Marathon",
      "country": "US",
      "region": "WA",
      "year": 2024,
      "distance": "marathon",
      "evidenceUrl": "https://example.org/2024/course",
      "mapUrl": "https://example.org/2024/course-map",
      "localPath": "downloads/example-2024.gpx",
      "format": "gpx",
      "evidenceNote": "The dated course page links this file.",
      "yearEvidenceVerified": true,
      "directionEvidence": {
        "note": "Start and finish coordinates reviewed against the dated course map.",
        "start": { "latitude": 47.61, "longitude": -122.33 },
        "finish": { "latitude": 47.72, "longitude": -122.23 }
      }
    }
  ]
}
```

- Required fields are `courseId`, `name`, `country` (`US` or `CA`), two-letter `region`, `year`, `distance` (`marathon` or `half_marathon`) and HTTPS `evidenceUrl`. The same course ID may recur across years. Use distinct course IDs for distinct distances.
- For a geometry artifact, provide `format` (`gpx`, `kml` or `geojson`) and either `localPath` or a direct HTTPS `geometryUrl`. Relative paths resolve against the manifest's directory. Downloads use explicit URLs and status 200, with redirects disabled. Use public URLs without credentials or secret query parameters. There is no page traversal, conversion of maps to lines, or routing.
- Optional `yearEvidenceVerified` is an operator attestation that the evidence applies to that exact annual course. Optional `directionEvidence` has a `note` and may include both expected start and finish coordinates. Note adjacent laps or landmarks when endpoints alone do not distinguish direction.
- Without an artifact source, the row is `map_only` when it has `mapUrl` and `evidence_only` otherwise. Entries that fail or are awaiting an attempt can also retain their map as separate evidence.

The collector uses the catalog's single continuous line parser. For a geometry count, the line's measured length must be within 10% of the nominal distance. It records the point count, path length, longest segment, source endpoints, and straight-line endpoint separation. The ordered shape hash ignores altitude and consecutive duplicates and rounds coordinates to six decimals for counting across file formats. The retained artifact keeps its exact bytes and original order. Reversed lines and differently sampled lines can have distinct hashes. The counts measure geometries in the reviewed inputs rather than countrywide route availability.

With anchors, the report compares forward and reversed endpoint matches within 150 m, yielding `anchors_match`, `anchors_reversed`, `anchors_ambiguous`, or `anchors_mismatch`. For other rows it records `operator_note` or `unverified`. Anchor matches can support the direction check for a point-to-point course. Loops with nearby endpoints require separate review of landmarks or an ordered map. Parsing and length checks cannot establish road adherence, race identity, exact annual applicability, direction, or redistribution rights. Rights remain pending for every collection.

The output defaults to `~/Documents/PlainstrideRouteCatalog/collector/geometry/`. Originals use private content-addressed files under `originals/sha256/`, including acquired artifacts later rejected by the parser or length check. Checkpoints and `latest-geometry-report.json` are written atomically. The report counts course editions and unique ordered shapes, separates map and evidence rows, and includes failures and coverage by country, distance and region. It reports the shortfall to 10,000 both for combined geometries and for full marathons.

Each manifest is capped at 10,000 rows and 16 MB. Each artifact is capped at 8 MB and each network request has a 12-second deadline. By default a run attempts up to 250 artifacts and spaces download starts at least 350 ms apart. Override with `--limit` (1–10,000) and `--delay-ms` (250–10,000). Repeat with the same manifest and output directory to resume unchanged successes after checking their archived originals. New entries go ahead of retries. Editing a row or changing a local source makes it eligible for a new attempt. Use a new output directory to survey an unchanged remote URL again. Exit 2 indicates a report with failed or deferred rows, exit 1 a command failure, and exit 0 a completed pass over the current inputs. Console diagnostics report count, bounded failure categories and HTTP statuses. The private report carries source URLs and geometry diagnostics.

## Discover event listings

The RunSignup listing inventory checkpoints source slices in SQLite. A listing establishes that a race is listed. Its course geometry and map require separate evidence.

Use Node.js with the built-in `node:sqlite` module (Node 22.5 or later). From `backend/`:

```sh
npm ci
npm run race-collect -- --from-year 2025 --through-year 2027 --limit 10000
```

The default database, report and review export are written under `~/Documents/PlainstrideRouteCatalog/collector/` as `race-collector.sqlite`, `latest-report.json` and `latest-candidates.json`. Override paths with `--db`, `--report` and `--candidates`. The default scope is every US state and DC plus all Canadian provinces and territories; `--regions US-WA,CA-BC` restricts a run to selected state/province codes. The public API is queried by country, region, year, and marathon name, with a 350 ms delay between requests. Candidate output is capped at 10,000 distinct race, edition, and physical marathon/half-marathon records. A capped or failed source slice is recorded as incomplete and the command exits with status 2.

The SQLite inventory keeps stable provider race IDs, event IDs, observed edition/year and distance, registration listing URL, first/last seen times, and source-slice status. It does not store participant records. Re-running the same window updates existing observations instead of duplicating them.

### Listing coverage limits

- RunSignup is one overlapping source, not a complete US/Canada race census. Races absent from RunSignup, or whose listing names do not include “marathon,” remain undiscovered. A complete set of independent event calendars and certification sources still needs to be added and measured against a held-out roster.
- The API provides race listings and event divisions. The collector filters virtual and non-marathon distances, but it does not fetch organizer pages or infer course-map links. All candidate `courseStatus` values remain `unverified`, and `courseUrl` stays empty.
- Local review must verify event identity, exact dated course evidence, direction, and redistribution rights. Keep race listings separate from geometry coverage. Neither collection command invokes `raceCatalog`, accesses production credentials, or publishes entries.
- The report records slice status, pages and counts. Investigate every incomplete slice and use independent sources to measure omissions before treating its results as comprehensive.

# Laptop race collector

Open for operator-run discovery of US and Canadian marathon listings. The collector runs locally, checkpoints source slices in SQLite, and does not publish or upload anything. It currently uses the public RunSignup race listing API as one discovery source. An API listing establishes that a race is listed, not that its course map, geometry, edition applicability, or redistribution rights are verified.

## Run

Use Node.js with the built-in `node:sqlite` module (Node 22.5 or later). From `backend/`:

```sh
npm ci
npm run race-collect -- --from-year 2025 --through-year 2027 --limit 10000
```

The default database, report and review export are written under `~/Documents/PlainstrideRouteCatalog/collector/` as `race-collector.sqlite`, `latest-report.json` and `latest-candidates.json`. Override paths with `--db`, `--report` and `--candidates`. The default scope is every US state and DC plus all Canadian provinces and territories; `--regions US-WA,CA-BC` restricts a run to selected state/province codes. The public API is queried by country, region, year, and marathon name, with a 350 ms delay between requests. Candidate output is capped at 10,000 distinct race, edition, and physical marathon/half-marathon records. A capped or failed source slice is recorded as incomplete and the command exits with status 2.

The SQLite inventory keeps stable provider race IDs, event IDs, observed edition/year and distance, registration listing URL, first/last seen times, and source-slice status. It does not store participant records. Re-running the same window updates existing observations instead of duplicating them.

## Coverage limits and next review

- RunSignup is one overlapping source, not a complete US/Canada race census. Races absent from RunSignup, or whose listing names do not include “marathon,” remain undiscovered. A complete set of independent event calendars and certification sources still needs to be added and measured against a held-out roster.
- The API provides race listings and event divisions. The collector filters virtual and non-marathon distances, but it does not fetch organizer pages or infer course-map links. All candidate `courseStatus` values remain `unverified`, and `courseUrl` stays empty.
- Local review must verify event identity, exact dated course evidence, direction, and redistribution rights. Use the existing [race catalog workflow](race-course-catalog.md) for reviewed course data. The collector never invokes `raceCatalog`, accesses production credentials, or uploads/publishes entries.
- The report records slice status, pages and counts. Investigate every incomplete slice and use independent sources to measure omissions before treating its results as comprehensive.

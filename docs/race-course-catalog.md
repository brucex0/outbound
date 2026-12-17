# Race course catalog operations

Open for backend setup, acquiring race inventory/artifacts, review, publication, updates or withdrawal. This is operator-maintained backend inventory, not a user-facing Collections feature. There is no pilot or account allowlist. No real third-party race inventory or geometry is shipped in this change.

## Storage and setup

Existing community `Route` ownership and generation APIs are unchanged. Additive Postgres tables own stable course-edition identities, immutable content revisions, revision lifecycle, and account-scoped revision pins. Deleting an account cascades its race bookmarks. Full canonical documents/geometry stay separate from the small summary JSON used in finder SQL. Search filters, access and keyset pagination execute in Postgres; no entire-catalog geometry loads occur in the app process.

```sh
cd backend
npm ci
npm run db:generate
npm run build
# Existing deployment workflow applies schema.prisma through db:push, without a reset:
npm run db:push
# Focused regression only (ephemeral local Postgres, no production access):
node --test dist/services/raceCatalog/domain.test.js dist/services/routeFinder.postgres.test.js
```

The additive SQL is `backend/prisma/migrations/20261217010000_race_course_catalog/migration.sql`. Follow the repository's existing schema/deployment procedure; do not assume `prisma migrate deploy` can bootstrap its historical partial migrations. No data reset is needed.

Production startup requires `ROUTE_FINDER_CURSOR_SECRET` with at least 32 characters, identical across instances/restarts. Provision a random secret in Secret Manager before any authorized deployment; grant the runtime service account access. Deployment script binds secret `outbound-route-finder-cursor-secret:latest`, overridable with `ROUTE_FINDER_CURSOR_SECRET_NAME`. Rotating it invalidates outstanding cursors. Local development/tests may use the per-process random fallback. Never place secrets in manifests or commit them. Deployment remains a separate explicitly authorized operation.

## Acquire inventory and artifacts

1. Obtain the official event edition page, official certification export or organizer calendar manually. Save dated source evidence and any edition-specific official map/download link in an operator-controlled archive. Record original HTTPS source URLs and observation timestamps, not local paths as public provenance.
2. Normalize an official certification export to JSON rows `{certificationId,name,year,city,distanceCategory,sourceUrl,distanceM?}`. The `certification-json` adapter accepts this local export; it does not scrape or claim automatic upstream coverage. A certification expiration or measurement date is **not** an event edition year; reconcile against the organizer's dated event page.
3. Optionally parse an acquired iCalendar feed. The adapter accepts unfolded VEVENT UID, SUMMARY, DTSTART, LOCATION and optional URL. It includes explicitly named marathon/half-marathon events; other events or missing location/date/UID are skipped. LOCATION is only a candidate city until human normalization. Recurrence expansion, generic race titles, remote downloading and provider-specific proprietary exports are not implemented.

```sh
# Output is a review array; flags are false/pending. Output must not already exist.
node dist/scripts/raceInventory.js certification-json /archive/certification.json /tmp/candidates.json https://official.example/export 2026-12-01T00:00:00Z
node dist/scripts/raceInventory.js calendar /archive/calendar.ics /tmp/calendar-candidates.json https://official.example/calendar.ics 2026-12-01T00:00:00Z
```

4. Review each candidate into a single manifest. Use `backend/fixtures/race-catalog/synthetic.json` as the schema example only; it is invented and permanently barred from publication. In a real manifest, use a stable operator-chosen course-edition id, meaningful city/aliases, official source link, edition year, dated edition evidence and source notes. A changed edition gets a different course id. Updated geometry/evidence of the same edition produces a new revision.
5. For geometry, manually download the organizer's GPX, KML or GeoJSON to a local archive only after reviewing acquisition terms. Keep original bytes; the importer records their SHA-256. Set `format` and pass the file during collect. A single continuous GPX track/route, one KML LineString, or GeoJSON LineString/Feature is accepted; disconnected/multiple tracks are rejected rather than stitched. The bounded parser rejects DTD/entity XML, invalid coordinates, degenerate geometry and oversized files. Maximum artifact 8 MB, 100,000 points; preserve altitude and point order.
6. Verify start-to-finish direction and the exact edition against the official dated map. Set `direction=source_race_order`, `geometryVerified=true` only after review. Record geometry redistribution permission/license URL and notes with `rights.status=permitted`; a downloadable file, certification listing or official map alone is not permission. Do not infer geometry rights from metadata rights.
7. If geometry reuse rights or course verification are pending, omit `format` and artifact. Publish a link-only entry only after verifying the event edition evidence (`evidence.verified=true`). Keep rights pending and everyday access unknown as appropriate. The official source/map link is the fallback; no inferred map tracing is published.

Source acquisition is deliberately local: no backend URL fetch/SSRF surface and no assertion that any live export is complete. The inventory adapter accepts operator-normalized official data and iCalendar, not a guaranteed federation-specific API integration. Synthetic fixture flags cannot be overridden for publication; no fixture CLI bypass exists.

## Collect, validate, stage and publish

Each step is separate and explicit. Collect computes a canonical sorted-key content hash/revision id; identical content and artifact bytes are idempotent even after JSONB key reordering. Evidence/rights edits require a new revision, never mutation of existing content. Artifact hashes are content provenance, not proof of rights.

```sh
node dist/scripts/raceCatalog.js collect /archive/reviewed-edition.json /archive/organizer.gpx
# Link-only: omit artifact and manifest format.
node dist/scripts/raceCatalog.js collect /archive/reviewed-link-only.json
node dist/scripts/raceCatalog.js validate race_rev_HASH
node dist/scripts/raceCatalog.js stage race_rev_HASH
# Requires separate authorization when publishing third-party assets:
node dist/scripts/raceCatalog.js publish race_rev_HASH
```

Collect validates schema, acquisition limits, coordinates and edition-year consistency. Validate checks immutable hash integrity; stage marks the candidate ready for operator review. Publication requires the staged state, verified dated matching-edition evidence, a non-synthetic source, and, for geometry, explicit permitted rights + rights URL + geometry verification + canonical direction. Pending or unlicensed geometry cannot be published. Link-only entries never return points. Operator-supplied verification flags reflect the operator's review; the backend cannot independently establish factual truth or grant permission.

Publishing atomically moves the edition's current pointer; earlier published revisions remain accessible and existing bookmarks stay pinned. Lifecycle/bookmark mutations serialize on the course row to avoid saving withdrawn content. Current publication changes do not silently upgrade pins. Production publication and deployment are never implicit consequences of collecting, staging, tests or merging code.

## Withdrawal and maintenance

```sh
# Revoke a particular geometry/evidence revision, including its saved pins:
node dist/scripts/raceCatalog.js withdraw race_rev_HASH
# Revoke every revision for a course edition:
node dist/scripts/raceCatalog.js withdraw-course stable-course-edition-id
```

Withdrawing the current revision clears its current pointer; no automatic fallback to old geometry occurs. Withdrawing an old revision leaves the newer publication intact. Whole-course withdrawal revokes all revisions. Withdrawn content cannot be republished under the same revision; a wholly withdrawn course remains blocked. Preserve audit/archive evidence outside app analytics. Existing offline client copies cannot be remotely erased by this API; refresh must honor 404 and stop offering revoked geometry. Never treat `verified_public` as live road-closure information.

Review official sources at least at each edition announcement, route change and rights withdrawal; compare artifact/content hashes, record fresh dated evidence in a new revision, validate/stage/review again. No autonomous fetcher, cron maintenance job, legal rights adjudication, live closure feed, map tracing or geocoding service is claimed by this implementation.

## Diagnostics and limits

`route_finder_result`, schema version 1, emits only `operation=find|detail|bookmark` and `result=success|invalid|not_found|failure`. Failure diagnostics include bounded category/Prisma code, never raw errors. Operator commands report bounded operation/outcome/validation categories; collect intentionally prints its revision id for the operator's next step. No query, location, route name/ID, geometry, source content, user identity or credentials enter general product analytics.

Search is token-based and indexed by current lifecycle/identity and existing community visibility indexes; it is not fuzzy full-text ranking. Database filtering avoids in-process catalog scans, but very large inventories should be profiled before adding specialized full-text/spatial indexes. Supported search and concurrency behavior is documented in [the API contract](route-finder-api.md).

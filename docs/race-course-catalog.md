# Race course catalog operations

Open for backend setup, private object storage, evidence/rights review, publication and withdrawal. This is operator-maintained inventory; there is no user-facing Collections feature. The backend implementation was deployed on 2026-12-17. Use the [laptop collector](race-collection-service.md) to privately acquire geometry from explicitly supplied sources before review. Broad crawling and automatic third-party asset publication remain deferred.

## Ownership and setup

- `RaceCourse` identifies an event + distance category, independent of year. Operators reconcile inventory candidates to this identity; adapter IDs are suggestions, not authoritative event matching.
- `RaceCourseRevision` is immutable metadata/provenance/rights plus content-addressed original and geometry references. Postgres never stores point arrays or original bytes. A meaningful route, provenance or rights change creates a new revision.
- `RaceCourseYear` is a lightweight public course/year view, with an opaque deterministic `race_year_…` ID and current association pointer. This preserves the v1 single-year result/detail/bookmark contract without copying geometry.
- `RaceCourseYearAssociation` carries immutable dated applicability evidence for one year + revision, with its own lifecycle. One revision can serve many verified years. Merely adding a year never changes revision ID. Changing association evidence creates a new association, not a revision. This is a join/evidence record, not a full event-edition snapshot.
- Bookmarks are scoped to user + year view and pin revision + association exactly. Same-year `isSaved` means any valid pin for that year, including on a different current revision. Saving 2026 does not mark 2025 saved. Account deletion cascades pins.

Existing community routes, community bookmarks and generation endpoints are unchanged. Finder filtering/pagination remains entirely in Postgres, with no object reads. Detail checks authentication, course/year/association/revision publication and withdrawal on every request before private geometry access. Course locks serialize publication, bookmarks and withdrawal; detail holds a shared lock until decode/response construction. Already delivered/offline copies cannot be remotely erased.

```sh
cd backend
npm ci
npm run db:generate
npm run build
DATABASE_URL=postgresql://fixture:fixture@localhost:1/fixture npx prisma validate
# Focused tests only; starts/deletes an isolated real local Postgres:
node --test dist/services/raceCatalog/domain.test.js dist/services/raceCatalog/geometry.test.js dist/services/routeFinder.postgres.test.js
```

### Fresh additive cloud installation

Production installation on 2026-12-17 found no race tables and added only the five current catalog tables. All 103 pre-existing table counts were preserved inside the same repeatable-read transaction. The catalog remains empty.

Use `backend/prisma/maintenance/install-race-catalog.sql` for an explicitly authorized **fresh** install. It aborts if any `RaceCourse*` table exists, installs the current tables/indexes/foreign keys, and verifies existing table counts before commit. Execute through a dedicated zero-retry Cloud Run Job with the database secret mounted by reference and the documented private VPC connection; inspect its exact command before execution. Do not print the database URL or use `db:push` against production. A local operator with an authorized database connection can run:

```sh
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f backend/prisma/maintenance/install-race-catalog.sql
```

For an existing catalog, inspect its schema/counts and obtain a reviewed backup/change plan before any change. The fresh installer deliberately refuses replacement.

### Historical unpublished schema replacement

The previous edition-centric catalog schema was never deployed. The historical replacement below intentionally resets **only race catalog tables and race bookmarks**, preserving users, community routes/bookmarks, activities and every other table. It does not convert staged old manifests or rewrite the existing local source archive. Re-review/reimport those sources into the current model when authorized.

This is **not the production deployment path**. Only for an explicitly authorized reset of an old development/staging race schema, use a reviewed backup before the replacement:

```sh
# From repository root; DATABASE_URL must name the intended authorized target.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f backend/prisma/migrations/20261218010000_course_revision_objects/migration.sql
cd backend
npm run db:push
```

The SQL transaction drops/recreates only five named race tables. It is destructive to race catalog staging, publications and pins; do not rerun after importing current records. Fresh local development/test databases can use the existing `db:push` workflow directly. Do not use a whole-database reset or assume `prisma migrate deploy` can bootstrap the repository's historical partial migrations. Database schema and runtime deployment remain separate explicitly authorized operations.

### Private object configuration

For local operator/test use only:

```sh
export RACE_CATALOG_LOCAL_OBJECT_DIR=/absolute/private/operator-archive/catalog-objects
# Then run collect/validation commands below. Local directories/files use 0700/0600 modes.
```

`RACE_CATALOG_LOCAL_OBJECT_DIR` is rejected under production/Cloud Run. Cloud code requires an explicit dedicated `RACE_CATALOG_STORAGE_BUCKET`; it never falls back to avatar/media buckets. Metadata-only Find/link detail works without object configuration. Geometry acquisition/detail fails closed when configuration is missing.

Production uses `outbound-494602-race-catalog` in `us-central1`. Runtime has the bucket-scoped custom role `raceCatalogObjectReader` containing only `storage.objects.get`; the separate Bruce operator handles acquisition. The production cursor secret is mounted from `outbound-route-finder-cursor-secret:latest`. See [the deployment record](backend-deploy.md#race-catalog-and-unified-finder--2026-12-17) for exact image, verification and rollback.

For another authorized cloud rollout, provision a **private** dedicated bucket with uniform bucket-level access and public access prevention enforced. Grant runtime identity only object-read access (`storage.objects.get`, with a narrowly scoped custom role if needed). Grant a separate operator identity object create/read permissions for immutable acquisition; no overwrite/delete or public ACL permission is needed. Do not grant anonymous read or reuse an existing public asset bucket. Provisioning/IAM, uploads and asset publication are not performed by code integration. `scripts/deploy-backend-gcloud.sh` binds `RACE_CATALOG_STORAGE_BUCKET` only when explicitly supplied; omission preserves its prior value, an empty value removes usable configuration. Do not configure the local adapter on Cloud Run.

Original bytes and geometry objects use separate `originals/sha256/HASH` and `geometry/sha256/HASH` keys. SHA-256 and size are verified on create/read. GCS writes use `ifGenerationMatch:0`; a 412 verifies existing bytes instead of trusting a collision. Payloads use `application/octet-stream`, no gzip Content-Encoding, private/no-store metadata, and decompression disabled on read. Local writes use exclusive temporary files and atomic hard-link publication; concurrent readers cannot see a partial object. Failed DB writes can leave immutable unreferenced objects; retain them pending a separately designed/authorized GC policy.

The initial codec is `coordinate-array-f64le-gzip-v1`: gzip of a little-endian uint32 point count followed by ordered tuples `[altitude-presence uint8, latitude float64, longitude float64, altitude float64 if present]`. It is lossless for finite coordinate doubles, including negative zero, altitude absence and repeated points/laps. It neither simplifies nor reconstructs routes, makes no routing calls and never reverses race direction. Geometry identity hashes the decoded binary array; compressed bytes have a separate object SHA. Different originals can share the same normalized geometry object. Limits: original/object 8 MB; 2–100,000 points; decoded geometry <=2,500,004 bytes. GCS reads destroy the stream after 12 seconds, bounding the shared course lock as well as bytes. Missing/corrupt/oversized/unsupported objects return generic HTTP 503 with safe bounded diagnostics, never successful empty geometry. Originals, object keys and bucket URLs never enter client DTOs; there are no signed/raw public download URLs.

Cursor production setup remains `ROUTE_FINDER_CURSOR_SECRET` >=32 characters shared across instances/restarts. Deployment binds Secret Manager `outbound-route-finder-cursor-secret:latest` (override `ROUTE_FINDER_CURSOR_SECRET_NAME`). Rotation invalidates pending cursors. Local tests may use a process-random fallback.

## Acquire and review manually

1. Obtain official dated event pages/maps and source artifacts manually after reviewing acquisition terms. Keep exact original bytes and dated evidence in an operator-controlled archive. Record original HTTPS source URLs/observation timestamps, never local paths as public provenance.
2. Optional local inventory adapters accept normalized certification JSON rows `{certificationId,name,year,city,distanceCategory,sourceUrl,distanceM?}` or acquired iCalendar VEVENT UID/SUMMARY/DTSTART/LOCATION/URL. Outputs are candidates `{manifest,year,evidence}`, not directly publishable records. Verification/rights remain pending. Reconcile candidate IDs to a stable event+distance course ID; certification IDs, measurement dates, expiration dates and calendar titles do not establish annual route applicability. Calendar recurrence expansion and proprietary federation integrations are not implemented.

```sh
node dist/scripts/raceInventory.js certification-json /archive/certification.json /tmp/candidates.json https://official.example/export 2026-12-01T00:00:00Z
node dist/scripts/raceInventory.js calendar /archive/calendar.ics /tmp/calendar-candidates.json https://official.example/calendar.ics 2026-12-01T00:00:00Z
```

3. Create a revision manifest using `backend/fixtures/race-catalog/synthetic.json` only as a schema example. It is invented and permanently barred from publication. `provenance` describes the revision source; annual evidence belongs in a separate association manifest. Keep event+distance identity stable. Source/provenance/rights changes intentionally produce new immutable revisions; annual applicability evidence alone does not.
4. For geometry, pass the acquired GPX/KML/GeoJSON original to collect with manifest `format`. A single continuous GPX track/route, KML LineString, or GeoJSON LineString/Feature is supported. Multiple/disconnected tracks, DTD/entity XML, malformed coordinates, degenerate geometry and oversized files are rejected. Preserve race order and altitude; no inferred stitching, tracing or geocoding.
5. Review exact start-to-finish direction and geometry. Set `direction=source_race_order`, `geometryVerified=true` only after verification. Record redistribution permission/license URL/notes with `rights.status=permitted`; a downloadable file, official map or certification alone grants no redistribution rights. Everyday road/trail access is separate (`unknown|race_day_only|verified_public`), never inferred from race authenticity.
6. Pending geometry/rights stays staged/private. A reviewed link-only revision omits `format` and artifact; it may retain pending geometry rights, but still requires verified dated year applicability before appearing in the finder. No unverified geometry can be published as a link-only workaround.

## Collect, validate, stage and publish

Each revision transition is explicit. Acquisition archives original bytes first, then compressed canonical geometry; DB rows contain only small metadata and immutable refs. Identical manifests + originals are idempotent. Canonical sorted-key hashing survives JSONB key ordering. Validation/staging/publication verify referenced geometry and original object integrity. Publication requires non-synthetic content and, for geometry, verified direction + geometry + permitted redistribution rights and URL. Operator flags attest review; the software cannot independently grant rights or establish factual truth.

```sh
# In backend/, with explicit local object directory or authorized private bucket:
node dist/scripts/raceCatalog.js collect /archive/reviewed-course.json /archive/organizer.gpx
# Link-only: omit format/artifact.
node dist/scripts/raceCatalog.js collect /archive/reviewed-link.json
node dist/scripts/raceCatalog.js validate race_rev_HASH
node dist/scripts/raceCatalog.js stage race_rev_HASH
# Third-party publication still requires separate authorization:
node dist/scripts/raceCatalog.js publish race_rev_HASH
```

Publishing a revision alone exposes no year result. Create `/archive/year.json` from `backend/fixtures/race-catalog/synthetic-year.json`, replacing its placeholder with the collected revision ID and real dated applicability evidence. Evidence must match its year, must not be future-dated, and must explicitly verify this exact revision applies that year. Do not associate today's course with historical years based on event existence.

```sh
node dist/scripts/raceCatalog.js associate-year /archive/year.json
# Use returned associationId (and retain returned yearId for detail/withdrawal):
node dist/scripts/raceCatalog.js validate-year race_assoc_HASH
node dist/scripts/raceCatalog.js stage-year race_assoc_HASH
node dist/scripts/raceCatalog.js publish-year race_assoc_HASH
```

Association publication requires verified matching-year evidence and an already published unwithdrawn revision. It atomically moves only that year's current pointer. To reuse the same revision for a second year, associate another explicit verified evidence document with the same revisionId. No geometry/revision copy occurs. Prior published associations remain historical access grants and keep valid bookmarks pinned; new current revision publication never upgrades them. An arbitrary published revision cannot be fetched/bookmarked under a year where it was never published.

## Withdrawal and maintenance

```sh
# Withdraw one applicability evidence mapping; other years/revisions remain valid:
node dist/scripts/raceCatalog.js withdraw-association race_assoc_HASH
# Withdraw ALL mappings/pins for this public year view:
node dist/scripts/raceCatalog.js withdraw-year race_year_HASH
# Withdraw revision across EVERY associated year and pin:
node dist/scripts/raceCatalog.js withdraw race_rev_HASH
# Withdraw the stable event+distance course across all years/revisions:
node dist/scripts/raceCatalog.js withdraw-course stable-event-distance-id
```

Withdrawal clears affected current pointers with no fallback to earlier geometry. Historical pinned mappings are checked independently of current pointers. Revocation is permanent for that association/revision/year/course identity; an old idempotent collect/associate request does not undo withdrawal. Different evidence can create a new association only while its year, revision and course remain active. A withdrawn revision needs a new reviewed revision; wholly withdrawn year/course identities remain blocked. DELETE bookmark remains available after withdrawal. Read-only published metadata without geometry remains distinct from object corruption, which returns 503.

Review official sources when each year is announced and whenever routes/rights change. New yearly evidence can reuse an unchanged revision. Geometry/provenance/rights changes require new collect/validate/stage/review; do not mutate existing records or infer annual reuse. The local collector runs on demand with operator-supplied sources. Publishing remains a separate reviewed operation.

## Diagnostics and verification limits

`route_finder_result` schema version 1 retains bounded `operation=find|detail|bookmark`, `result=success|invalid|not_found|failure`. Storage diagnostics distinguish missing objects, integrity/size, unsupported codec, decode failure, network read failure/timeout and missing configuration without paths/IDs/source contents. Operator outcomes are bounded; collect/associate intentionally print their IDs for the next explicit command. No query, location, name, geometry, user identity or credentials enter product analytics.

Focused tests exercise lossless compression, local atomic/create-only storage, mocked GCS preconditions/privacy/decompression/timeout, and real ephemeral Postgres HTTP searches, year reuse/access/pins/withdrawal, pagination and no finder object reads. These do not establish deployed bucket IAM, live GCS delivery or real third-party permission/applicability. Read-only compression experiments on an existing local source archive do not authorize importing, uploading or publishing it. API semantics are in [the backend-owned wire contract](route-finder-api.md).

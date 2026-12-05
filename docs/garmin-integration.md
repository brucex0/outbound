# Garmin Integration Direction

Open when planning Garmin account linking, activity import, training export, or a Connect IQ companion.

## Decision and status

- Bruce chose to document the companion options and **focus on Garmin integration first**. A Connect IQ watch app is deferred.
- Recommended sequence: Garmin Connect activity import, then export of Plainstride training workouts. This sequence is a proposal, not an approved detailed design or a claim of partner access.
- Business Starter approval for Activity, Training and Courses was observed in Garmin’s portal in December 2026. Credentials remain local. Account linking and running-summary import have separate local-only test harnesses; production linking/import/export and Connect IQ remain unimplemented. Existing Garmin-via-Apple-Health imports are separate.

## Application registration and privacy preparation

- Public notice source: `backend/src/routes/marketing.ts`, `/privacy/garmin`, linked from `/privacy`. It describes the **planned**, opt-in integration; deployment does not establish Garmin approval or working sync.
- Proposed API scope includes recorded activity dates, duration, distance, pace, heart rate, elevation, routes and account identity; selected workout instructions/schedule and course names/coordinates/points for export. Confirm actual entitlement and supported fields before implementation.
- Privacy commitments: planned Google Cloud processing; no sale, advertising, AI-provider disclosure, AI inference, or AI training/evaluation/improvement with Garmin data or Garmin-derived data. Access, correction, deletion and export requests are supported by contact. Keep Garmin-derived data out of existing AI request paths before enabling import.
- Disconnect contract: stop future sync, invalidate pending processing and remove stored credentials. Previously imported activities remain until the user deletes them or requests deletion. Account deletion removes the connection and associated account data subject to the main privacy policy's limited retention exceptions. Disconnect does not delete copies already exported to Garmin.
- Registration redirect URI: `https://run.plainstride.com/v1/integrations/garmin/oauth/callback`. Its current GET handler is an inert public landing mounted after the broad API IP rate limit and before account authentication. It does not parse, reflect, log, exchange or redirect OAuth query values; responses use `Cache-Control: no-store` and `Referrer-Policy: no-referrer`.
- The production callback still reserves an address only. The local-only harness below implements the approved OAuth/PKCE contract without enabling production linking. The inert production page emits no account-linking analytics.
- Current portal-observed status: approved Business Starter application with Activity, Training and Courses. Credentials are stored locally; no production configuration or deployment is included.

## Local-only OAuth linking milestone

- Engineering brief: authenticated local fixture -> one-use, 10-minute state owned by that fixture -> Garmin S256 PKCE consent -> Basic-auth code exchange -> bearer-verified provider identity and permissions -> authenticated-encrypted local connection store. Production callback and native apps remain unchanged. No database, import, training export, course export, refresh scheduler or production account association is created.
- Contract verified against Garmin's official [OAuth2PKCE 2.0 specification](https://developerportal.garmin.com/sites/default/files/OAuth2PKCE%202.0.pdf): authorize at `https://connect.garmin.com/oauth2Confirm`; exchange at `https://diauth.garmin.com/di-oauth2-service/oauth/token` using HTTP Basic; identity, permissions and registration deletion at `https://apis.garmin.com/partner-gateway/rest/user/{id,permissions,registration}`. Permissions response wraps an array in `permissions`. Do not substitute older public PDF endpoint/auth examples.
- `backend/src/services/garmin/oauth.ts` owns link state/provider contract; `localServer.ts` is an explicit standalone entry point, never imported by production. It refuses production environments and binds only `127.0.0.1:8787`, with no CORS or request query logging. It rejects browser Origin headers. Callback uses a fixed clean 303 result URL and no-store/no-referrer/CSP headers.
- Prerequisites: Node 22+, backend dependencies installed, and `~/.config/plainstride/garmin.env` containing `GARMIN_CLIENT_ID`, `GARMIN_CLIENT_SECRET`, `GARMIN_REDIRECT_URI`. The harness deliberately overrides the registered production redirect **in its local authorization request only**, defaulting to `http://127.0.0.1:8787/v1/integrations/garmin/oauth/callback`. `GARMIN_LOCAL_REDIRECT_URI` permits `http://localhost:8787` with the same exact path. It never changes Garmin registration or the credential file. Garmin's acceptance of a loopback override must be confirmed during actual consent; reaching login alone does not establish acceptance.
- Safe live topology: use the browser on this Mac with the loopback callback if Garmin accepts that explicit redirect. If Garmin refuses it, stop and request a registered test callback; never forward code/state through the inert production callback, cloud logs or a third-party tunnel. Existing port-3000 application/database are untouched.

```sh
npm run build --prefix backend
node backend/dist/services/garmin/localServer.js
```

In another terminal, request an authorization URL using the private local bearer file (do not print tokens or codes). Open only the returned authorization URL in this Mac's browser:

```sh
python3 - <<'PYLOCAL'
import json, pathlib, urllib.request, webbrowser
token = (pathlib.Path.home()/'.config/plainstride/garmin-local/session.token').read_text()
request = urllib.request.Request('http://127.0.0.1:8787/v1/integrations/garmin/oauth/start', method='POST', headers={'Authorization': 'Bearer '+token})
with urllib.request.urlopen(request) as response:
    webbrowser.open(json.load(response)['authorizationUrl'])
PYLOCAL
```

- Authenticated `GET /v1/integrations/garmin/status` returns only connection presence, expired-token boolean and supported permission categories; it never returns provider identity or tokens. `DELETE /v1/integrations/garmin` revokes Garmin registration before removing credentials; failures retain credentials for retry. No automatic refresh exists in this milestone, so expiration can block revocation and require consent removal from Garmin Connect directly. An authenticated start invalidates older pending attempts; disconnect and superseding starts also invalidate callbacks already in flight.
- The fixture uses an ephemeral signing key and a local Plainstride test principal, **not Bruce's existing production Plainstride account**. The private `session.token` is valid for this process only (maximum existing access-token lifetime, 24 hours); restarting invalidates it. The local directory is mode 0700, key/token files 0600, and `connections.enc` is AES-256-GCM encrypted including provider identity and tokens. One local process owns the store. Restart abandons pending states; encrypted connections survive. Do not copy this store/key to production. Deleting local files does not revoke Garmin consent: disconnect first, or remove consent in Garmin Connect.
- Tests: `npm run build --prefix backend && node --test backend/dist/services/garmin/oauth.test.js backend/dist/routes/garminRegistration.test.js`. They cover S256/Basic/latest endpoints, identity verification and isolation, encrypted restart persistence, state expiry/replay/denial/malformed requests, provider failure, identity collisions, superseding start/disconnect races and revocation retry. Real consent, redirect acceptance and account linking require a separate live result; mocks do not establish them.
- Result-only analytics: `garmin_link_result`, `schema_version=1`, `result=started|connected|denied|invalid_state|invalid_callback|provider_failed|identity_conflict|disconnected`. No codes, state, verifiers, credentials, provider/account identifiers, free-form errors or response payloads enter logs/analytics. Raw provider HTTP status is operational diagnostics only. No Garmin data enters AI paths.

## Local-only activity import milestone

- Engineering brief: official Activity API push JSON -> explicit fixture Garmin identity -> normalized running summary -> canonical Prisma `Activity` and statistics facts -> existing `/v1/activities` readback. One importer owns writes; the account planning lock serializes retries. No alternate history store, production endpoint, native integration, credentials, social publication, plan completion or AI processing is enabled.
- Contract source: official [Activity API 2.1](https://developerportal.garmin.com/sites/default/files/Activity_API%202.1.pdf), sections 4.1 and 6.1. Accept `{ "activities": [...] }` with `userId`, `summaryId`, `activityType`, Unix `startTimeInSeconds`, and positive integer `durationInSeconds`. Only `RUNNING` is imported; other sports return `unsupported`. The entire batch is validated before its transaction; mixed identities are rejected atomically.
- `activityId` accepts safe integer or string IDs and normalizes both to a string. When absent in the documented section 4.1 push, `summaryId` supplies identity. Stable SHA-256 of `[provider userId, activityId-or-summaryId]` becomes the opaque source `externalID` and deterministic UUID `clientActivityId`. Identity also remains scoped by canonical Plainstride user. A later distinct activity ID is **not** heuristically merged with a summary-only record; cross-feed identity reconciliation is a production prerequisite. A duplicate retains the original row and user edits, including deletion tombstones; update delivery semantics are deferred.
- Direct source is `clientData.source.kind = garmin`, distinct from `garminViaHealth`, with `displayName = Garmin Connect`. UTC timestamps are not shifted by device offsets. Distance/elevation stay meters. Canonical pace is seconds/km, derived as `durationInSeconds * 1000 / distanceInMeters` whenever distance is positive. Only when distance is absent or zero, use positive vendor minutes/km times 60, then positive speed meters/second as `1000 / speed`, else null. This single rule keeps pace coherent with persisted totals when vendor aggregates conflict (the section 6.3 example yields about 359.47 seconds/km despite its contradictory pace field). Optional heart rate, calories and elevation remain nullable. Device/name fields are bounded; unused raw vendor fields, routes and samples are discarded. Missing distance stays null in persistence; the existing list API renders missing distance as zero.
- `backend/src/services/garmin/activityImport.ts` writes canonical activities and derives facts via the shared `activityFact`/`identityColumns`. It deliberately bypasses normal upload orchestration because that route rebuilds guidance and enqueues planning. The local read server mounts existing activity serialization and blocks standard activity writes. No imported data enters AI calls or earns a workout association.
- Canonical `clientData.healthMetrics` includes nullable `averageHeartRateBPM` and `maxHeartRateBPM` plus required integer `heartRateSampleCount = 0` for summary imports, since no raw heart-rate samples were imported. If neither summary heart-rate value exists, the entire object is null. Omitting the sample count breaks native Codable restoration even when average HR is present.
- The standalone runner creates an ephemeral embedded Postgres on loopback port 54339 and API on `127.0.0.1:8788`. It refuses an inherited `DATABASE_URL`, production environment, or Cloud Run. It loads no env/credential file and does not touch the OAuth fixture or Bruce's existing local stack. Its first sample user ID establishes the explicit fixture mapping for that process. The sample itself stays outside Git. The private random bearer token is written under the printed temporary directory; do not print its contents. Stop the runner to discard this fixture database. This is not a Garmin push receiver or an OAuth-linked account.

```sh
npm run build --prefix backend
node --test backend/dist/services/garmin/activityImport.test.js
node backend/scripts/garmin-activity-local.mjs /private/path/official-sample.json
```

- Read imported data using authenticated `GET /v1/activities`; replay the same envelope with authenticated `POST /garmin-local/import`. Use the printed `session.token` as Bearer authorization. Replay returns the same canonical ID with `status = duplicate`; normal activity upload/edit/delete routes are blocked. Test clients should use isolated simulator data and this loopback base URL only.
- Official example evidence: section 4.1 is a complete push envelope but omits `activityId`. Section 6.3 is a detailed summary; testing it as a summary import requires wrapping it in the section 4.1 `activities` envelope and explicitly adding a synthetic fixture `userId`, `summaryId` and `activityId` if omitted. Record that transformation with test evidence. It verifies summary fields only, not route/sample ingestion, Garmin live delivery, real consent or a watch.
- Result-only local instrumentation: `garmin_import_result`, `schema_version=1`, `result=created|duplicate|unsupported|identity_mismatch|invalid_payload|persistence_failed`. Failure diagnostics also name the bounded operation `local_activity_import`. No account/activity/provider IDs, dates, metrics, coordinates, payloads or credentials are logged. Events remain local console output; no product telemetry delivery is added.
- Before production: durable authenticated push delivery and acknowledgment/retry policy; real linked-account mapping, refresh/revocation/disconnect races; update/deletion reconciliation; cloud/HealthKit deduplication; end-to-end no-AI data boundary across all consumers; consent, retention/deletion and native connected-source UX. Do not expose this harness publicly or point it at an existing database.

### Android handoff: direct Garmin activity import

- No Android code or installed build changes are included in this backend milestone. Consume the canonical account-scoped `GET /v1/activities` response through the existing activity repository; do not introduce a Garmin-specific history list or call the local import endpoint from the app. The fixture base is loopback `http://127.0.0.1:8788` with its process-private Bearer token. Use an isolated emulator and loopback forwarding (`adb reverse tcp:8788 tcp:8788`) if testing; never change production credentials or installed phone data for fixture checks.
- Map `clientActivityId` as the stable local UUID, adopt canonical server `id`, and preserve `clientUpdatedAt`, `updatedAt`, source `externalID` and deletion state through existing reconciliation. `clientData.source.kind = garmin` means direct Garmin Connect; `garminViaHealth` remains a distinct HealthKit-mediated provenance and must not be relabeled or guessed equivalent. Display `Garmin Connect` for this direct source. Dates are UTC instants, duration seconds, distance/elevation meters and average pace seconds/km; optional health metrics/calories live in `clientData.healthMetrics` / `clientData.energyKilocalories`. Route is absent in this summary milestone.
- The shared repository remains the cache/freshness owner: render observed persisted activities immediately; request `ensureFresh` through that owner, deduplicate overlapping reads, retain useful content on failure, and invalidate/reconcile after accepted imports instead of forcing a network read from each screen. Follow [Activity repository](activity-repository.md) for account scope, canonical identity adoption, sync watermarks and restart behavior.
- Before native enablement, test canonical source restoration and metric formatting; repeated/concurrent import replay and tombstones; numeric/string IDs and summary-only identity; account switch/cache isolation; restart/offline reconciliation; nullable heart rate/calories/elevation/route; unchanged existing `garminViaHealth`; and no inferred planned-workout association. Cross-source Garmin cloud/HealthKit duplicates require verified shared provenance or explicit conflict handling, never date/duration similarity. Summary-only IDs and later distinct activity IDs require explicit reconciliation before enabling both feeds.
- Privacy gate: keep Garmin and Garmin-derived content out of every AI request, assistant tool, guidance inference, prompt, analytics payload and AI training/evaluation path. Confirm this across repository projections and downstream consumers before enabling production/native imports. The local fixture has no AI or plan-completion orchestration; that isolation does not prove production consumers safe. Production linking, durable authenticated delivery, disconnect/revocation, deletion and user-facing sync states remain separate prerequisites.

## Separate Health Companion follow-up

- Assess Garmin Health Companion SDK separately for Bruce's live heart-rate and pace use case on iPhone and Android. It is outside the planned Garmin Connect cloud integration and this privacy addendum.
- Confirm supported devices, live metrics and sampling, phone/background behavior, consent, SDK distribution terms, and commercial or per-user costs directly with Garmin. Plainstride is free; do not assume that SDK access or production use is free, and do not commit to paid terms during the assessment.
- No live SDK, phone implementation, live data collection, or SDK privacy promise is included here.

## Access prerequisite

**Access prerequisite (now satisfied for the local OAuth milestone):** Bruce confirmed Business Starter approval and local credentials. Verify actual user limits, delivery contract and export entitlements before implementing import/export. The retained public references below describe the original access research, not current application status. Prepare Plainstride's activity-import and training-export use cases, privacy policy, account-linking/disconnect description, and expected initial user count for that request.

Public sources checked November 21, 2026:

- [Program overview](https://developer.garmin.com/gc-developer-program/overview/) advertises Business Starter access to Activity and Training, limited users, push-only delivery, and no historical backfill. Confirm the applicable commercial terms and limits with Garmin; the public page does not establish Plainstride's eligibility or approval.
- [Starter access request](https://www.garmin.com/en-US/forms/StarterGarminConnectDeveloperAccess/) exists, but requires JavaScript. Form submission and the full required fields were not verified.
- [Program FAQ](https://developer.garmin.com/gc-developer-program/enterprise/program-faq/) describes OAuth 2.0, distinguishes the Garmin Connect API and Connect IQ programs, and places detailed integration documentation behind approval.

Do not invent endpoint URLs, payloads, token lifetimes, webhook authentication, retry guarantees, or supported training semantics from these public descriptions. A Business Starter import must not promise historical Garmin activity import; reassess if Garmin grants a different delivery tier.

## Recommended phases

### 1. Account linking and new activity import

- After access, verify the approved API documentation and sandbox/sample delivery. Define supported sports and required versus optional metrics before building the adapter.
- Implement explicit per-account consent and a connected-source surface with connection state, last sync/result, retry guidance, and disconnect. Explain which workout data is imported, how it informs guidance, and any lack of backfill.
- Keep credentials server-side, encrypted at rest; follow Garmin's verified token refresh/revocation contract. Handle expired/revoked consent and account deletion. Disconnect must stop new processing, invalidate pending deliveries, and remove stored credentials; retain previously imported activities until user deletion or a deletion request, as disclosed in the Garmin privacy addendum.
- Persist accepted deliveries durably before acknowledging them according to the verified contract. Retry processing independently, tolerate duplicates/out-of-order deliveries, and use stable account/provider activity identity for idempotent ingestion. Define update/deletion behavior and safe diagnostics without raw health payloads or tokens.
- Normalize into the canonical activity pipeline rather than creating a second history store. Preserve activity/planning/statistics reconciliation and downstream consumers, including Circle contribution rules.
- Resolve **Garmin cloud + HealthKit duplicates** before enabling both paths: the same Garmin activity can already arrive as `garminViaHealth`. Different provider identifiers cannot be assumed equal. Prefer verified shared provenance; define conservative fallback matching and conflict handling, source precedence, enrichment, and deletion behavior. Do not merge activities solely because dates or durations resemble one another.
- Acceptance details still to decide: automatic import versus selection, supported sports/metrics/routes, freshness expectations, update reconciliation, duplicate confirmation UX, and treatment of disconnected/reconnected accounts. Account linking alone is not end-to-end import acceptance.

### 2. Training workout export

- Validate Garmin Training API capabilities and device support against Plainstride's actual prescriptions: warm-up/cooldown, interval repeats, time/distance targets, effort/pace bands, run/walk, and scheduled dates/timezones.
- Start with a bounded supported subset; make unsupported semantics visible rather than silently weakening a workout. Decide whether export is explicit or automatic, which calendar horizon is sent, and how edits, reschedules, deletion, retries, and disconnect affect already-exported workouts.
- Persist durable export identity and revision mappings so retries do not duplicate workouts. Avoid import/export loops. A returned activity must not earn exact planned-workout completion from a similar date/duration alone; retain the issued-prescription identity contract or leave it unassociated.
- Verify the complete path on a supported Garmin device: exported prescription, Garmin delivery/scheduling, recorded completion, cloud return, and one canonical Plainstride activity. Export acceptance and device availability are separate states.

### Implementation references

- `backend/src/routes/activities.ts`: existing import-source identity, transaction locking, canonical activity ingestion and reconciliation. Its current source allowlist includes `garminViaHealth`, not a verified direct-Garmin source contract; direct ingestion needs an explicit adapter/model decision.
- `backend/prisma/schema.prisma`: canonical `Activity` and existing source/recording identity fields. Define connection, durable delivery, provider identity and export mappings only after the partner contract is known.
- [Activity repository](activity-repository.md) and [performed-workout receipts](performed-workout-sync.md): canonical identity adoption, durable acknowledgements, revision ordering, exact completion association and transaction lock order. Reuse these guarantees for cloud ingestion; do not infer prescription credit from imported workout metrics.
- `backend/src/routes/planning.ts`, `backend/src/services/planning/types.ts`: existing today/state/suggestion responses and structured workout blocks. [Account calendar](account-calendar.md) owns logical schedule dates and account timezone handling.
- [Device integration](device-integration.md): existing HealthKit foundation and source attribution. [Backend architecture](backend-architecture.md): domain boundaries. [Product analytics](product-analytics.md): event/privacy contract.
- Instrument bounded link/import/export/disconnect outcomes, duplicate decisions and normalized failure categories in the implementation. Exclude tokens, provider/account/activity identifiers, workout metrics, coordinates, exact dates and raw payloads. Keep operational processing identities in access-controlled durable records, not product analytics.

## Deferred Connect IQ options

Connect IQ companion distribution is separate from Garmin Connect API approval. Neither option below requires Garmin cloud integration; neither is committed work.

| Option | Smallest useful scope | Rough effort |
| --- | --- | --- |
| Offline warm-up/stretch helper | Bundle Before run and a short after-run routine; exercise, side, countdown, pause/skip and vibration. No login, sync, recording, editor, narrated audio or new illustration system. | 2–4 engineering days for a prototype; 5–8 total for a polished release candidate and submission preparation. |
| Today workout viewer | Link a Plainstride account, fetch today's summary/steps, retain an offline cache with clear date/staleness and rest/completed states. No recording or Garmin cloud API. | 10–15 engineering days for a production-ready candidate, including secure pairing and device checks. |

Estimates assume one focused engineer, a narrow supported Garmin device family and access to a real device. They include implementation and basic device validation, exclude store review/waiting time, and do not guarantee approval. Broader device coverage, artwork, audio or new training execution materially changes the scope. Cloud integration cannot be estimated responsibly until access and detailed contracts are confirmed.

- Helper content already exists in `shared/stretch/catalog.json`: 40 movements, nine templates, EN/ES/ZH instructions, durations, bilateral and equipment/floor flags. See [stretch routines](stretch-routines.md) for safety cues and timer semantics; the watch player still needs its own implementation.
- Viewer data already exists under `/v1/planning/today` and `/v1/planning/activity-suggestion`, including title, duration, effort and steps; suggestions carry cache validity metadata. Missing work includes secure device pairing/approval, appropriately scoped watch credentials, refresh/revocation, a compact response, and watch UI/cache/error states. Existing phone sessions are not a ready-made watch-pairing flow.

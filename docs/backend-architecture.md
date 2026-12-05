# Backend Architecture

Open this when planning backend implementation, changing server boundaries, or deciding whether logic belongs on-device or in Cloud Run.

## Current Server Shape

Today the backend already has the right high-level container shape:

- one Hono service in `backend/src/index.ts`
- route modules for `auth`, `activities`, `assistant`, `guide`, `recognition`, `social`, and `media`
- Prisma + Postgres schema in `backend/prisma/schema.prisma`
- Cloud Run deployment path documented in `docs/backend-deploy.md`

Current strengths:

- assistant chat already works without a database
- database-backed routes are grouped by domain instead of one large file
- iOS sends a Plainstride access token obtained from a Keychain-backed first-party session
- guide profile rebuild logic exists and can evolve instead of being rewritten
- authenticated activity ingest now has an initial idempotent path using client-generated activity IDs

Current gaps:

- authenticated identity is not enforced on the server yet
- routes trust client-supplied `userId` and `firebaseUid`
- activity sync retries and media sync are still lightweight, even though base ingest is now idempotent
- media upload flow is placeholder-level
- async work is done with in-request fire-and-forget logic
- readiness history and deeper plan adaptation are still lightweight, although active training plan state and deterministic plan recommendation/today logic now live on the backend
- social routes are still prototype-grade and not aligned with the current iOS local-first Social tab

## Architecture Principles

- Keep recording, local save, and offline UX on-device.
- Keep synced identity, derived guide state, plans, and social state on the backend.
- Treat activities as the canonical workout fact that downstream systems build on.
- Keep the backend as a modular monolith until product and traffic clearly justify splitting services.
- Use deterministic rules for safety-critical progression logic and AI for explanation, summarization, and rewriting.
- Prefer app-shaped API responses over exposing raw database rows.

## Assistant Interpretation Boundary

- `POST /v1/assistant/interpret` is an authenticated, rate-limited language interpretation endpoint, used when iOS Apple Intelligence is unavailable or fails. It accepts a prompt (up to 4,000 characters), bounded context (8,000), and up to six role/text messages (1,000 characters each).
- `services/assistantInterpretation.ts` uses the existing structured-AI reliability layer with a 12-second budget and schema validation. Output is an operation, capability/task, optional allowed destination/sport, explicit duration/distance/pace components, local date/time, indoor flag, and clarification. It never executes a mutation or reads account data.
- Client validation, review, and existing server confirmation remain the action boundary. Missing fields are null and preserve the current draft. No schema migration is required. Deploy this route before releasing the iOS typed-interpreter client; existing Android and companion endpoints remain unchanged.
- Invalid requests return validation errors; unauthenticated calls return 401; generation failure returns a generic 503. Logs contain only operation/error class, while the reliability layer records safe provider diagnostics. Prompt, context, draft values, and model output are not logged.

## Personalization Contracts

- `backend/src/services/personalization/contracts.ts` owns runtime-validated V1 DTOs for calibration, confidence-bearing runner insights, readiness, workout feedback, and adjustment proposals.
- `backend/src/services/personalization/calibrationTemplates.ts` owns the three reviewed, non-maximal calibration workouts and scales them from the runner's comfortable duration.
- `backend/src/services/personalization/personalizationService.ts` persists runner facts, idempotent readiness and feedback, calibration progress, evidence-backed insights, immutable runner-model versions, and proposed adjustment decisions.
- `backend/src/routes/personalization.ts` exposes authenticated snapshot, profile, readiness, feedback, and adjustment-decision routes under `/v1/personalization`.
- `POST /v1/personalization/adjustments/preview` previews a one-off workout alternative, using the current canonical `suggestionId`, `workoutId`, `validForDate` and bounded readiness-choice enum. It writes only a proposal; it does not record readiness, health/safety evidence, or change the plan. The existing readiness route remains a genuine check-in for existing iOS callers.
- Preview decisions are account-scoped and serialized. Reject leaves the workout/recommendation unchanged. Accept validates the current day, selected workout and original snapshot: a planned adjustment resizes only that row and its timed blocks/steps, retaining the normal 15-minute main running phase unless short sessions were explicitly enabled. A daily recommendation stores a same-day override in the existing proposal JSON; canonical date/fingerprint, newer readiness and safety checks invalidate it. It never silently adjusts another upcoming workout. No schema migration or reset is required.
- Focused regression: `cd backend && npm run build && node --test dist/services/personalization/workoutAdjustmentPreview.test.js`. These tests use the actual services/suggestion engine with isolated in-memory Prisma delegates, without production database access. Deploy the backend through `scripts/deploy-backend-gcloud.sh` before installing the Android client that uses preview; the standard pinned-image/schema/health workflow still applies.
- `contracts/personalization/v1/` contains canonical JSON examples shared with the iOS Codable model in `Domains/Athlete/PersonalizationContracts.swift`.
- Planning persistence and routes should adopt these contracts rather than extending the legacy free-form `GuideProfile.memorySnapshot`.

## Recommended System Shape

Start with one Cloud Run service backed by Postgres and object storage.

Core components:

- `api`: Hono app serving versioned REST endpoints under `/v1`
- `db`: Postgres via Prisma for durable product state
- `media storage`: Google Cloud Storage for activity photos and future derived media
- `jobs`: async workers for plan recompute, feed fanout, and notifications
- `auth`: Plainstride access-token verification, with temporary opt-in legacy Firebase verification

This is still one product backend, but with explicit module boundaries:

- `identity`
- `activities`
- `guide`
- `assistant`
- `plans`
- `recognition`
- `social`
- `safety`
- `gear`
- `media`
- `notifications`

## Source Of Truth Split

Client should own:

- live recording session state
- local activity save and offline history
- cached guide profile and plan snapshots
- offline fallback suggestions and assistant fallback replies
- optimistic UI for syncable actions

Backend should own:

- authenticated user identity mapping
- complete account statistics, derived activity facts, and revisioned snapshots (`docs/account-statistics.md`)
- synced activities and media metadata
- guide profile artifacts and weekly review generation
- active plan state, readiness history, and adaptation logic
- account-owned recognition awards and share eligibility
- social graph, posts, reactions, comments, clubs, and rival state
- server-side AI orchestration and provider keys

## Domain Boundaries

### Identity

Responsibilities:

- verify asymmetric Plainstride access tokens and optionally accept legacy Firebase bearer tokens
- map `(provider, providerSubject)` identities to an internal `User`
- issue 15-minute access tokens and atomically rotate opaque 30-day refresh tokens
- provide authenticated `me` endpoints
- delete the authenticated user's relational data and revoke Apple authorization through a recently reauthorized `DELETE /v1/auth/me`
- own avatar upload and removal through authenticated `PATCH`/`DELETE /v1/auth/me/avatar` endpoints
- persist the versioned account preference snapshot exposed by `GET`/`PUT /v1/auth/me/preferences`, including measurement and temperature units, coaching/voice configuration, appearance/theme, gear defaults, music choices, and activity-setup defaults

Rules:

- do not trust `userId` from request bodies when auth is present
- derive current user from verified token
- support local-only app mode by letting the client skip backend sync entirely when not signed in with Firebase
- keep user-owned relations cascade-safe so account deletion removes associated activities, plans, personalization, safety, and social records
- persist revisioned stretch and launch configuration through `GET`/`PATCH /v1/auth/me/configuration`; see `docs/account-preferences.md` for ownership, conflict/reset policy and additive-table deployment
- validate preference snapshots at the API boundary and keep provider authorization or transient playback/session state out of the snapshot
- accept omitted nullable preference members from Codable clients and normalize them to explicit `null` before persistence

### Activities

Responsibilities:

- ingest completed activities from the phone
- `GET /v1/activities` returns up to 200 records (including deletion tombstones), ordered by `startedAt DESC, id DESC`; `nextCursor` is an opaque start-time/ID boundary and `hasMore` uses one-row lookahead. Clients should use the cursor; validated offset pagination remains available for current Android clients and staggered client/server rollout. No database rebuild is required.
- store normalized workout metadata
- store the client-generated finish reflection shown after Save Activity
- attach route summaries and photo metadata
- normalize uploaded route points into an `Activity.route` GeoJSON Feature, using `[longitude, latitude, altitude]` coordinates when altitude is available and preserving per-point timestamps/vertical accuracy in route properties
- trigger downstream guide and plan work
- reconcile every canonical saved running activity into each eligible Circle week by activity start time; activity deletion removes the same idempotent contributions
- correct outdoor route altitude against global Mapzen terrain tiles before local save; the authenticated `POST /v1/elevation/correct` boundary accepts at most 512 sampled coordinates, never logs coordinates, and returns a distance-smoothed `terrain-v2` profile plus directional cumulative gain; see `docs/activity-detail.md` for algorithm and client refresh policy

Rules:

- activity ingest must be idempotent
- server should store one canonical activity per logical workout
- `src/services/indoorCorrections.ts` validates explicit indoor totals and retains manual elevation during raw upload reconciliation; see `docs/indoor-equipment.md` for the correction contract
- route and photo visibility must be policy-controlled, not implied by raw storage
- Circle reconciliation is best effort after canonical save/delete and must never make the activity operation fail

Recommended API shape:

- `POST /v1/activities`
- `GET /v1/activities`
- `GET /v1/activities/:id`

Recommended first response model:

- canonical server `id`
- accepted sync status
- timestamps
- media upload state
- optional lightweight derived summary for the UI

### Recognition

Responsibilities:

- persist one durable award per account and badge;
- backfill deterministic awards from synchronized activity and Social history;
- accept exact-context client claims that cannot be reconstructed from server facts;
- expose only the explicitly shareable subset to accepted connections.

Current API shape:

- `GET /v1/recognition`
- `POST /v1/recognition/claims`
- `GET /v1/social/users/:id/profile`

Rules:

- the backend collection is canonical while iOS keeps an account-scoped offline cache;
- award writes are idempotent through `(userId, badgeId)` uniqueness;
- activity deletion does not revoke an already earned award;
- friend-facing profile responses must enforce accepted-connection visibility and the badge share-eligibility flag.

### Guide

Responsibilities:

- persist guide preferences and derived guide profile
- rebuild profile artifacts after activity sync
- generate weekly review and compact guidance context

Rules:

- keep the downloadable guide payload stable and versioned
- do not make the device fetch large raw history for everyday guide use
- move analysis and rebuild work out of request handlers into jobs

Recommended API shape:

- `GET /v1/guide/profile`
- `POST /v1/guide/rebuild`
- `POST /v1/guide/customize`
- `POST /v1/guide/weekly-review`

### Live Coaching Audio

Responsibilities:

- authenticate the current Plainstride user and create one provider-neutral coaching session per workout;
- compile bounded session context once, resolve entitlement/rollout, and pin an eligible provider route and product voice for the session;
- accept only semantic moments plus bounded live-state fields, enforce idempotency/quotas/deadlines, and return dynamic WAV audio or a reviewed fixed-pack key;
- keep provider credentials, model IDs, prompts, voice mappings, health state, and operational metrics server-side;
- generate and publish immutable, checksummed fixed packs through a separate explicit review pipeline.

Current API shape:

- `GET /v1/live-coach/config`
- `GET /v1/live-coach/catalog`
- `POST /v1/live-coach/sessions`
- `POST /v1/live-coach/sessions/:sessionId/cues`
- `POST /v1/live-coach/sessions/:sessionId/cues/stream`
- `POST /v1/live-coach/sessions/:sessionId/cues/cached`
- `POST /v1/live-coach/sessions/:sessionId/phrases/:phraseId/audio`
- `POST /v1/live-coach/sessions/:sessionId/end`

`src/services/aiProviders/` owns generic routing, capabilities, health, validation, and the Alibaba adapter. `src/services/liveCoach/` owns product catalog, access, context, cue policy, fallbacks, session persistence, and orchestration. Routes must not import vendor types. Configuration defaults to `disabled`; enabled modes fail startup unless the reviewed pack and required provider configuration are complete.

### Assistant

Responsibilities:

- answer product discovery, navigation, support, brainstorming, and planning prompts
- pull in lightweight structured user context from guide, activity, and plan domains
- return concise app-aware replies

Rules:

- keep provider keys on the server
- derive user identity from auth, not request JSON
- keep the endpoint stateless, but enrich output over time

Implemented evolution:

- `POST /v1/companion/turns` is the authenticated orchestration boundary.
- `ContextCompiler` retrieves bounded current state, runner beliefs, episodes, conversation checkpoint, and fresh situational signals, then persists a context manifest.
- Companion and live-coach situational context share the same activity provenance filter: same-user canonical IDs and case-insensitive client UUIDs resolve in batches, including tombstones, and direct Garmin completions are excluded at intake and replay. Old automatic `ios-today` requests with excluded or unresolved completions replace client activity prose, messages and entity IDs with server-owned intent. Automatic Today checkpoints are neither replayed nor rewritten; existing records remain stored. User-authored conversations and native/Apple Health signals retain their behavior. Suppression logs contain only operation/reason and counts, never IDs or summaries.
- Typed candidate generation, policy validation, permission tiers, and the action ledger prevent the model from mutating plans directly.
- `/v1/assistant/chat` remains a compatibility adapter and delegates to the companion kernel when authenticated database context is available.
- Memory inspection, correction, forgetting, situational signal intake, action decisions, and compiled session briefs live under `/v1/companion`.

### Plans

Responsibilities:

- store one active training plan per authenticated user
- serve the structured plan template catalog and recommendation candidates
- compute current-week progress from synced activities
- compute the `today` recommendation, including readiness-based softening
- explain why a recommendation fits and what tradeoff it carries

Rules:

- backend owns progression and adaptation logic
- AI explains plan logic but does not invent progression from scratch
- plan state must be cacheable on-device for offline rendering

Current API shape:

- `GET /v1/planning/standalone-workouts`
- `GET /v1/planning/recommendations`
- `GET /v1/guide/plans/state`
- `POST /v1/guide/plans/recommendation`
- `POST /v1/guide/plans`
- `GET /v1/guide/plans/active`
- `GET /v1/guide/plans/active/week`
- `DELETE /v1/guide/plans/active`
- `GET /v1/guide/today`

### Feedback

Responsibilities:

- accept authenticated in-app bug reports and suggestions
- relay the authenticated user ID and email, current app page, optional app/device diagnostics, privacy-filtered recent app logs, and the user-approved screenshot by email without database storage
- keep delivery and storage mechanics out of the client UI

Current API shape:

- `POST /v1/feedback`

Next plan work:

- persist readiness check-ins instead of accepting readiness only as request context
- link planned sessions to completed activities for adherence analytics
- add explicit adaptation records when weekly shape changes

### Social

Responsibilities:

- follow graph
- posts from activities
- reactions and comments
- later clubs, rivals, challenges, and live presence

Rules:

- treat feed as a read model, not the source of truth
- start with simple durable objects before fanout complexity
- default privacy should be conservative because activities include route and photo data

Recommended early API shape:

- `GET /v1/social/feed`
- `POST /v1/social/posts`
- `POST /v1/social/follow`
- `DELETE /v1/social/follow/:targetUserId`
- `POST /v1/social/reactions`
- `POST /v1/social/comments`

### Your Circle

`backend/src/routes/circles.ts` and `backend/src/services/circles.ts` own the permanent invitation-only Circle slice. Prisma stores lifecycle, server-owned invitations, membership snapshots/preferences, immutable Circle-week intervals, optional focus configuration, personal commitments, activity-backed contributions, one-time completion presentation, preset Cheers, and the account-owned primary Circle selection. All Circle reads and mutations derive identity from authentication, enforce active membership or a valid invitation, and recheck accepted connections, blocks, and each Circle's snapshotted member limit. `CIRCLE_MEMBER_LIMIT` configures new-Circle capacity and the list response exposes the current creation policy to clients.

`POST /v1/activities` and activity deletion invoke the idempotent Circle reconciler after the canonical activity operation. The reconciler assigns all canonical activity types by actual start time, permits one contribution per Circle week, handles multiple active Circles, and recomputes deletions. Its failures are logged and never fail activity save or deletion. Authenticated Circle responses include the trusted workout summary defined in `docs/your-circle.md` for the most recent current-week activity per member; internal activity IDs, routes, reflections, and companion context stay server-side.

### Safety

Responsibilities:

- create and end trusted live-share sessions
- receive throttled live location updates during an active workout
- serve time-limited public live-view links
- expire stale shares and avoid long-term high-resolution location retention

Rules:

- live sharing is off by default and explicit per session
- public links use unguessable tokens stored hashed server-side
- recipients can view only the active shared session, not the runner's profile or history
- route privacy zones should be designed before broad route sharing or public live maps

Recommended early API shape:

- `POST /v1/safety/live-shares`
- `GET /v1/safety/live-shares/:id` (authenticated owner-only app lookup)
- `PATCH /v1/safety/live-shares/:id/location`
- `POST /v1/safety/live-shares/:id/end`
- `GET /live/:token`
- `GET /v1/safety/trusted-contacts` (authenticated; returns the account's trusted-connection ids and default)
- `PUT /v1/safety/trusted-contacts` (authenticated; validates every id is an accepted connection)

Current V1:

- `backend/src/routes/safety.ts` implements the API above.
- `GET /live/:token` serves the public viewer HTML, and `GET /live/:token?format=json` serves the polling payload.
- `SafetyLiveShare` stores session state, hashed token, expiry, latest location, route preview, elapsed time, and distance.
- `SafetyLiveSharePoint` stores live-share points for the active session history.
- `SafetyTrustedContact` stores the runner's trusted connections (`userId` + `contactId`, unique per pair, default flag) so the list survives delete/reinstall; removing a connection clears the pair for both sides.
- Trusted contacts reference in-app connections only — the phone contact book is never persisted server-side.
- Public tokens are random 32-byte base64url strings and only SHA-256 hashes are stored.
- iOS throttles updates to every 10 seconds or 25 meters and continues recording if sharing fails.

### Gear And Runner Utilities

Responsibilities:

- store shoes and later other gear
- attach gear to activities
- preserve source attribution for local, HealthKit, file, manual, and vendor imports
- support manual activity edits without hiding the original source
- support computed runner stats such as PRs, HR zones, cadence, and race predictions

Rules:

- start local-first on the client, then sync once authenticated activity sync is stable
- distinguish manual edits, imported workouts, and Outbound-recorded workouts in UI and API payloads
- do not fabricate cadence or detailed HR zones when the source data does not provide enough samples

Recommended early API shape after activity sync:

- `GET /v1/gear`
- `POST /v1/gear`
- `PATCH /v1/gear/:id`
- `POST /v1/activities/:id/gear`
- `PATCH /v1/activities/:id`

### Media

Responsibilities:

- create signed upload URLs
- confirm uploads
- bind photos to activities the current user owns
- later generate thumbnails or derivatives

Rules:

- the client should upload directly to storage when possible
- the server should validate ownership on confirm
- storage keys should be opaque and server-issued

## Data Model Direction

Keep the current tables as a starting point:

- `User`
- `GuideProfile`
- `Activity`
- `Photo`
- `Post`
- `Follow`
- `Reaction`
- `Comment`
- `ActiveTrainingPlan`

Add first:

- `clientActivityId` on `Activity` for idempotent sync
- `visibility` on `Activity`
- `syncSource` on `Activity`
- `uploadStatus` on `Photo` or separate media fielding if needed

Add after the first server-owned plan pass:

- `Goal`
- `PlanWeek`
- `PlannedSession`
- `ReadinessCheckIn`
- `PlanAdaptation`
- `SafetyShareSession`
- `GearItem`
- `ActivityGear`
- optional `ActivityEdit` audit records

Keep `route` as JSON for the first implementation unless query requirements force a separate route table.

## Auth And Request Model

Current boundary:

- verify native Apple credentials on the backend and issue Plainstride access plus rotating refresh sessions
- temporarily accept legacy Firebase tokens only when the documented migration flag is enabled
- attach provider-neutral identity metadata to request context and resolve it to an internal `User`
- keep one `AuthIdentity` row per unique provider subject; email equality alone never links established accounts
- store the latest accepted Terms version and timestamp on `User`; new sign-ins accept the disclosed current version, and session responses drive material-update reacceptance
- keep authenticated self-service endpoints free of caller-supplied `userId` values

Preferred route style:

- `GET /v1/me`
- `GET /v1/guide/profile`
- `POST /v1/activities`
- `GET /v1/social/feed`

Avoid:

- `GET /v1/guide/:userId/profile`
- `GET /v1/social/feed/:userId`
- `POST /v1/activities` with trusted body `userId`

## Async Work Model

Do not keep long-term product logic in request-time fire-and-forget closures.

Move these into explicit jobs:

- guide profile rebuild after activity ingest
- plan adherence update after activity ingest
- daily recommendation recompute after readiness check-in
- social feed fanout and notifications later

Initial implementation can use a simple database-backed job table or a managed queue, as long as handlers only enqueue work and return quickly.

## Recommended API Cleanup Order

### Milestone 1: Authenticated Foundation

Goal:

- make the current backend safe and consistent enough to build on

Deliver:

- Firebase auth middleware
- authenticated `GET /v1/me`
- authenticated `GET /v1/guide/profile`
- authenticated `POST /v1/guide/rebuild`
- authenticated `POST /v1/activities`
- removal of trusted path/body identity on core routes
- route handlers refactored to call service-layer functions

Notes:

- keep backward compatibility only if the iOS app still needs it during rollout
- prioritize `assistant`, `guide`, and `activities` over `social`

### Milestone 2: Idempotent Activity Sync

Goal:

- support reliable cloud sync from the local-first app

Deliver:

- `clientActivityId` on activity ingest
- duplicate-safe create or upsert behavior
- ownership checks on media confirm
- server-issued upload keys
- normalized activity response payloads

### Milestone 3: Guide Pipeline Hardening

Goal:

- make synced guidance dependable and cheap to evolve

Deliver:

- explicit guide service layer
- background jobs for guide profile rebuild
- stable versioned guide payload contract
- weekly review endpoint retained but moved off fragile inline assumptions

### Milestone 4: Plans Domain

Goal:

- move plan logic from local-first prototype toward server-owned progression

Deliver:

- Prisma models for goals, plans, readiness, and adaptations
- deterministic recommendation engine on the backend
- authenticated plan and readiness endpoints
- on-device caching of last-known plan snapshot

### Milestone 5: Social V1

Goal:

- replace prototype social persistence with authenticated backend objects

Deliver:

- authenticated follow graph
- activity-backed post creation
- reactions and comments
- feed read endpoint shaped for the app

Defer:

- clubs
- rivals
- challenges
- live relay presence

### Milestone 6: Jobs, Notifications, And Read Models

Goal:

- support product loops that depend on asynchronous work

Deliver:

- durable job execution path
- plan refresh jobs
- guide summary jobs
- notification triggers
- feed projection if needed

## Suggested Codebase Refactor

Without splitting services, reorganize the backend into clearer layers:

- `src/index.ts`
- `src/middleware/auth.ts`
- `src/routes/*.ts`
- `src/services/*.ts`
- `src/repositories/*.ts`
- `src/jobs/*.ts`
- `src/types/*.ts`

Use this division:

- routes validate input and map HTTP to domain calls
- services own domain logic
- repositories wrap Prisma queries
- jobs perform async follow-up work

## iOS Rollout Notes

The iOS app already sends Firebase tokens through `APIClient`, so the first rollout can be incremental:

- keep local-only behavior when Firebase is unavailable
- call authenticated server routes only for Firebase-backed sessions
- continue using local cache as the offline fallback
- keep assistant fallback paths intact while backend contracts stabilize

## Decisions To Keep Stable

- modular monolith first
- Postgres behind the API, not direct client DB access
- local-first recording and save flow
- backend-owned plan and guide derivation
- explicit privacy boundary for route and photo sharing

## Open Questions

- whether to use a database-backed job table or a managed queue first
- whether route geometry remains JSON long-term or becomes its own table
- whether social feed should use fanout-on-write early or stay query-built longer
- when to add comments and clubs relative to plan work

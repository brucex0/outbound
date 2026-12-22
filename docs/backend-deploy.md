# Backend Deploy

Open this when deploying or reconfiguring the GCP backend for Outbound.

## Current Deployment Shape

- Backend source lives in `backend/`.
- Runtime target is Google Cloud Run.
- The backend is now built as a standard Node service from `backend/Dockerfile`.
- Production assistant chat, weekly reviews, and live-coach planning use `gpt-6-luna` through the OpenAI Responses API, with `OPENAI_API_KEY` mounted from `outbound-openai-api-key`. The deploy helper preserves this production route; other environments default to Gemini. `APP_AI_MODEL` and `GEMINI_LIVE_COACH_PLANNER_MODEL` override the message and coaching workloads. Training-plan intake/adjustment stays on Gemini; Google TTS still uses runtime identity. Qualification and current revision: `docs/ai-reliability.md`.
- Database-backed routes intentionally return `503` when `DATABASE_URL` is unset.
- Repo-local npm installs should use the committed `.npmrc`, which points this repo at the public npm registry instead of a machine-level override.
- Production Postgres lives on the dedicated, private Cloud SQL instance `outbound-494602:us-central1:outbound-db`.
- The database on that instance is `outbound`; the old shared Boatshare database is no longer a runtime dependency.
- The live Cloud Run service has `DATABASE_URL` configured and database-backed routes are active.
- The `User` schema stores the current Terms version and acceptance time. Deploy `prisma db push` before releasing an iOS build that sends `termsVersion` or presents the reacceptance gate.
- User-uploaded avatars use the `outbound-494602-avatars` GCS bucket in `us-central1`; Cloud Run sets `AVATAR_STORAGE_BUCKET=outbound-494602-avatars` and its runtime service account has object access there. Private activity photos use `MEDIA_STORAGE_BUCKET` when set and otherwise fall back to `<project-id>.firebasestorage.app`.
- Activity photos use the private `activity-photos/<user-id>/<activity-id>/` prefix. The API validates JPEGs up to 5 MB, owns all object keys, authenticates each download, and redirects it to a 15-minute signed URL; bucket objects must not be made public. A full Cloud CDN layer remains optional until media egress justifies it.
- Push delivery uses Firebase Admin with `FIREBASE_PROJECT_ID` (falling back to `GOOGLE_CLOUD_PROJECT`) and the Cloud Run runtime service account's application-default credentials. Register the iOS and Android Firebase apps in that same project and grant the runtime identity permission to send FCM messages. Never put a legacy FCM server key in Cloud Run environment variables, source control, or either client app. Delivery logs retain only stable aggregate error categories and exclude tokens, user IDs, notification text, and routing object IDs.
- Ably Pub/Sub uses `ABLY_API_KEY` only on the backend. Local `npm run start:local` loads `~/.config/plainstride/ably.env` when present; production must receive it from Secret Manager. Mobile clients receive short-lived, session-scoped tokens and never receive the API key.
- The Ably key must grant `publish` and `subscribe` on the `plainstride:*` channel namespace. Disable message history/persistence for that namespace because it carries precise, ephemeral location.

## Private weigh-ins — 2026-12-21

- The initial rollout promoted `outbound-api-00461-sug` from `outbound-api-run-rsvp-5472fb34f`. Cloud Build `66e9e316-e48d-42ff-bc3b-b9f8ac1575b7` applied the reviewed private weigh-in and measurement-photo changes to the serving source. The generation-pinned archive matched the 373-file staged manifest. The immutable image digest is `sha256:ffbfbd008d7deab8e4ba10fe0889806ea637ebdcf335d127845e7e3d911227ad`.
- Schema-only execution `outbound-weight-schema-20261221-wfqgz` applied the reviewed SQL in one repeatable-read transaction. It created `WeighIn` and `MeasurementPhoto`, verified their constraints and indexes, and preserved the counts of all 111 existing tables. The migration runner embedded the exact SQL from the verified archive because its parent directory in the image was unreadable to the runtime user.
- Candidate and production health returned 200. Unauthenticated weigh-in and measurement-photo requests returned 401. Planning maintenance was pinned to the same image without executing it. The previous revision remains the traffic rollback target. See [Weight tracking](weight-tracking.md) for the API and photo lifecycle.

## Plan resume previews — 2026-12-17

- Production serves `outbound-api-plan-resume-f87ccd56` at 100%. Cloud Build `e6ce50b3-09b8-47a2-85f8-1fd11cad6f67` applied only the four reviewed runtime files to the pinned race-catalog archive. All 352 source hashes matched the build archive. Image digest `sha256:5728461a5a804c580712d7cc6315b0cc7731dff869b0becfc15bd2bc08b35c30`.
- The return planner can defer a long-run dose that current capacity no longer supports while retaining the saved preference. Authenticated adjustment context includes the saved pause reason, and the server rejects a scheduled-only cancellation after the pause starts. The focused Postgres regression covers preview, exact Apply and retry, Undo, and the pause reason lifecycle. See [plan adjustments](plan-adjustments.md).
- Candidate and live health returned 200. Unauthenticated context and preview returned 401. Service IAM, runtime settings and prior tags matched the baseline. No schema change or maintenance job update was needed. Roll back traffic to `outbound-api-race-catalog-ce941236` if necessary.

## Race catalog and unified finder — 2026-12-17

- The initial rollout served `outbound-api-race-catalog-ce941236` at 100%. Cloud Build `3d99bee0-9d6b-459d-859e-ca274289c6e5` produced `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:9bf305280d9efbbe772ae6f6ecaca8c74e998b5f138b43137007d0696c0991e1`. The generation-pinned archive is `gs://outbound-494602_cloudbuild/source/1797522186.520182-02b50a972ec743038aad9257349dd6ee.tgz#1797522186893515`.
- The build preserves the exact serving source of `outbound-api-ios-group-next-2c2e3e10`, with only the reviewed finder/catalog changes from `ab145f86` and `ce941236`. The index/schema received surgical additions, retaining unrelated deployed behavior; package files matched the feature parent before applying its XML parser dependency. All 352 source hashes matched the uploaded/resolved build archive. Manifest SHA-256: `139e8aaf2ff4c410a7b48a2588ab6a53d1726c24d0180a6e63f041c710bb1436`. A patch-created `.orig` file was removed and the final source allowlist rechecked before uploading.
- Preflight found no race tables. Zero-retry execution `outbound-race-schema-20261217-4sdv9` added only five catalog tables/indexes/foreign keys and preserved all 103 existing table counts inside the same repeatable-read transaction. No whole-schema push, reset, seed or data replacement ran. The reusable fresh-only installer is `backend/prisma/maintenance/install-race-catalog.sql`; it aborts if any race table exists and verifies original row counts before commit. The deployed private SQL additionally asserted the preflight count of 103 tables; its SHA-256 is `4e38e10e76cda2ebceb9536c0e0db5cd4713526b436f2ef5ffcc0f9af83e799d`, while the generic installer is `81f9cf6d483478fc4f122e1d88bef27358799f19f00cf9b3e52fd33d80ccdfcd`. The job added only a result projection for its preserved/installed table counts. Historical destructive race replacement SQL was not executed.
- Dedicated bucket `outbound-494602-race-catalog` is private in `us-central1`, with uniform bucket-level access and public access prevention enforced. Runtime receives only `storage.objects.get` through the bucket-scoped custom role `raceCatalogObjectReader`; its inherited media write grant remains restricted to the avatar bucket. Bruce is the separate acquisition operator. The stable cursor secret is mounted from `outbound-route-finder-cursor-secret:latest`, with runtime accessor access. Every unrelated environment/secret reference, service identity, SQL/VPC setting, scaling/resource limit, functional annotation, service IAM policy and prior traffic tag was preserved.
- Staged compilation/Prisma generation and 20 focused tests passed, including isolated real PostgreSQL lifecycle/pin checks. Nine domain/codec tests passed inside the exact built image, using an isolated temporary fixture directory because image packaging does not include fixtures. A real runtime-identity SDK read decoded a 44-byte synthetic compressed geometry object from the private bucket; the operator then removed that exact object generation. This checks storage/codec access without publishing a race or third-party asset.
- Candidate and production health returned 200, and all four unauthenticated finder/detail/bookmark checks returned 401. Authenticated synthetic-account checks cover empty race search, own Saved, global query, explicit Near, invalid cursor, missing detail/pin and idempotent bookmark deletion, with private/no-store responses. The production probe confirms all five race tables contain zero records and removes its temporary account. These bounded probes do not establish populated production search/pagination or real geometry-detail delivery; isolated tests cover those contracts. No real account routes were read. Broad collection, third-party geometry acquisition and race publication remain deferred.
- Final checks confirmed all ten pre-existing job specifications and original traffic tags unchanged. The four task-owned jobs and temporary tag were removed, and the synthetic object returned 404 after generation-pinned deletion. No new-revision error-level or HTTP 5xx entries were observed in the bounded rollout window. The fresh installer separately passed an isolated PostgreSQL check for preservation of existing rows and refusal of repeated installation.
- An initial bucket binding immediately after custom-role creation returned HTTP 400 (`role does not exist in resource hierarchy`), and the first storage canary correctly failed with 403. Reapplying the get-only binding after the role became available succeeded; the verified policy and actual successful SDK read were required before promotion. Check each provisioning command's exit status and effective binding; resource creation alone does not prove access. No broad permission fallback was used.
- Rollback: route 100% back to `outbound-api-ios-group-next-2c2e3e10`, preserving existing tags. Its immutable image is `sha256:2fabc423aa6a1815ba934192590bef50bbeb3534af72459fa1549c745fee17cb`, retaining its original complete runtime configuration. Keep the additive empty schema, private bucket and cursor secret; do not run replacement SQL or delete unrelated data/configuration. Cloud Build/source annotations on the new service identify the exact new archive. Private source/config/schema/probe evidence is under `/tmp/plainstride-race-catalog-deploy-20261217/`.

## Garmin inline courses — 2026-12-13

- Production was verified at 100% on `outbound-api-direct-course-cfd07e6f`. The [inline course contract](garmin-integration.md#inline-course-export-contract) accepts confirmed device routes without saving a Plainstride route. No schema, credential, import job or export flag changes were needed.
- Cloud Build `098b1191-cfc1-4525-a946-f89892ff6025` applied only the Garmin export handler, service and their two test diffs from `cfd07e6f` to the generation-pinned planned-share archive. All 334 uploaded file hashes matched. Image digest `sha256:eb5136ff4d69f07a27646f37cf111f6e5318de54aba6c6b1d8b13591fce5bca6`.
- All 20 focused tests passed locally and inside the image with networking disabled. Candidate and production returned 200 for health and 401 for an unauthenticated export. Runtime configuration, IAM and previous tags were preserved. No real Garmin send or watch delivery was tested.
- Rollback to `outbound-api-planned-share-da8f5e82` retains the sharing fix but disables inline sends. Preserve export receipts, including unconfirmed writes.

## Planned run live location — 2026-12-13

- Production serves `outbound-api-planned-share-da8f5e82` at 100%. The preceding image accepted live map joins without returning `locationAuthorizationVersion`. Current clients require version 1 and an active authorized participant, so the switch reverted to off even after HTTP 200.
- Cloud Build `84b2bedd-de1d-4286-ac75-a05b08c2f282` applied the six runtime files, Prisma schema change and migration from `da8f5e82` to the generation-pinned serving archive. All 334 uploaded files matched the staged manifest. Image digest `sha256:c60cc76c26ccdf1c7107631891a9f8c5f64ede917344f8f6295e45ae12d43d21` preserves the Connections map privacy pause.
- Execution `outbound-planned-share-schema-da8f5e82-9flr7` applied only the reviewed additive migration. Existing rows were retained with consent off. Users need an updated app and a fresh explicit opt-in. See [the consent guard](#per-user-live-location-consent-guard).
- Candidate and production checks passed for health, unauthenticated rejection, missing consent rejection, two synthetic attendees joining a scheduled run, refresh, leave and rejoin. Production execution `outbound-planned-share-verify-da8f5e82-9ffkm` verified cleanup. No real account or location was used. IAM, runtime configuration and prior traffic tags were preserved. Future rollouts must retain this authorization contract and schema.

## Connections map privacy pause — 2026-12-13

- The preceding revision was `outbound-api-social-map-pause-a9b327b1`. The `SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED` gate is unset and defaults to paused. Set it to `true` on a new backend revision to restore masking and the controls from existing saved preferences. See [Social map privacy](social.md#completed-social-map-privacy) for the behavior and competitive analysis.
- Cloud Build `8b33625e-fc01-4be9-a385-d4c33e678207` built digest `sha256:af6a3eb2bc196c9f7bfbe8edefefe039526df7501c4dff4709d3352d69826a3a`. The uploaded archive matched the two reviewed runtime changes from `f256c5d6` and preserved the other 331 files from the generation-pinned archive of `outbound-api-personal-share-purge-58979067`.
- Exact-source synthetic API checks passed in both gate states for route visibility, public-post protection, photo pins, and ownership. Candidate and production health returned 200. Unauthenticated feed and map-visibility requests returned 401. Runtime settings, IAM and pre-existing traffic tags matched the baseline. The change required no schema or maintenance job changes. Native map rendering and installed-app refresh remain unverified.
- Rolling traffic back to `outbound-api-personal-share-purge-58979067` restores the earlier masking behavior. Preserve existing traffic tags.

## Activity post map privacy rollout — 2026-12-13

- The initial production rollout served `outbound-api-post-map-privacy-56f1554a-r2` at 100%. Cloud Build `6ce04168-868d-4682-b8b2-79a6087b774a` built immutable digest `sha256:1d97382ef0c272b9641fafd7ca58be5cc4138860fa00b793737adff4b9f63ce0` by overlaying the nine backend paths from `56f1554a` on the pinned preceding source archive. The uploaded archive matched the 331-file manifest. Keep packaged source paths readable by the Node runtime user when staging in a private rollout directory.
- Transactional migration `outbound-post-privacy-schema-56f1554a-jrhvx` added `Post.hideRouteEndpoints BOOLEAN NOT NULL DEFAULT true`. All 516 existing post rows received the default, including 262 with recorded routes. Row counts and other columns matched across the migration.
- Authenticated production probe `outbound-post-privacy-verify-56f1554a-47gb4` verified the default for automatic and explicitly shared new posts, protected rendering for an existing fixture, persistent owner-only opt-out, and re-enabling on the same post. A separate post stayed protected. The probe removed its synthetic accounts and posts. Production health, IAM and runtime settings were verified. Evidence is under `/tmp/plainstride-post-privacy-deploy/`.
- Roll forward with an image that enforces the stored post setting. The preceding image predates endpoint masking and may show the full route of a protected post.

## Garmin receiver acknowledgement fix — 2026-12-12

- `garmin-production-receiver` serves revision `garmin-production-receiver-garmin-webhook-bb5afb6d` at 100%. Cloud Build `93358538-1de4-41b7-a654-5826138eba6f` overlaid five reviewed source and test files on the generation-pinned preceding receiver source. The resulting image digest is `sha256:26e65cbb812220a091a46c57aa405433bd442057eaffd358b342adcc1c4e1887`.
- The exact image passed 41 focused tests. Repository verification passed 54 focused tests and the isolated PostgreSQL regression. The private candidate rejected unauthenticated requests with 403. IAM, runtime configuration, and existing traffic tags were preserved. The temporary candidate tag was removed. The public API, schema, drain job and App Engine edge required no update.
- Partner Verification was rerun after promotion. Endpoint setup passed. Coverage still lacked Activity Details and Consumer Permissions, active users were 0 of 2 and the rolling HTTP test reported 45 gateway 502s from before promotion. Consult [the Garmin integration contract](garmin-integration.md#production-linkingimport-implementation-disabled-pending-rollout) for the supported acknowledgement and import policy.
- The enabled [Garmin receiver delivery alert](https://console.cloud.google.com/monitoring/alerting/policies/12861919070611154324?project=outbound-494602) matches a webhook POST returning HTTP 400 or 5xx on the production receiver's three Garmin routes. It uses the existing operator email channel, limits notifications to one per hour and closes after one hour without a match. The policy includes read-only triage commands. Its filter matched historical receiver failures. The policy operates on receiver request logs, so check App Engine gateway logs when failures never reach Cloud Run.
- Roll back receiver traffic to `garmin-production-receiver-garmin-iphone-general` if needed. Preserve the existing tags and do not purge Garmin receipts or credentials.

## Standalone scheduled-run routes — 2026-12-11

- Production serves `outbound-api-planned-route-acffba81` at 100%. Cloud Build `53e8f077-7999-42b9-89eb-9d7e9ee83c22` overlaid the three backend files from `acffba81` on the previous serving archive. The 328-file manifest verified that all other source bytes were preserved.
- Immutable image `sha256:81347007e7fd1292fe00bbcaa3ad40f31e6b0a79dff3501793c81b0ba01eb89b` was built from `gs://outbound-494602_cloudbuild/source/1797055795.981043-c7a10b20f55d45fa912b10206b10c352.tgz#1797055796981900`.
- Candidate and production health and unauthenticated request checks passed. Runtime settings and existing traffic tags were preserved. The temporary candidate tag was removed, and the new revision showed zero errors or 5xx responses in the rollout observation window. No schema or job changes were needed.
- An authenticated API probe on the connected Android phone created one future scheduled run with no Group or invitations. Create returned 201 and a separate detail request returned 200 with the same route geometry and reverse direction. The probe cancelled its activity after verification. This verifies backend persistence through the production API. Owner-only evidence is in `/tmp/plainstride-planned-route-rollout`.
- Rollback targets `outbound-api-indoor-social-0ef6b2ca`. Preserve the existing traffic tags.

## Indoor Social rollout — 2026-12-11

- Production serves `outbound-api-indoor-social-0ef6b2ca` at 100%. The prior Garmin course release was built from a selective source overlay whose revision label matched a Git commit, while its deployed archive omitted the indoor Social contract. Verify the serving source archive and schema before using a revision label as evidence that a feature is live.
- Cloud Build `78acc262-e426-4a03-80d8-fb8a78db467d` applied the six backend files from `0ef6b2ca` to the exact prior serving archive. The build produced `sha256:deb416098057012315ca7cbb676388747b32b65ce010113684f6b8c71d9800c2` from `gs://outbound-494602_cloudbuild/source/1797045680.764617-53cd74cea5134eac8c0d99f08d249cf6.tgz#1797045681767604`. The manifest preserved all unrelated source bytes, including Garmin.
- Zero-retry transaction `outbound-indoor-social-schema-6p7fj` added only nullable `Post.indoorArea` JSONB with no default. Post count remained 511 and the existing posts retained null areas. Future qualifying posts snapshot an approximate area at creation.
- Exact-image focused checks passed 20/20. The read-only candidate probe `outbound-indoor-social-read-probe-zm76v` matched the reported post and projected `isIndoor: true` with a null public area. Candidate and production health returned 200, protected endpoints returned 401 without credentials, and runtime settings and prior traffic tags were preserved. Owner-only evidence is in `/tmp/plainstride-indoor-social-rollout`.
- Rollback targets `outbound-api-garmin-course-442415e8`. The additive column can remain in place.

## Garmin course sport correction — 2026-12-11

- Production serves 100% `outbound-api-garmin-course-442415e8` with global export still enabled. Published routes retain canonical `running`/`walking`/`hiking`/`cycling`, while the original exporter admitted only `run`/`walk`/`bike`. The explicit mapping now accepts the supported canonical values and preserves rejection of other sports, access checks, geometry/direction and private retry receipts.
- Cloud Build `b5a2a923-71c9-41ef-bdb8-00d6c1512c7d` compiled immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:cc61e7d1efeffb8f6d7f29a0ac45b703667760f9fe4a5d40ba59a32b8f175ab8`. Only the two reviewed export source/test files from `442415e8` were overlaid on the preceding Garmin export serving archive; parent bytes matched and the 326-file source manifest preserved unrelated files. Source: `gs://outbound-494602_cloudbuild/source/1797042394.286605-9eebd2005ee64137a03115a521c089d4.tgz#1797042395436254`.
- Both worktree and exact live-source staging builds passed, with 11 focused export tests passing in each. Candidate and production health returned 200 and unauthenticated export returned 401. Fresh drift checks preserved the full runtime, functional settings and all prior tags; the temporary candidate tag was removed. No schema, database, import/maintenance job, credential or personal Garmin write ran. No new-revision error/5xx entries were observed. Real authenticated Garmin course acceptance and watch delivery remain unverified. Private evidence: `/tmp/plainstride-garmin-course-sport-fix`.
- Rollback to `outbound-api-garmin-export-b9e960fd` preserves export configuration/receipts but restores this canonical-sport rejection. Do not reset or recreate ambiguous receipts.

## Garmin explicit export rollout — 2026-12-11

- Initial rollout served 100% `outbound-api-garmin-export-b9e960fd`, with `GARMIN_EXPORT_ENABLED=true` for all eligible accounts. This exposes explicit export in compatible installed iPhone builds; each account still needs Garmin linking and the provider's `COURSE_IMPORT`/`WORKOUT_IMPORT` permission. Existing import policy and jobs remain unchanged. No personal Garmin export was performed by rollout verification.
- Cloud Build `c294c6da-0dd3-4a7b-b0a6-f99ee3f48f22` compiled immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:7cd172da56d9f5b330e2c62c7964732a1b8cfe91977da5164d20b93a46ae3892`. The exact generation-pinned serving archive from `outbound-api-open-room-87cc917d` received only the reviewed Garmin export files from `b9e960fd` plus its minimal schema additions. Existing Garmin file parent bytes matched; the unrelated undeployed `Post.indoorArea` schema field was excluded.
- Zero-retry transaction `outbound-garmin-export-schema-fm9pn` added `GarminExport`, its unique account/source/provider index and cascading `User` foreign key, preserving all **102 existing table counts**. No whole-schema push, seed, reset or existing-data rewrite ran.
- Candidate and production health returned 200; unauthenticated Garmin status/export returned 401. Exact-image focused export/router tests passed 11/11 in an isolated no-credential job. Full runtime settings, identity, secrets, SQL/VPC, scaling and original traffic tags were preserved. These checks and the serving flag establish deployment/auth boundaries, not authenticated Garmin acceptance or watch delivery. Temporary rollout jobs and tag were removed; no new-revision error/5xx entries were observed during verification. Owner-only source/config/schema/probe evidence: `/tmp/plainstride-garmin-export-rollout`.
- Rollback: route 100% back to `outbound-api-open-room-87cc917d` while preserving the existing tags, or clone the serving revision with only `GARMIN_EXPORT_ENABLED=false`. Keep the additive table, encrypted receipts/credentials and import configuration. Never reset an ambiguous receipt or recreate an unconfirmed provider write. Contract: [garmin-integration.md](garmin-integration.md#explicit-iphone-course-and-scheduled-workout-export).

## Indoor elevation correction rollout

- Production serves 100% `outbound-api-elevation-975b889c`, Cloud Build `e76e352c-b1b3-45f8-82a1-60957ed7cb82`, immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:49ff0cba49c302569debef92f1acf7fcabec31d307f5a14ec2347d798c305c88`. Exactly two reviewed backend files from `975b889c` (integrated as `ff069d97`) were overlaid on the generation-pinned preceding serving archive. Both parent files matched deployed bytes; the 273-file manifest preserved all unrelated source.
- Candidate and production health returned 200; unauthenticated activity reads returned 401. Fresh drift checks preceded staging and promotion. Runtime settings, functional annotations, identity, environment/secrets, SQL/VPC, scaling and all original traffic tags were preserved; the temporary tag was removed. No schema, reset, seed, maintenance execution or job change ran. No new-revision error/5xx log entries were observed during verification.
- Signed iOS source `0e84a5e4` built, passed signature verification and installed on Bruce main. Automatic launch was blocked by the locked phone; mirroring additionally required the Mac login. Independent UX source findings were resolved, with final status **Incomplete** for missing device visual/input, theme, accessibility and save/sync evidence. No test suite or simulator runtime ran. Feature contract: [indoor-equipment.md](indoor-equipment.md). Owner-only rollout proofs: `/tmp/outbound-elevation-rollout`.

## Group-run Coach view rollout — 2026-12-05

- Production serves 100% revision `outbound-api-group-coach-0430330b`. Cloud Build `abd137ee-933f-447f-910b-f1e0e8014e24` produced immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:3e85f35744311c951a950cd3d847735fdf0734d2ed83e6df8ce453c8e7a69f67`. The build applied the Coach schema and four application source files from `0430330b` to the preceding serving archive. The candidate source archive is `gs://outbound-494602_cloudbuild/source/1796521926.785744-75221677a76045059fcdf94a6268ab71.tgz#1796521927791074`.
- Zero-retry execution `outbound-group-coach-schema-7kz99` added and verified four role and epoch columns across the three live voice tables in one transaction. No schema push, seed, data reset or voice initializer ran. The temporary job was removed.
- Candidate and production health returned 200. Unauthenticated Coach map and voice requests returned 401. Runtime settings and all original traffic tags were preserved. Planning maintenance was pinned to the same image without execution. An authenticated real group run and cross-device audio remain unverified.

## Inline voice reply rollout — 2026-11-30

- Production serves 100% `outbound-api-inline-f921faf6`, Cloud Build `dde49801-b633-4ed3-a473-832b2a61f8ee`, immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:98c6f789af27fa6dbf9dc17bfa290a6ad33f0c66003dc11abe3a8b43977d2f64`. Exactly five reviewed backend files through `f921faf6` (integrated as `bdb4c193`) were overlaid on the preceding voice release's generation-pinned serving source. Every parent file matched its deployed bytes, and the uploaded 273-file manifest preserved all unrelated source.
- Atomic zero-retry execution `outbound-inline-voice-schema-fb5bn` added nullable `SafetyLiveShareCheer.completedAt` and `LiveVoiceReceipt.completedAt`, plus `LiveVoiceSendCommand` with its primary key and cascading room foreign key. It preserved all **98 existing table counts** and left the command table empty. A durable table comment records release/source `inline-voice-f921faf6`. Read-only verification confirmed the expected columns/constraints and unchanged counts. No prototype completion table was deployed.
- The original `ActivityEventParticipant.voiceEndedAt` initializer marker remains byte-for-byte unchanged: release `live-voice-0bb59d5a`, initialized count 13, completion `2026-12-01T04:49:20.334Z`. **The initializer was not rerun and must not be rerun.** No general schema push, reset, seed, maintenance execution or production test content ran.
- Candidate and production health returned 200; unauthenticated voice contexts, private sends, legacy/new message reads, played receipts, leader changes and `voice_room` tokens returned 401. Fresh complete drift checks preceded staging and promotion. Runtime identity, environment/secrets, SQL/VPC, resources/scaling, functional annotations and all five original traffic tags were preserved; temporary jobs and the temporary tag were removed. Planning maintenance references the exact released image, with its remaining specification and previous execution preserved apart from Cloud Run's generated nonce. No new-revision error-level/HTTP 5xx entries were observed during verification.
- Build and source/security review passed; health/auth/schema proofs do not establish authenticated peer completion, durable retry behavior, mobile microphone gestures, audio routing or cross-device playback. Independent UX remains **Incomplete** for missing runtime evidence. No test suite or physical-phone operation ran. Contract: [live-voice-messages.md](live-voice-messages.md). Owner-only rollout evidence: `/tmp/plainstride-inline-voice-release`.

## Live voice rollout — 2026-11-30

- This preceding rollout served 100% `outbound-api-voice-67ccba5`, Cloud Build `0ee1736e-a80c-4160-8681-e4228b6f87c7`, immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:2b3cfc536e95f3f6ea9f4d6ede8a26e3a4cb3da7d49e5ad127b3576cd724cfd0`. The exact serving indoor-equipment archive was overlaid with only the fourteen reviewed backend files from `0bb59d5a` and the reviewed AAC duration fix from `67ccba53`. All ten existing changed files matched their parent bytes; four files were additions. The final 273-file source manifest preserved unrelated deployed code. Build/source annotations reference the final archive.
- The additive schema added nullable `ActivityEventParticipant.voiceEndedAt`, four `LiveVoice*` tables, five secondary indexes and three foreign keys. Job execution `outbound-voice-schema-0bb59d5a-gtjr6` used initial voice image `sha256:e8260672aa0b1cda61576d677c8c576016324c2c1f987ae009e8cef2211a7b6f`, whose Prisma schema matches the final image, and committed schema plus the one-time initializer atomically in a serializable transaction with zero job retries. It marked exactly **13 existing started participations** voice-ended, including any then-active recordings; Prisma also refreshed their `updatedAt` timestamps; participation status, outcome, and recorded-activity associations were preserved. Counts for all **94 existing tables** matched before/after. Activities (483), plans (50), workout blocks (3,815), workout steps (4,215), events (50), and event participants (72) were preserved.
- The initializer completed once at `2026-12-01T04:49:20.334Z`. A durable JSON comment on `ActivityEventParticipant.voiceEndedAt` records release `live-voice-0bb59d5a`, count 13 and completion time in the same transaction. **Do not rerun the initializer.** Read-only execution `outbound-voice-schema-0bb59d5a-mjdlk` verified the marker, expected columns/indexes/foreign keys, all 94 preserved counts, four empty new tables, and 13 started/13 voice-ended participations. No full schema push, database reset, seed or planning-maintenance execution ran.
- The zero-traffic candidate and public service returned health 200. Unauthenticated group/cheer voice contexts, message reads, played receipts, leader changes and `voice_room` token requests returned 401. Fresh full drift checks preceded staging and promotion. Runtime identity, environment/secrets, SQL/VPC, resources/scaling, functional annotations and all five original traffic tags were preserved; only the temporary voice tag was removed. The planning-maintenance job now references the exact released image with its remaining specification and prior execution unchanged, so future scheduled maintenance includes expired audio cleanup. The temporary schema job was removed. No new-revision error-level or HTTP 5xx entries were observed in the rollout window.
- Cloud Build compilation and independent source/parser reviews passed; UX review remains **Incomplete** for actual mobile microphone, accessibility, audio routing and cross-device evidence. No test suite, physical-phone operations, authenticated production content creation, or mobile release ran. Health/auth checks do not establish private delivery, leader broadcasts, receipt accuracy, AAC decoding across devices, or Bluetooth/music restoration. Contract and cleanup behavior: [live-voice-messages.md](live-voice-messages.md). Owner-only source/config/schema/job/probe proofs: `/tmp/plainstride-live-voice-release`.

## Indoor equipment scanning rollout — 2026-11-30

- Production serves 100% `outbound-api-indoor-614a1ef8`, Cloud Build `6d965019-513e-4386-a7ef-5f5570060937`, immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:142d6e2b29adb2e7af1060eca97ebb1f6277291cee3037e85f72d7fef87f6213`. Six reviewed backend files through `614a1ef8` were overlaid on the exact preceding serving source; existing file bytes matched the task base, and unrelated source was preserved.
- The generic authenticated equipment-scan API uses its independent Flash-Lite route and five-second model budget; it does not change the production assistant/coaching model. Contract and client ownership: [indoor-equipment.md](indoor-equipment.md).
- Candidate and production health returned 200; unauthenticated scan requests returned 401. Full runtime settings, identity, secrets, SQL/VPC, resources/scaling and pre-existing traffic tags were preserved. The temporary candidate tag was removed. No schema synchronization, migrations, seeds, resets or maintenance jobs ran.
- Local authenticated-route probes verified fixture extraction and request/type/image/rate-limit boundaries; production health/auth checks do not establish authenticated phone extraction. Private rollout evidence: `/tmp/plainstride-indoor-equipment-release`.

## Server Plan Catalog Rollout — 2026-11-28

- Production serves 100% `outbound-api-catalog-168e6833`, Cloud Build `e02c29c1-b126-414c-a89f-4d0a2f6304bd`, immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:3abd6ae5f33788e372bd28822f977a325b8f76f23d9a07352377ea73a0834c5c`. Exactly five backend source files through `168e6833` were overlaid on the prior serving archive (build `e091e91e-84bc-4e76-92a8-9cd3560e75af`); parent bytes matched and other live source was preserved.
- Runtime environment/secrets, identity, SQL/VPC, resources/scaling and original traffic tags were preserved; the temporary candidate tag was removed. No schema change, seed, reset, user-plan mutation or job execution ran; maintenance is unchanged.
- Candidate and production health returned 200; unauthenticated `GET /v1/planning/catalog` returned 401. No rollout error entries were observed. Manual source/Node probes covered eight-plan order, empty history, account-local Monday tuning and recipe-hash changes. Evidence: `/tmp/plainstride-server-plan-catalog`.
- Native UI, runtime offline behavior and authenticated activation remain unverified by these health/source probes. Independent UX review is tracked separately; a build or installation does not establish those behaviors.

## Public Plan Activation Rollout — 2026-11-28

- This earlier rollout served 100% `outbound-api-public-plans-cd78e3d9`, build `e091e91e-84bc-4e76-92a8-9cd3560e75af`, immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:97ff81410b0ffdd3eb7ebe7fe06530e91add5eb5a3d659b48e8ffa9fb8044bcb`. Only the three backend files from `cd78e3d9` were overlaid on the prior serving source archive (build `b8ec9c2a-a78d-45ca-871b-ea9897ca6b59`); parent bytes matched. Integrated commits: backend `33b5fb02`, Android `6161a550`, catalog `2a243ade`.
- Runtime configuration, identity, secrets, SQL/VPC, scaling/resources and original traffic tags were preserved; the temporary candidate tag was removed. This API-only rollout ran no schema changes, seeds, resets, jobs or user-goal mutations; the maintenance job is unchanged.
- Candidate and production `/health` returned 200; unauthenticated valid `public_catalog` goal requests returned 401. No error-level entries were observed during the rollout window. Evidence: `/tmp/plainstride-public-plan-activation`.
- Integrated Android Debug build passed. No tests, device or emulator checks ran. Independent UX review is **Incomplete** only for absent runtime layout, accessibility and activation evidence; no actionable source findings remain. Health/auth probes do not establish authenticated activation.

## Local Backend Run

Use this when you want the backend plus a local Postgres instance without Docker or Homebrew:

```sh
cd backend
npm install
npm run start:local
```

What it does:

- builds the backend
- starts an embedded Postgres instance under `backend/.local/postgres`
- creates the local `outbound` database if needed
- runs `prisma db push`
- enables the schema-declared `pg_trgm` extension and trigram indexes used by connection search
- seeds training plan template rows
- starts the API with `DATABASE_URL` pointed at the local embedded database

Default local database URL:

```sh
postgresql://outbound:outbound@127.0.0.1:54329/outbound?schema=public
```

Optional overrides:

- `OUTBOUND_PG_PORT`
- `OUTBOUND_PG_USER`
- `OUTBOUND_PG_PASSWORD`
- `OUTBOUND_PG_DATABASE`
- `DATABASE_URL`

## Current GCP Project

- Project ID: `outbound-494602`
- Preferred account: `bruce.xia74@gmail.com`
- Suggested region: `us-central1`
- Suggested Cloud Run service name: `outbound-api`
- Cloud Run runtime service account: `outbound-api-runtime@outbound-494602.iam.gserviceaccount.com`

## Required APIs

Enable these before the first deploy:

- `run.googleapis.com`
- `cloudbuild.googleapis.com`
- `artifactregistry.googleapis.com`
- `secretmanager.googleapis.com`
- `sqladmin.googleapis.com`
- `compute.googleapis.com`
- `servicenetworking.googleapis.com`
- `monitoring.googleapis.com`
- `billingbudgets.googleapis.com`
- `containeranalysis.googleapis.com`
- `texttospeech.googleapis.com`
- `aiplatform.googleapis.com`

## Current DB Connection

- Dedicated Cloud SQL instance: `outbound-494602:us-central1:outbound-db`
- Database: `outbound`
- Runtime DB user: `outbound_app`
- `outbound_app` should be treated as an app-owned credential, not a human admin login
- Runtime connections use the instance's private address with `sslmode=require`, `connection_limit=5`, and `pool_timeout=10`.

## Deploy Command

From the repo root:

```sh
./scripts/deploy-backend-gcloud.sh
```

Useful overrides:

- `PROJECT_ID`
- `GCLOUD_ACCOUNT`
- `REGION`
- `SERVICE`
- `RUNTIME_SERVICE_ACCOUNT`
- `CLOUD_SQL_INSTANCE`
- `CLOUD_RUN_CONCURRENCY`
- `CLOUD_RUN_MIN_INSTANCES`
- `CLOUD_RUN_MAX_INSTANCES`
- `SOURCE_DIR`
- `GCLOUD_BIN`
- `RUN_LOCAL_BUILD=0`
- `RUN_HEALTH_CHECK=0`
- `ALLOW_DIRTY_BACKEND=1`

The script runs a local backend build first, deploys `backend/` to Cloud Run with the dedicated identity, private VPC egress, Secret Manager bindings, and concurrency 100. A normal deploy explicitly routes production traffic to the latest ready revision before checking `/health`, preventing a stale pinned revision from making a new deploy look successful. Passing `--no-traffic` preserves candidate-only behavior for guarded rollout scripts. For the canonical production target (`outbound-494602/outbound-api`), its defaults are the approved production profile: one warm instance, a three-instance ceiling, dynamic live coaching at 100%, founding/trial access, planner enabled, and the published `2026-10-22.1` audio pack. Other project/service targets retain the fail-closed minimal-cost defaults: scale to zero, a one-instance ceiling, and live coaching disabled. Every setting remains explicitly overrideable. The health probe retries transient HTTP and connection failures five times at five-second intervals by default; override `HEALTH_CHECK_RETRIES` or `HEALTH_CHECK_RETRY_DELAY_SECONDS` when needed.

Adaptive planning uses Vertex AI through the runtime service account. Production deploys explicitly set `AI_PLANNING_ENABLED=true`, `AI_PLANNING_MODEL=gemini-3.8-flash`, `AI_PLANNING_DEADLINE_MILLISECONDS=20000`, `GEMINI_VERTEX_PROJECT_ID=outbound-494602`, and `GEMINI_VERTEX_LOCATION=global`. Redeploy with `AI_PLANNING_ENABLED=false ./scripts/deploy-backend-gcloud.sh` for the immediate AI-planning kill switch; deterministic planning remains available.

## Optional hybrid route configuration

Provider configuration, current provider-only state, retained regional validation data and privacy requirements are in [route-planning.md](route-planning.md#configured-provider-baseline-2026-11-28).

- The deploy helper forwards explicitly supplied `ROUTE_HYBRID_ENABLED`, `ROUTE_ENRICHMENT_ENABLED`, `TRAIL_ROUTER_BASE_URL`, `WAYMARKED_API_BASE_URL` and `ROUTE_OSM_STORE_DIR`; omitted values preserve the deployed routing configuration. An explicitly empty optional endpoint disables that source.
- `ROUTE_OSM_GCS_BUCKET` adds a read-only `route-osm` GCS volume at the absolute `ROUTE_OSM_STORE_DIR`. `ROUTE_OSM_GCS_PREFIX` selects a versioned directory; mounting opts into Cloud Run generation 2. Runtime identity needs object-read access. Never use an instance-local page directory for Cloud Run continuation.
- These options do not make the generic deployment helper preserve every existing service setting: its normal approved profile still applies. For a configuration-only or narrowly scoped source rollout that must preserve current settings, clone the current serving revision specification, change only the reviewed image/routing environment/read-only mount, verify the full diff, stage without traffic, and promote only after candidate checks. Preserve ORS secret version, all unrelated environment/secrets, SQL/VPC, scaling, limits and traffic tags. Do not run schema synchronization or seeds for provider configuration.

### Ordered waypoints rollout — 2026-11-28

- `outbound-api-waypoints-412cae98` serves 100% of traffic. Cloud Build `b8ec9c2a-a78d-45ca-871b-ea9897ca6b59` produced immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:ef16d4f4b07cdee30780a776ae5b2d97a121b626c406a7b6685fa5121a091915`.
- Only seven reviewed routing/API source files from `412cae98` were overlaid onto the exact serving archive from build `222199f1-38ad-4ee5-aa94-669ecb96a2d8` (`outbound-api-flex-goals-2ef467b3`). Full service-spec comparison verified unchanged runtime settings, secrets, SQL/VPC, resources, scaling and original traffic tags. The temporary rollout tag was removed after promotion; no schema, seed or job execution occurred.
- Candidate health returned 200; capabilities and a valid five-waypoint generation payload retained 401 authentication boundaries; an over-limit list returned 400. Production health/capability boundaries passed after promotion. One 500 request was observed on the unchanged companion-turn endpoint; no routing error was observed in the rollout window.
- A bounded manual ORS request using public benchmark geometry accepted one route through five ordered required points, preserving the distance tolerance and start/closure checks (six generation calls, no provider failures). This establishes one provider case, not broad geographic coverage or authenticated mobile delivery.
- Clean signed iOS revision `61e7f21f` was built, installed on Bruce main (database sequence 3332), and launched. Backend TypeScript, Android feature compilation, scoped diff and design-system checks passed; no test suite or simulator/emulator checks ran.
- Independent Sol/Medium UX review covered `3c3f74fa` → `61e7f21f`, binary diff SHA-256 `ef762ede5ba98012c85408e6e6617930ffeebfb6d9aeb7fdde3191f5f4a31caa`. All source findings were addressed; status remains `Incomplete` for missing device layout, keyboard, accessibility and interaction evidence. See [route planning](route-planning.md#ordered-waypoints) for the draft/Done behavior and cache resets.
- Local rollout evidence is under `/tmp/plainstride-ordered-waypoints-rollout`; signed artifact provenance remains beside `/tmp/outbound-latest-build/Debug-iphoneos/Outbound.app` until another build replaces it.

### GCS mount permission check

Grant the runtime identity object listing and reading on the dedicated topology bucket:

```sh
gcloud storage buckets add-iam-policy-binding gs://outbound-494602-route-osm \
  --member=serviceAccount:outbound-api-runtime@outbound-494602.iam.gserviceaccount.com \
  --role=roles/storage.objectViewer \
  --project=outbound-494602
```

Verify `storage.objects.list` and `storage.objects.get` through a zero-traffic revision or bounded job using the actual runtime identity and mounted prefix. An existing conditioned project grant may not apply to this bucket: on 2026-11-28, the first hybrid candidate failed GCSFuse startup with `storage.objects.list` denied. A bucket-scoped object-viewer grant fixed the retry; bucket access remained private. A successful operator-side download does not establish runtime access.

### Repetition-aware ranking 2026-11-28

- Current production revision `outbound-api-repetition-ab311477` serves 100% of traffic. Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:ba3fa45cdd3603b8bc2be3c0352052558c6507079c5b3a6a18ae42b6b6d55450`; Cloud Build `d93733dd-3e99-4221-9f69-8abbe8ea3762`. Only `enrichment.ts` and `generateLoops.ts` from final runtime source `ab311477` were overlaid onto the exact serving archive from build `660eb7d6-3eaa-4dff-ab5b-8983cba3d385`. All other deployed source, including group-invitation fixes, was preserved.
- Shared ranking replaces hard path bands with basis-point utility `4P+4G+3N-4R-D`, after explicit climbing and supported crossing evidence. Duplicate retention uses the same full comparator; a candidate replaces all overlapping representatives only if better than each. Exact geometry/start/via/closure/distance, overlap/retrace, budget, cancellation and private continuation guards remain unchanged. Server continuation and automatic iOS suggestions advance to v5; saved explicit routes and workout goals remain intact.
- Four final fresh 8 km address benchmarks used the original starts/options and two fixed seeds per city. All 13 provider calls returned 200 within the existing bounds. Sammamish retained the 8.341 km Klahanie variant (~1.06% estimated repetition) rather than the overlapping 8.789 km variant (~12.37%). Bellevue first three are the southern Mercer Slough/Enatai alternative, Wilburton, Eastrail. The provider's Lake Washington label does not establish waterfront traversal. These are bounded preference results, not globally best-route, actual-stop or access/safety claims.
- Final-image public-input job `outbound-repetition-probe-nzj6r` passed both utility checks, returned six validated Stanley Park choices with the shoreline-heavy vendor candidate 4 first, and used one Trail Router request in 2,117 ms with 70 MiB observed peak RSS. It loaded zero topology regions and retained unknown crossing evidence. ORS was not called in this image probe; its configuration was preserved and final local shared-runtime address requests exercised it successfully.
- Candidate/production health returned 200 and capabilities/generation retained 401 auth boundaries; no error-level revision logs were observed at rollout. Runtime identity, environment/secrets, SQL/VPC, resources/scaling and original traffic tags were preserved. Enrichment remains off. The maintenance image was updated without execution; temporary probe job/tag were removed. No schema, reset, seed or map-data pipeline ran.
- Squash-integrated as `[BE] 1a641c17`, `[iOS] d48d41f8`, `[Droid] 4e81cb6a`, preserving concurrent unrelated changes. Independent UX review covered `ea6c5fac` → `2afd0b66`, binary diff SHA-256 `4efb17809b35f7f2241fe54017b598c3e8829eabfd16e1b3b2ef8c907b0ac54b`; no source findings, status `Incomplete` for missing mobile state/interaction evidence. Backend/Android builds, actual compiled Swift/Kotlin comparison replays, cache-policy checks, bounded order/dedup checks and design-system guardrail passed. No full test suite or simulator ran.
- Signed clean merged revision `4e81cb6a` was built, installed on Bruce main (database sequence 3228) and launched successfully. Route source matches the reviewed revision; merged concurrent app changes were included. Launch alone does not verify map/rank presentation, cache reuse, More, attachment or accessibility. Rollout evidence is under `/tmp/plainstride-repetition-ranking-20261128`; final private benchmark/proof files are retained under `/Users/brucexia/Documents/PlainstrideBenchmarks/repetition-ranking-addresses-2026-11-28`.

### Named run ranking 2026-11-28

- Named-run baseline revision `outbound-api-named-run-b611af77` served 100% before later invitation and repetition-ranking overlays. Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:d9cb134dd19dded9f6ab61e92dc94d4f37e60f1be39e55b43ff8df09ed02e8ee`; Cloud Build `c9c1c0bd-dcad-4423-9dcd-b6a863f479be`. Five reviewed runtime files from worker commit `b611af77` were overlaid onto the exact serving archive from build `acd58789-5b2f-49e8-b24a-64561f2acbef`. All other live source/configuration was preserved; unrelated AI benchmark code on main was excluded from deployment and preserved in Git.
- The shared ranking now uses conservative named-run path evidence after existing climbing/crossing/path/green tiers and before provider order. Trail Router supplies documented instructions in the existing request; only a bounded derived number leaves the adapter. Missing optional evidence preserves valid routes and ordinary fallback. No geographic rules, AI, new enrichment or provider calls were added. Server page policies and iOS automatic suggestions advance to v4; explicit saved routes and workout targets remain unchanged.
- Final-image public-input probe `outbound-named-run-probe-pd7sj` returned six validated choices in 2,134 ms with one Trail Router call and 71 MiB observed peak process RSS. Vendor ordering became 4,3,2,5,1,8, promoting the more complete shoreline option ahead of the pictured partial shoreline loop and the earlier first choice. This does not establish uninterrupted seawall coverage or a globally best route. The other four retained public benchmark top choices remained unchanged. ORS was not called in this probe; its adapter and configuration were preserved.
- Candidate and production health returned 200; capabilities/generation retained 401 authentication boundaries. No error-level revision logs were observed at rollout. Runtime flags, identity, secrets, SQL/VPC, resources and original tags were preserved, with enrichment off and zero topology regions loaded. The maintenance image was updated without executing the job. The temporary probe job and rollout tag were removed; no schema, reset, seed or data-pipeline operation ran.
- Integrated as `[BE] e5d31d65`, `[iOS] e31dfed9`, `[Droid] 47a2fd58`. Independent UX review covered `06bc6f52` → `660b6484`, binary diff SHA-256 `2e97f3dec9f311ea1c0ddca5c63c5c089cbc38279060031ae6bed353099b7440`, and found no source issues; status `Incomplete` for missing mobile runtime evidence. Backend, Android and signed iOS builds, scoped diff/design checks and bounded manual metadata/public-route replays passed. No test suite or simulator ran.
- The signed clean `660b6484` iOS artifact was installed on Bruce main, database sequence 3124. Automatic launch was blocked by the locked phone (`CoreDevice` 10002 / `FBSOpenApplicationErrorDomain` 7); map/rank presentation, automatic-cache refresh, More, selection and attachment remain device checks. Private rollout evidence is under `/tmp/plainstride-route-coherence-20261128`; selected non-secret evidence is retained in `/Users/brucexia/Documents/PlainstrideBenchmarks/named-run-ranking-2026-11-28`.

### Provider recommendation parity 2026-11-28

- Parity baseline revision `outbound-api-parity-d900012a` served 100% of traffic before the named-run rollout above. Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:140b7c5c7aea53a491f851fb9465a881c2de40ed35504c78382f7c6daa9919ea`; Cloud Build `acd58789-5b2f-49e8-b24a-64561f2acbef`. Four reviewed routing runtime files from worker commit `d900012a` were overlaid onto the exact serving archive from build `d4fea519-b002-4c79-b863-bfa5df02435e`; all other live source and runtime configuration were preserved.
- Corrected ranking across backend, iOS and Android: 80–100% paths share one band, greenery uses whole percentage points, and comparable quality preserves bounded Trail Router recommendation order before minor repetition/distance. Requests now ask for ten candidates. Server continuation policy is `provider-only-v3` / `hybrid-enriched-v3`; iOS automatic suggestions use `hybrid-provider-parity-v3`. Exact start, distance, closure, via, shape and explicit climbing guards remain unchanged; no location-specific logic was added.
- The final-image public-input probe `outbound-route-parity-probe-8h2kt` returned six validated choices with one Trail Router call in 2,085 ms and 61 MiB observed process peak RSS. Vendor recommendations 1,2,3 remain on the first page and 4,5,8 in More; the shoreline candidate is recommendation 4 for the reported inland start. The earlier benchmark start's shoreline candidate ranks first. This verifies bounded fixture/provider behavior, not globally optimal routes or mobile rendering. ORS was not called in this probe; its adapter and credential configuration were preserved.
- Candidate and production health returned 200; capabilities/generation retained 401 authentication boundaries. The final revision had zero observed error-level logs at rollout. Provider-only mode remains enabled with enrichment off and zero topology regions loaded. Original traffic tags, secrets, SQL/VPC, runtime identity and resource settings were preserved. The maintenance job image was updated without executing it; the temporary probe job and rollout tag were removed. No schema, reset, seed or data-pipeline operation ran.
- Integrated as `[BE] d81ee707`, `[iOS] 45674560`, `[Droid] acef8f2f`. Independent UX review covered `9dc7e5d7` → `13078875`, binary diff SHA-256 `b71a533f65ef8e1848a5785960a85cb3abdfa8e2333303e664b3013f82fce3a1`, and found no source issues; verdict `Incomplete` for missing mobile runtime evidence. Backend, Swift domain/cache and Android compile checks, bounded public replays and the design-system checker passed; no test suite or simulator ran.
- The signed clean `13078875` iOS artifact was installed on Bruce main, database sequence 3116. Automatic launch was blocked by the locked phone (`CoreDevice` 10002 / `FBSOpenApplicationErrorDomain` 7); mobile rendering, stale-cache refresh, More and attachment behavior remain device checks. Private rollout evidence is under `/tmp/plainstride-route-parity-20261128`; selected non-secret evidence is retained in `/Users/brucexia/Documents/PlainstrideBenchmarks/provider-recommendation-parity-2026-11-28`.

### Provider-only activation 2026-11-28

- Provider-only baseline revision `outbound-api-providers-870a6e0c` served 100% of traffic before the recommendation-parity rollout above. `ROUTE_HYBRID_ENABLED=true` keeps Trail Router plus ORS; `ROUTE_ENRICHMENT_ENABLED=false` disables established-trail discovery and crossing assessment. The `route-osm` GCS volume/mount and `ROUTE_OSM_STORE_DIR` were removed from the runtime; `WAYMARKED_API_BASE_URL` remains empty. No new provider account or subscription was created.
- Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:cb6cb767290965b4d77c36ba57a08b55498f6466f5a292fcc7860e9b9ff604a3`. Cloud Build `d4fea519-b002-4c79-b863-bfa5df02435e` overlaid eight reviewed runtime files from `870a6e0c` onto the exact prior serving archive from build `afa296f9-7fb0-4faf-b61e-b6fef3bf9b4c`; all other live files were preserved. This was not a deployment of unrelated local main changes.
- Candidate and production health checks returned 200; capabilities and generation retained 401 authentication boundaries. The final-image Central Park probe `outbound-provider-only-probe-d5vvk`, using the actual runtime identity and public inputs, returned three validated routes with six real HTTP calls; both Trail Router and ORS returned successful HTTP responses. It loaded zero topology regions, retained scenic evidence and unknown crossing evidence, and took 7,898 ms with 75 MiB observed process peak RSS. This single bounded probe does not establish full workload memory, every-start provider coverage or authenticated mobile behavior.
- The rollout preserved the Trail Router host, ORS secret version 1, private Firestore continuation, unrelated environment/secrets, SQL/VPC, scaling, CPU/memory, concurrency and existing traffic tags. No schema job, reset or seed ran. The private 31 MB GCS topology dataset remains stored but unused; no bucket or dataset was deleted. Broad North American established-trail discovery and crossing coverage remain deferred; regional validation data does not establish that coverage.
- The exact verified signed iOS artifact was installed on Bruce main (database sequence 3108). Launch was blocked by the locked phone (`CoreDevice` 10002 / `FBSOpenApplicationErrorDomain` 7); rendered/device flows remain unchecked. Independent UX review was `Incomplete` only for missing runtime/rendered evidence, with no source findings. Evidence is retained outside Git under `/tmp/plainstride-provider-only-20261128`.

### Hybrid provider activation 2026-11-28

Historical regional enrichment activation, superseded by the [provider-only activation](#provider-only-activation-2026-11-28) above. Retained for deployment and GCS permission lessons.

- At the historical activation, production revision `outbound-api-hybrid-fe514da6-r1` served 100% of traffic. Cloud Build `afa296f9-7fb0-4faf-b61e-b6fef3bf9b4c` compiled the actual serving archive from build `9e1320b4`, with only ten reviewed routing runtime files overlaid from `fe514da6`; unrelated live source was preserved.
- Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:8f69e8d83ffc2fe243dfba34ea805d583baab825698e4dd9c3554a484d85436e`.
- The rollout changed the image, reviewed routing environment, generation 2 and read-only topology mount. It preserved all unrelated environment/secrets, ORS secret version 1, SQL/VPC, 512 MiB memory, one CPU, maximum three instances, concurrency 100, 300-second timeout and existing traffic tags. No schema job, reset or seed ran.
- Candidate and production health checks returned 200. Route capabilities/nearby endpoints retained 401 authentication boundaries. Actual runtime identity Firestore read/write and owner guard passed; client access returned 403 and continuation TTL was active.
- The final-image mounted-GCS job generated four valid Stanley Park routes using six remote HTTP calls, with two OSM sections, partial coverage on all routes, 22-second cold generation and 232 MiB observed process peak RSS. This bounded public-input probe does not establish full workload memory or authenticated mobile behavior.
- Independent UX review was `Incomplete`, with no source findings; rendered and authenticated mobile flows remain unchecked. See the provider baseline for exact coverage and source restrictions.

## Live Cue Rollout — 2026-10-22

- Owner-approved revision `outbound-api-00175-6mb` serves 100% of production traffic after candidate and production `/health` checks returned `ok`.
- Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:41b2df087de86864f39065e277fdbc7c2a1af17257295800eac9e144eaa41167`.
- Signed audio pack: `2026-10-22.1`; planner prompt: `2026-10-22.4`. Dynamic rollout remains 100%, with the enabled Luna planner, founding/trial access, EN/ZH gate, and 1.5-second audio deadline.
- The pinned schema job completed without a reset. `outbound-planning-maintenance` was updated to the same immutable image; it was not executed during this rollout.
- Verification and the owner bulk-approval exception are recorded in `docs/live-cue-review.md`.

## Approved Planning Rollout — 2026-11-08

- Built committed source `9da6d1f1`, including weekly running-goal statistics (`52113cb7`) and race-plan running time, separate optional support, and deterministic repair/refill (`7ec43318`). The previous production image lacked `weeklyRunGoal`.
- Candidate revision: `outbound-api-00189-pg4`. Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:ac92a6f3f7202b6424094d4aa15e560877bb66e6797bec253e42c1b42d682836`.
- Production's schema lacked the already approved Group arrival field required by the current image. Dedicated schema execution `outbound-db-push-gspc6` applied only `ALTER TABLE "ActivityEventParticipant" ADD COLUMN IF NOT EXISTS "arrivedAt" TIMESTAMP(3)` and verified a nullable timestamp with precision 3. It did not run Prisma schema push, template seeding, or a reset; the schema job's normal command remains unchanged.
- Existing service environment values, Secret Manager bindings, runtime identity, VPC configuration, and limits were preserved. `outbound-planning-maintenance` uses the same immutable image with its previous configuration; its enabled daily schedule remains 02:15 `America/Los_Angeles`. Maintenance was not manually executed.
- Revision `outbound-api-00189-pg4` now serves 100% of production traffic. Local TypeScript compilation, candidate `/health`, and production `/health` passed. A bounded read-only diagnostic (`outbound-db-query-once-2rc4g`) confirmed the deployed `weeklyRunGoal` response field, refill module, policy `race-main-15-v1`, and a pure weekly-progress calculation using an explicitly assumed calendar. No authenticated device response or visual check was performed; the test suite was not run. The initial post-rollout log check found no error-level entries or HTTP 5xx for the new revision.

## Atomic Workout Apply Rollout — 2026-11-09

- Deployed committed source `780d0d4d`, including backend change `7ff30038` for atomic workout Apply, as revision `outbound-api-00191-gfd`.
- Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:537e6060b2b5ec177e47145205eb2a3af72bd61c4d460f126ca15d97f285f559`.
- Existing environment values and Secret Manager bindings, runtime service account, CPU/memory, concurrency, Cloud SQL attachment, VPC egress, network/subnet, and autoscaling settings were preserved. No Prisma schema change was present, so no schema job or data maintenance ran.
- The candidate `/health` returned `ok`; a synthetic unauthenticated request to `POST /v1/personalization/adjustments/apply` returned `401`. Production `/health` returned `ok` after promotion, and the route continued to return `401` without authentication.
- Revision `outbound-api-00191-gfd` serves 100% of production traffic. `outbound-planning-maintenance` was pinned to the same immutable image and was not executed. TypeScript compilation passed; the test suite and authenticated account behavior were not exercised.

## Direct Workout Edits Rollout — 2026-11-10

- Deployed reviewed source `4fc82d21` as revision `outbound-api-00192-2bs`, serving 100% of production traffic. Cloud Build: `2e0f20bb-a758-4786-8c0d-72df1e831b73`.
- Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:9a673a348c16ea67629356f8f40d97dbaa83eed6d934279e3d3b77629bff6fea`.
- Exact-image schema execution `outbound-db-push-vl45w` succeeded in 48.06 seconds using the standard non-destructive Prisma schema push followed by training-plan seeding. It did not accept data loss or reset the database.
- Existing 13 AI settings and all Secret Manager `valueFrom` references were preserved. Production `/health` returned 200; an invalid `{}` request to `POST /v1/planning/workout-edits/apply` returned validation status 400, replacing the old revision's 404. Bruce subsequently reported verifying the signed iPhone update himself and requested deployment only. No further agent phone verification was performed; route validation alone does not establish authenticated saving.

## Evidence-based Running Planning Rollout — 2026-11-11

- Bruce explicitly instructed “pause the ui test, merge back and deploy”. The native QA waiver, paused checks and known runtime limits are recorded in `running-planning-implementation.md`. Independent source findings were closed; native QA remains `Incomplete`, not passed. No mobile store publication or device action occurred.
- Reviewed/evaluated integration `9f9816e6` (application tree identical to feature `33ba5584`) plus waiver `89328e2a` merged into main as `fb83263f`. Separate BE/iOS/Android component history is retained; unrelated local Gradle/script files and user-owned testing/page worktrees were preserved. Main Prisma generation and TypeScript build passed; no existing test suite was run. Source deployment did not require a remote push.
- Cloud Build `cb9ce18c-2202-4f21-b9d1-dde6874f12fc` built candidate `outbound-api-00285-fey` with zero traffic. Exact immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:b79a8d73da10922effba9ff4c891d0a34cc8a19f0aacf3c77aaef2073ca6e76e`.
- The standard pinned-image schema job initially refused the new `WorkoutCompletion.activityId` unique-index warning (`outbound-db-push-czn9j`). Read-only aggregate execution `outbound-db-push-tjgn4` found zero duplicate groups. Guarded execution `outbound-db-push-v4zc6` took a transaction SHARE lock, rechecked zero duplicates and created only `WorkoutCompletion_activityId_key`; it changed no activity/completion rows and used no reset or `--accept-data-loss`.
- The unchanged standard schema-job command then succeeded as `outbound-db-push-8x5hp`: Prisma reported the database in sync and the normal seed refreshed10 training-plan templates. The new immutable issuance table/optional completion fields are applied before traffic. Execution-only guard arguments did not alter the job’s standard command, environment or runtime configuration.
- Candidate and production `/health` returned200/`ok`. A synthetic unauthenticated `PATCH /v1/planning/goals/synthetic/running-benchmark` returned401 on both, establishing route/auth-boundary availability without account reads/writes. This does not establish authenticated client saving, offline/relaunch delivery or complete native synchronization.
- Full service runtime spec, environment values/Secret Manager references, AI routes, CPU/memory, concurrency, timeout, networking/Cloud SQL and scaling were preserved. A fresh pre-promotion read confirmed the old `outbound-api-00193-hwp` still held100% traffic and the candidate was the latest ready revision; promotion explicitly named `outbound-api-00285-fey`, rather than a mutable latest pointer. It now serves100% traffic. Full resource: `projects/outbound-494602/locations/us-central1/services/outbound-api/revisions/outbound-api-00285-fey`.
- `outbound-planning-maintenance` was pinned to the same immutable image without execution; its other configuration and previous execution record were unchanged. Initial new-revision error/HTTP5xx log check returned zero entries. Private deployment/config/schema evidence lives under `/tmp/plainstride-running-deploy-*`; bounded proof is `/tmp/plainstride-running-deploy-proof.json`. Frozen evaluation reports retain their original source identities.

## Long-Run Days Follow-up Rollout — 2026-11-11

- Bruce explicitly instructed “install and deploy and then verify.” This permits merge, production deployment and signed device installation before native verification. UX QA remains `Incomplete`: the Mac was unlocked, but DeviceHub continued returning AppleEvent error 1712 after a host restart and fresh CUA session. No product finding was reported; the changed native screens remain unverified. This order exception is not a QA pass or a blanket waiver.
- Deployed committed source `a521abd4` as Cloud Run revision `outbound-api-00287-tip`. Cloud Build: `109a8277-f90c-44c7-a3bc-c39699e5ecb8`. Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:ff1f63b3d2e9803e4c56d962f92b13cd568a6cdb70469edfabb3fa535d94f7db`.
- The candidate revision spec matched serving revision `outbound-api-00285-fey` across environment values/Secret Manager references, runtime identity, CPU/memory, concurrency, timeout, Cloud SQL, VPC, autoscaling and probes. Only the image changed. Promotion explicitly assigned 100% traffic to `outbound-api-00287-tip`; the existing `running-planning` tag now points to it. The temporary candidate tag was removed.
- No Prisma schema change was present, so no schema job, seed, reset or production data edit ran. `outbound-planning-maintenance` was pinned to the same immutable image without execution. Its configuration matched apart from the image and Cloud Run's generated `client.knative.dev/nonce`; its prior successful execution record and the enabled 02:15 `America/Los_Angeles` scheduler remained unchanged.
- Candidate and production `/health` returned HTTP 200/`ok`; an unauthenticated `PATCH /v1/planning/goals/synthetic/running-benchmark` returned 401. The revision-specific error/5xx log query with a 30-minute lookback returned zero entries. No account-specific request sequence was inferred from production logs.
- Disposable deployed-image job `outbound-plan-recreate-verify` completed and was deleted. It imported only `./dist/services/planning/longRunDays.js`, had no environment variables, Cloud SQL attachment or VPC configuration, and ran no database or account operation. It reported allocation `{ordinarySeconds:2970,longSeconds:3960}`, equal-history code `long_run_days_capacity`, and invalid weekday subset code `long_run_days_selection`. Cloud Run Gen2 rejected the requested 256 MiB minimum before creating a resource; the successful disposable job used its 512 MiB platform minimum, CPU 1, 60-second timeout and zero retries. Its bounded output and execution metadata are at `/tmp/plan-recreate-deploy-proof.json` and `/tmp/plan-recreate-verify-*`.
- A signed iOS build (`1.7.14` build `68`) was installed and launched on Bruce main (iPhone 17 Pro). This confirms installation and launch, not the changed native UX behavior. The Mac was unlocked, but DeviceHub continued returning AppleEvent error 1712 after a host restart and fresh CUA session. The independent reviewer reported no product finding, but could not inspect the changed native screens; QA remains `Incomplete`. No test suite or store publication ran.

## Account Calendar and Activity Projection Rollout — 2026-11-11

- Deployed merged source commit `aac3ed855b628b73a69dad3ff07d230ab89511f8` as Cloud Run revision `outbound-api-00196-gld`. Cloud Build: `504b3642-e800-465f-b153-42f8be63ae26`. Immutable image: `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:634d08c24174014e389cfad2a9927ced3134cb9ac4fa905bdcada361ede5109f`.
- The exact-image schema job preflight showed only `User.planningStateRevision INTEGER NOT NULL DEFAULT 0` and nullable `User.calendarTimeZone TEXT`. Execution `outbound-db-push-6tp2v` applied the Prisma schema with an execution-only `npx prisma db push --skip-generate` override; it did not run `seed:training-plans`, reset or rebuild the database. The stored job command and secret configuration remain unchanged.
- Candidate and production service specifications matched except for the image. The named revision now serves 100% of production traffic. Both `https://outbound-api-186140050970.us-central1.run.app/health` and the generated Cloud Run service URL returned HTTP 200 with `{"status":"ok","version":"0.1.0"}`. A 30-minute revision-specific error/HTTP 5xx log query returned no entries.
- `outbound-planning-maintenance` is pinned to the same immutable image and was not executed. TypeScript build and Prisma generation passed; no test suite ran. Authenticated account behavior and mobile runtime behavior were not independently exercised.

## Daily Planning Maintenance

The `outbound-planning-maintenance` Cloud Run Job uses the latest ready `outbound-api` image, the same runtime service account, Cloud SQL attachment, database secret, and adaptive-planning environment. Its container command is `npm run planning:maintenance`. Cloud Scheduler invokes it daily at 02:15 in `America/Los_Angeles` using the runtime service account's OAuth identity.

After each backend deployment, update the job to the new immutable service image digest before executing it. Verify both resources with:

```sh
$HOME/google-cloud-sdk/bin/gcloud run jobs describe outbound-planning-maintenance \
  --project=outbound-494602 --region=us-central1

$HOME/google-cloud-sdk/bin/gcloud scheduler jobs describe outbound-planning-maintenance-daily \
  --project=outbound-494602 --location=us-central1
```

`GROUP_MEMBER_LIMIT` controls the capacity assigned to newly created Groups and defaults to `500`. The backend accepts values from `2` through `5000`, returns the active policy to clients, and snapshots the value onto each Group so later configuration changes do not unexpectedly shrink or expand existing groups.

The Social Groups cutover is intentionally destructive before release. Rebuild a disposable local database from the final Prisma schema, then reseed:

```sh
cd backend
npm run db:rebuild
npm run seed:test-personas
```

For Cloud Run, deploy the matching image and run the pinned `outbound-db-push` schema job before moving traffic. The standard production job refuses destructive schema changes. The historical Social cutover required a separately authorized reset of disposable pre-release data; it is not the production deployment default.

Android weather uses the authenticated `GET /v1/weather/current` proxy. The proxy rounds coordinates to two decimals, keeps account/locale/location results in memory for 30 minutes, honors MET Norway conditional responses, and never logs coordinates. It uses the keyless global Locationforecast API because Google Weather requires billing and a server credential; the provider boundary can move to Google without changing the Android contract. Set `WEATHER_PROVIDER_USER_AGENT` to an identifying application/domain plus support contact before production deployment (for example `Plainstride/1.0 https://plainstride.run`). Keep the response attribution accessible from weather surfaces through the weather details; the response is derived from MET Norway data licensed under CC BY 4.0.

Outdoor elevation correction uses the public Mapzen Terrain Tiles dataset hosted through the AWS Registry of Open Data. It requires no API secret. Cloud Run fetches only the zoom-14 tiles intersecting the sampled route, keeps a bounded in-memory tile cache, and does not log coordinates. Activity detail links the required Mapzen/source-agency attribution. If terrain lookup is unavailable, iOS preserves the activity and uses its stricter on-device GPS-altitude fallback.

Raw command equivalent:

```sh
$HOME/google-cloud-sdk/bin/gcloud run deploy outbound-api \
  --project=outbound-494602 \
  --account=bruce.xia74@gmail.com \
  --region=us-central1 \
  --source=backend \
  --allow-unauthenticated \
  --service-account=outbound-api-runtime@outbound-494602.iam.gserviceaccount.com \
  --network=default --subnet=default --vpc-egress=private-ranges-only \
  --concurrency=100 --min=0 --max=1 \
  --update-secrets=DATABASE_URL=outbound-database-url:latest,APP_AI_KEY=outbound-app-ai-key:latest,RESEND_API_KEY=outbound-resend-api-key:latest \
  --update-env-vars='FEEDBACK_EMAIL_FROM=Plainstride <info@plainstride.com>'
```

Notes:

- Do not pass `backend/.env` to `--env-vars-file`. That flag expects YAML or JSON map syntax, not dotenv format.
- Keep Cloud Run env and secret wiring on the service itself, then redeploy code with `--source=backend`.

## Monitor Backend Logs

Use the repository helper to stream production Cloud Run logs, including output from backend `console.log`, `console.warn`, and `console.error` calls:

```sh
./scripts/monitor-backend-logs.sh
```

Other useful views:

```sh
# Read the last hour once instead of streaming.
./scripts/monitor-backend-logs.sh recent

# Stream only entries with severity ERROR or higher.
./scripts/monitor-backend-logs.sh errors

# Follow one tagged backend subsystem.
./scripts/monitor-backend-logs.sh tail --log-filter='textPayload:"[live-coach]"'

# Follow the local backend started by the iOS build helper.
./scripts/monitor-backend-logs.sh local
```

Use `LOG_FRESHNESS` and `LOG_LIMIT` to adjust the recent views. The script also accepts the deployment defaults `PROJECT_ID`, `GCLOUD_ACCOUNT`, `REGION`, `SERVICE`, and `GCLOUD_BIN`. Stop a streaming view with Control-C. Do not log authentication tokens, raw locations, health data, or full AI prompts and responses.

## Live Coaching Audio Rollout

For the canonical production target, the deploy script defaults to the already-approved live-coach production profile. This prevents an ordinary backend code deploy from silently replacing active production settings with the original pre-rollout safety defaults. Non-production project/service targets still default live coaching and the planner to disabled, `en` and `zh-Hans`, the Google Cloud TTS route enabled, one female and one male product voice, and dynamic rollout at zero. Google TTS and Vertex AI authenticate through the attached Cloud Run runtime service account.

The same script forwards the enabled persona/voice allowlists, per-contract cue limits, 1.5 second live provider deadline, route-policy version, Google endpoint identity/region, founding-user limit/trial-run limit, and gated Gemini planner model/project/location/deadline. The approved Chirp 3 HD mappings live inside the backend adapter. See `docs/live-coach-operations.md` for operations and `docs/live-coach-data-boundaries.md` for the exact Gemini/TTS payloads.

Production dynamic access uses `LIVE_COACH_ACCESS_MODE=founding_trial`, `LIVE_COACH_FOUNDING_USER_LIMIT=1000`, and `LIVE_COACH_TRIAL_RUN_LIMIT=3`. The oldest 1,000 accounts receive a durable promotion grant when first evaluated. Later accounts reserve a trial when a dynamic session starts, consume it only after the first successful dynamic cue in that session, and release it on cancellation, expiration, provider failure, or a session that never receives dynamic audio. After three consumed trials, dynamic generation returns `entitlement_required` while reviewed fixed guidance continues. `open_beta` remains an explicit unlimited development/temporary-operations mode.

The deploy helper forwards `LIVE_COACH_PAID_MODE_READY` and defaults it to `false`. Set it to `true` only for an intentional paywall test or after the RevenueCat products, published paywall, client key, backend secret key, and signed webhook are ready. This flag makes the contextual Live Guidance upgrade route available after trial exhaustion; it does not interrupt a workout or remove fixed guidance.

Operational sequence:

1. Enable `texttospeech.googleapis.com` in `outbound-494602` and confirm the Cloud Run runtime identity can consume it.
2. For local generation, authenticate ADC with `gcloud auth application-default login` and set the quota project to `outbound-494602`.
3. Validate one request with `./scripts/generate-live-coach-audio.sh --smoke`.
4. Inspect the catalog with `./scripts/generate-live-coach-audio.sh --list`, then generate the 240 content-addressed review entries for the active female/male Google voices with `./scripts/generate-live-coach-audio.sh`.
5. Listen to every review WAV and mark every manifest entry approved. The active key ID is `live-coach-audio-2026-v1`; its public PEM is in the iOS plist and its private PEM is in Secret Manager as `outbound-live-coach-manifest-private-key`. Publish explicitly with `npm run live-coach:publish-audio -- --review-manifest PATH --approved` after loading the private key through a protected file or process environment.
6. Configure the immutable HTTPS manifest/asset URLs and set `LIVE_COACH_AUDIO_PACK_PUBLISHED=true`.
7. Deploy `fixed_only`, verify device playback and rollback, apply the Prisma schema, then deploy `dynamic` plus the planner with a 0% rollout. Measure real-device first audio before explicitly raising the percentage.

For a replacement pack after the rollout configuration has already been approved, run `./scripts/redeploy-live-coach-voices.sh`. Unlike the minimal-cost general deploy defaults, this guarded wrapper preserves the current production live-coach settings, validates the published manifest contents, deploys a no-traffic candidate, probes that exact revision, and shifts traffic only after it is healthy.

Representative deploy environment (placeholders only):

```sh
GOOGLE_CLOUD_TTS_ENABLED=true \
GOOGLE_CLOUD_TTS_API_ENDPOINT=us-texttospeech.googleapis.com \
ALIBABA_AI_ENABLED=false \
LIVE_COACH_SERVER_AUDIO_MODE=fixed_only \
LIVE_COACH_ACCESS_MODE=founding_trial \
LIVE_COACH_FOUNDING_USER_LIMIT=1000 \
LIVE_COACH_TRIAL_RUN_LIMIT=3 \
LIVE_COACH_PAID_MODE_READY=false \
LIVE_COACH_PLANNER_ENABLED=true \
GEMINI_LIVE_COACH_PLANNER_MODEL=gemini-3.8-flash \
GEMINI_VERTEX_PROJECT_ID=outbound-494602 \
GEMINI_VERTEX_LOCATION=global \
GEMINI_LIVE_COACH_PLANNER_DEADLINE_MILLISECONDS=45000 \
LIVE_COACH_PROVIDER_DEADLINE_MILLISECONDS=1500 \
LIVE_COACH_AUDIO_PACK_PUBLISHED=true \
LIVE_COACH_AUDIO_MANIFEST_URL='https://cdn.example/live-coach/2026-10-22.1/manifest.json' \
LIVE_COACH_AUDIO_ASSET_BASE_URL='https://cdn.example/live-coach/2026-10-22.1/assets' \
./scripts/deploy-backend-gcloud.sh
```

Startup rejects enabled configurations with an incomplete pack, non-HTTPS URLs, missing planner project/key, missing TTS model/voice mappings, or prematurely enabled subscription mode. To stop new AI cost immediately while retaining approved fixed audio, redeploy with `LIVE_COACH_SERVER_AUDIO_MODE=fixed_only` and `LIVE_COACH_PLANNER_ENABLED=false`. Use `disabled` when server audio itself must be unavailable. iOS uses exact matching bundled or downloaded recordings after the 1.5 second deadline; unavailable audio remains silent.

Publication requires `LIVE_COACH_AUDIO_MANIFEST_SIGNING_KEY_ID=live-coach-audio-2026-v1` and the Secret Manager ES256 private PEM supplied to `LIVE_COACH_AUDIO_MANIFEST_PRIVATE_KEY` without logging it. Keep the private key outside the repo. The app verifies the signed envelope before accepting a remote manifest, then verifies each WAV by SHA-256. A missing/unknown public key or invalid signature leaves the last-known-good or bundled pack untouched.

## Secret Manager Plan

First-party authentication additionally requires `APPLE_CLIENT_ID`, `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`, `AUTH_ACCESS_KEY_ID`, `AUTH_ACCESS_PRIVATE_KEY`, and `AUTH_ACCESS_PUBLIC_KEYS` (a JSON map containing the current and immediately previous ES256 public keys). Android Google sign-in requires `GOOGLE_AUTH_CLIENT_IDS`, a comma-separated allowlist of OAuth client IDs whose audiences the backend accepts. Keep both the iOS client ID and the Android Credential Manager web/server client ID in the production allowlist; debug and release Android packages can share that server client ID when each package and signing certificate has its own Android OAuth credential. Production startup fails when this allowlist is empty. The deploy helper carries the production allowlist explicitly so a later service update cannot silently drop it. Store private keys in Secret Manager. Set `AUTH_ACCEPT_LEGACY_FIREBASE=true` only during beta migration.

Rewards administration requires `REWARDS_ADMIN_EMAILS`, a comma-separated allowlist of verified Plainstride account emails. The production deploy profile defaults this to `GCLOUD_ACCOUNT`; explicitly pass an empty value to disable administration. The admin portal starts at `/admin`, with feature controls at `/admin/feature-controls` and rewards operations at `/admin/rewards`, and requires `REWARDS_ADMIN_GOOGLE_CLIENT_ID`; that web client ID must also appear in `GOOGLE_AUTH_CLIENT_IDS`. Keep the allowlist narrow, require MFA on the underlying identity-provider accounts, and use the audited admin API instead of direct database edits for routine code and grant operations. See `docs/rewards-admin-portal.md` for the OAuth origin and deployment checklist.

Local stack startup generates an ephemeral ES256 access-token key pair in memory when those auth variables are not supplied. Do not create or commit development PEM files; set the environment variables explicitly only when stable local keys are required across restarts.

Never set `AUTH_ENABLE_DEBUG_PERSONAS` in production; startup deliberately fails if it is true. Local development uses the explicitly committed `backend/config/dev-auth-*.pem` fixture key, which must never be deployed.

`DATABASE_URL`, `APP_AI_KEY`, and `RESEND_API_KEY` are Secret Manager references on Cloud Run. Google Cloud TTS uses the runtime service identity instead of a stored API key. Never reintroduce secret values as ordinary environment variables. Set `FEEDBACK_EMAIL_FROM` to a sender on a verified mail-provider domain; `FEEDBACK_EMAIL_TO` is optional and defaults to the private product-feedback inbox.

Recommended secrets:

- `outbound-database-url`
- `outbound-app-ai-key`
- `outbound-resend-api-key`

Provision first-party production authentication in one pass after downloading
the Apple `.p8` key:

```sh
APPLE_PRIVATE_KEY_FILE=/secure/path/AuthKey_8Z4P665DD3.p8 \
  ./scripts/provision-production-auth.sh
```

When the three authentication secrets and IAM bindings already exist, configure
Cloud Run, deploy, and verify health without replacing any secret versions:

```sh
CONFIGURE_ONLY=1 ./scripts/provision-production-auth.sh
```

The production defaults are Apple client ID `plainstride.outbound`, Team ID
`WT54K7D7VH`, Apple Key ID `8Z4P665DD3`, and access-token key ID
`production-v1`. Override them through the same-named environment variables.
The script deliberately refuses to overwrite existing secrets; signing-key
rotation requires overlapping current and previous public keys.

Create the secrets:

```sh
printf '%s' 'postgresql://outbound_app:REDACTED@PRIVATE_IP:5432/outbound?sslmode=require&connection_limit=5&pool_timeout=10' | \
  $HOME/google-cloud-sdk/bin/gcloud secrets create outbound-database-url \
    --project=outbound-494602 \
    --data-file=-

printf '%s' 'REDACTED_APP_AI_KEY' | \
  $HOME/google-cloud-sdk/bin/gcloud secrets create outbound-app-ai-key \
    --project=outbound-494602 \
    --data-file=-

printf '%s' 'REDACTED_RESEND_API_KEY' | \
  $HOME/google-cloud-sdk/bin/gcloud secrets create outbound-resend-api-key \
    --project=outbound-494602 \
    --data-file=-
```

If the secret already exists, add a new version instead:

```sh
printf '%s' 'SECRET_VALUE' | \
  $HOME/google-cloud-sdk/bin/gcloud secrets versions add SECRET_NAME \
    --project=outbound-494602 \
    --data-file=-
```

Grant the dedicated runtime identity access:

```sh
$HOME/google-cloud-sdk/bin/gcloud secrets add-iam-policy-binding outbound-database-url \
  --project=outbound-494602 \
  --member='serviceAccount:outbound-api-runtime@outbound-494602.iam.gserviceaccount.com' \
  --role='roles/secretmanager.secretAccessor'

$HOME/google-cloud-sdk/bin/gcloud secrets add-iam-policy-binding outbound-app-ai-key \
  --project=outbound-494602 \
  --member='serviceAccount:outbound-api-runtime@outbound-494602.iam.gserviceaccount.com' \
  --role='roles/secretmanager.secretAccessor'

$HOME/google-cloud-sdk/bin/gcloud secrets add-iam-policy-binding outbound-resend-api-key \
  --project=outbound-494602 \
  --member='serviceAccount:outbound-api-runtime@outbound-494602.iam.gserviceaccount.com' \
  --role='roles/secretmanager.secretAccessor'
```

Wire the Cloud Run service to secrets:

```sh
$HOME/google-cloud-sdk/bin/gcloud run services update outbound-api \
  --project=outbound-494602 \
  --region=us-central1 \
  --set-secrets=DATABASE_URL=outbound-database-url:latest,APP_AI_KEY=outbound-app-ai-key:latest,RESEND_API_KEY=outbound-resend-api-key:latest \
  --update-env-vars='FEEDBACK_EMAIL_FROM=Plainstride <info@plainstride.com>'
```

Wire the Cloud Run job to secrets too:

```sh
$HOME/google-cloud-sdk/bin/gcloud run jobs update outbound-db-push \
  --project=outbound-494602 \
  --region=us-central1 \
  --set-secrets=DATABASE_URL=outbound-database-url:latest
```

The production deploy helper keeps a new revision off traffic, pins `outbound-db-push` to that revision's exact image digest, executes the schema job, and only then moves traffic. Set `RUN_SCHEMA_SYNC=0` only for a deployment that is known not to need database access or when schema work is being coordinated separately. An explicit `--no-traffic` still runs the schema job by default but leaves traffic unchanged.

The production job runs `npx prisma db push --skip-generate` followed by `npm run seed:training-plans`. It refuses schema changes that require accepting data loss; destructive changes require explicit authorization and a separately coordinated job command. Prisma Client generation is skipped because the immutable runtime image already contains the generated client and runs as a non-root user. If applying the job manually, always update it to the same image digest as the target `outbound-api` revision first; a stale job image can report success while applying an older Prisma schema.

The 2026-08-30 planner migration intentionally deleted only the 27 legacy `LiveCoachSession` rows and their `LiveCoachCue` children before adding the required plan columns. Accounts, entitlements, trial usage, activities, workout plans, and all other product data were preserved.

After that, confirm the service and schema job contain `valueFrom.secretKeyRef`, not plaintext `value` entries.

Provider-side AI-key rotation is separate from Secret Manager migration: create a replacement key in the relevant AI provider, add it as a new Secret Manager version, verify the service, then revoke the old provider key. The assistant uses its own secret; Google Cloud TTS uses the Cloud Run runtime identity and has no provider key to rotate.

## Launch Operations

- Rate limiting is enforced in-process: 300 requests/minute per IP generally, 30/minute on auth, 20/minute on assistant/companion/guide, and 10/minute on transcription. These limits apply per warm instance; use an external shared limiter before adversarial-scale traffic.
- Run the representative health-path smoke load with `LOAD_TEST_BASE_URL=https://SERVICE_URL npm run load:smoke` from `backend/`. Override `LOAD_TEST_CONCURRENCY` and `LOAD_TEST_REQUESTS` as needed.
- Verify the uptime check, 5xx alert, Cloud SQL CPU/connections/storage alerts, and monthly budget notification after any project move.
- Restore test: clone the newest backup into a temporary instance, validate schema and representative rows, record the recovery time, then delete the temporary instance. The first drill completed August 18, 2026 using a 01:35 UTC point-in-time clone; all 10 seeded training-plan templates were present. Repeat this drill before launch after any material schema or backup-policy change.
- Owner access is currently limited to `bruce.xia74@gmail.com` and `cindyx@plainstride.com`. Both accounts must enforce MFA; keep these as emergency administrators and use narrower roles for routine work.

## Manual Schema Changes

Default rule for this repo:

- for manual schema fixes, prefer direct SQL in Cloud SQL Studio or `psql`
- do not rely on Cloud Run jobs for one-off schema debugging

Use a privileged DB login for manual DDL:

- `postgres`, if you have/reset that password
- or your own IAM DB user after granting it schema privileges

The runtime user `outbound_app` should stay focused on app access. Humans should not need to fetch its password for day-to-day schema work.

## Granting IAM DB Access

Run the following as a privileged DB user in the `outbound` database to let IAM user `bruce.xia74@gmail.com` fully administer the schema:

```sql
grant connect on database outbound to "bruce.xia74@gmail.com";

grant usage, create on schema public to "bruce.xia74@gmail.com";

grant all privileges on all tables in schema public to "bruce.xia74@gmail.com";
grant all privileges on all sequences in schema public to "bruce.xia74@gmail.com";
grant all privileges on all functions in schema public to "bruce.xia74@gmail.com";

alter default privileges for role outbound_app in schema public
grant all privileges on tables to "bruce.xia74@gmail.com";

alter default privileges for role outbound_app in schema public
grant all privileges on sequences to "bruce.xia74@gmail.com";

alter default privileges for role outbound_app in schema public
grant all privileges on functions to "bruce.xia74@gmail.com";
```

If you want the IAM user to be able to change ownership or manage privileges created by multiple roles later, use `postgres` for those operations instead of relying on grants alone.

## App Wiring

- `ios/Outbound/Outbound/Core/APIClient.swift` reads `OutboundAPIBaseURL` from `Info.plist`.
- `ios/Outbound/SupportFiles/Info.plist` is the place to point the app at a Cloud Run URL for testing.
- Default fallback remains `https://api.outbound.run/v1`, but that hostname is not currently live.

## Public Invite Links

- Canonical invite host: `https://plainstride.ai`.
- Keep `run.plainstride.com` mapped to the `outbound-api` Cloud Run service and set `PUBLIC_WEB_BASE_URL=https://plainstride.ai` so generated links remain canonical.
- The apex `plainstride.ai` host is served by the Cloudflare `plainstride` Worker from the separate `~/dev/plainstride` repository. Its Worker must reverse-proxy `/.well-known/apple-app-site-association`, `/apple-app-site-association`, `/.well-known/assetlinks.json`, `/invite`, `/invite/*`, `/connect/*`, and `/live/group/*` to `https://run.plainstride.com`; keep the same paths in `assets.run_worker_first` so static-asset 404 handling cannot intercept them.
- Browser signups run through the separate `plainstride-rsvp` Worker at `run.plainstride.ai`. The apex `/runs/*` and `/rsvp/*` routes redirect there. Only the guest RSVP, arrival and finish endpoints under `/v1/social/activity-events` are forwarded from this subdomain. Keep bearer tokens off this proxy. Deploy only this Worker from the website repository with `npx --yes wrangler@latest deploy --config rsvp/wrangler.jsonc`. The main website checkout lacks live Ideas resources. Preserve the active root Worker and assets.
- Verify both the public invitation handoff and a signup on the browser hostname, including cookie persistence and weekly email links. See [browser run board](wechat-rsvp.md#browser-run-board).
- The 2026-12-20 rollout uses the isolated RSVP Worker `6a0b7f68-8325-40ae-832f-eb03ce3f19a6`. Cloud Build `c42d6143-4362-41b3-9a34-deb398edecf9` produced image `sha256:733cfd38881d12b7a5fafdf427a67b2cab74936c45c3abc26f0a1b4cc716884c`. Revision `outbound-api-run-rsvp-5472fb34f` received 100% traffic with the original tags, runtime settings and IAM intact.
- The weekly guest and run board schema changes were applied once without a reset. Preserve the nullable `ActivityEventParticipant.userId` and guest rows on rollback. Route traffic to `outbound-api-run-rsvp-2905493c6` if needed. It includes blocked-participant filtering and differs from the final image only in the participant list stylesheet. Earlier images that require every participant to have a User are unsafe with guest data.
- The public smoke check verified occurrence, weekly and review links, the email form, two independent browser sessions, a companion, attendance, withdrawal and creation of a private app link. The database confirmed the shared attendance rows. The synthetic run was removed and its links returned 404. Installed-app handoff and WeChat delivery require separate device checks.
- The Cloud Run service also exposes the Plainstride marketing homepage at `/`, support at `/support`, Terms of Service at `/terms`, the public privacy policy at `/privacy`, and the public Android waitlist submission route at `POST /waitlist/android`; the Cloudflare Worker owns the public apex versions of the static pages.
- Android waitlist submissions are rate-limited, deduplicated by normalized email, and stored in `AndroidWaitlistEntry`. Deploy the API and run the pinned `outbound-db-push` job before directing visitors to the form.
- `IOS_APP_STORE_URL` defaults to the direct Plainstride App Store listing: `https://apps.apple.com/us/app/plainstride/id6800191455`.
- Set `ANDROID_PLAY_STORE_URL` to the production Play Store listing. Set `IOS_BETA_URL` and `ANDROID_BETA_URL` to TestFlight and Google Play testing enrollment links when those programs are active; omitted beta URLs are not shown.
- For Android App Links, set `ANDROID_PACKAGE_NAME` and comma-separated `ANDROID_SHA256_CERT_FINGERPRINTS` for every beta/production signing certificate that may open the canonical host.
- The backend serves `/.well-known/apple-app-site-association`, `/.well-known/assetlinks.json`, `/invite`, `/invite/*`, and `/live/group/:token` without API authentication.
- The iOS app declares `applinks:plainstride.ai` and accepts live-group invitations immediately when authenticated or after the recipient signs in.
- The referral URL stays canonical across platforms and release channels. Installed apps claim it through Universal Links/App Links; otherwise the landing page shows the matching production store and any configured beta enrollment destination.

## Environment Reality Check

- The local backend can run assistant-only when `DATABASE_URL` is absent, or use the embedded Postgres workflow documented above.
- The live Cloud Run service is connected to the `outbound` Cloud SQL database, so authenticated activity, planning, personalization, safety, social, and account-deletion routes can use durable storage.
- Production deploys automatically pin and execute `outbound-db-push` before routing traffic. If that automation is explicitly disabled, deploy the API without traffic, pin the job to the new revision's exact image digest, execute it, and only then route traffic.
- Fuzzy connection search requires the schema-declared `pg_trgm` extension and `User` trigram indexes. The route falls back to literal matching while the extension is absent; execute the pinned schema job to enable fuzzy results after deploying the matching image.
- Activity history sync requires the nullable `Activity.clientData`, `clientUpdatedAt`, `deletedAt`, and `updatedAt` fields. After deploying this change, run the pinned schema job before distributing the matching iOS build. Existing activity rows are restored through the route's legacy-field adapter and are upgraded to lossless client snapshots the next time a device with a local copy synchronizes.
- Activity photo sync requires the current `Photo` columns and uniqueness constraints. Deploy the API and run the pinned schema job before distributing the matching iOS build. Uploads are idempotent by `(activityId, clientPhotoId)`; the iOS client keeps local JPEGs, retries missing uploads at launch/foreground, and downloads authenticated copies when restoring history on another device.
- The coherent companion schema adds evidence, belief, episode, conversation, context-manifest, situational-signal, action, and outcome tables. Deploy the service image and execute the pinned `outbound-db-push` job before enabling `/v1/companion` clients against that revision.
- Live coaching adds session, metadata-only cue, entitlement, and usage-period tables; each session now requires compiled-context v2 plus guidance-plan/hash and planner status/model/prompt-version fields. Run the pinned schema job before enabling the planner or distributing the matching iOS build; no compatibility migration for pre-launch live-coach rows is maintained.
- Social workout presence adds `ActiveWorkoutPresence`. Deploy the API and run the pinned schema job before distributing the matching iOS build; the connection list treats missing or expired presence as inactive, so stale sessions fail closed.
- Cross-device settings add the one-to-one `UserPreferences` row and authenticated `GET`/`PUT /v1/auth/me/preferences`. Deploy the API and execute the pinned schema job before distributing the matching iOS build so a first client upload cannot reach a runtime with the old Prisma schema.

Coaching preplanning adds `LiveCoachPreparation` and `LiveCoachSession.preparationId`. Deploy through the standard pinned schema job before installing the matching iOS build. Existing rows need no reset. Keep `outbound-planning-maintenance` pinned to the deployed image so it also purges expired preparations; see `docs/live-coach-operations.md` for the preparation protocol.

## Deterministic Guide Profile Recovery

- Authenticated `GET /v1/guide/profile` creates a missing guide profile from the account’s saved running history; existing profiles are returned unchanged. No AI credential is needed. Deleted activities are excluded, and empty history yields a finite empty snapshot without an invented pace.
- New activity saves await independent profile rebuilding and planning-event enqueueing before returning. A failed completion task logs only its operation, outcome, numeric status when available, and error type.
- `guide_profile_resolution` reports missing-profile repair success/failure without account identifiers or activity data. Rebuild responses use the persisted profile, preserving preferred pace and existing customization.

- Verified 2026-10-20 (America/Los_Angeles): revision `outbound-api-00235-dum` serves 100% of traffic; all prior environment/secret bindings were preserved, exact-image schema job `outbound-db-push-6m5fn` succeeded, planning maintenance uses the same image, and production `/health` returned 200. The affected missing profile was persisted with a usable pace reference.
- Synthetic runtime calls through the configured `gpt-6-luna` succeeded on their first attempts: Simplified Chinese activity analysis in 4.64 seconds and English weekly review in 4.78 seconds. Backend build and focused recovery/task-isolation/provider/locale checks passed; no test suite ran. Phone audio alerts have not been reverified. The temporary repair job and candidate tag were removed.

## Effective workout prescription follow-up — 2026-11-10

- Deployed backend source from commit `e32cd9c2` as candidate `outbound-api-00193-hwp`, image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:1ebf47ffc00fd6f71050e7004985a4fff79f48e9fc01a9969c035d9a328aedcc`.
- Candidate `/health` returned `{"status":"ok","version":"0.1.0"}` before promotion. The revision now serves 100% of traffic and production `/health` returned the same result. Previous revision `outbound-api-00192-2bs` remains available for rollback.
- The prior and candidate revisions had identical environment configuration (66 entries, including Secret Manager references), service account, CPU/memory, concurrency, timeout, Cloud SQL attachment, VPC egress, and scaling settings. No Prisma schema delta was present; no schema or seed job ran. `outbound-planning-maintenance` was pinned to the candidate image without execution.
- No test suite ran. The iOS device build and installation are recorded in `workout-edits.md`.

## Per-user live location consent guard

Apply the additive `LiveGroupParticipant.locationConsentConfirmed` schema change before deploying the API. For the exact runtime image, use the schema-only `npx prisma db push --skip-generate` command. The default is false, so existing memberships must opt in again. Only updated app builds can opt in, with `explicitLocationConsent: true`. The location checkpoint requires the returned `joinedAt` generation. Updated apps require `locationAuthorizationVersion: 1` before using group locations. Roll out the backend and mobile updates together. After the API changes, the retired group channel issues no new credentials. Previously issued credentials expire within two minutes. Keep existing Safety and voice channel configuration.


## Structured Live Coaching Contract — 2026-11-14

- Backend `ee237415`, iOS `767f9889`, Android `c26820ef` add request contract 2. Field ownership, bounds and retained released-iOS ingress are documented in `live-coach-data-boundaries.md`.
- Deployed merged main to `outbound-api-00199-8ml`; traffic is 100%. `/health` passed. The helper's standard schema synchronization completed as `outbound-db-push-v4jxb`; this feature adds no schema fields or custom data migration. Existing production planner, audio, access and paid-mode settings were preserved.
- Unauthenticated, synthetic contract probes passed on both the service URL and the exact mobile API hostname: a valid structured request reaches authentication (`401 authentication_required`); a request containing execution prose fails validation (`400 invalid_coaching_request`). These probes do not create sessions or mutate account data and do not establish AI/audio delivery.
- TypeScript build, focused provider/database-free contract checks, Android livecoach Kotlin compile, iOS compile and signed build, actual Swift request encoding against the backend schema, scoped diff review and design-system check passed. No full test suite, simulator or emulator run was performed.
- Installed the signed updated app on Bruce main. Launch failed with CoreDevice `Locked` because the phone was locked. Physical listening, real authenticated coaching, countdown, music mixing and background lifecycle remain unverified. Open the installed app after unlocking the phone to continue device verification. No mobile store release was submitted.

## iOS Plan Adjustments — 2026-11-15

- Deployed the backend tree through `10049c21` as `outbound-api-pa-10049c21`, serving 100% of traffic. Cloud Build `65cbf238-d3ef-44b2-ae18-22f65d0274fd` produced immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:0906cc6f79ee89b16b1d30e03a698a947df86b2ef3a1ed1daa1deaff6573377e`.
- Exact-image schema job `outbound-db-push-hkssc` succeeded with the standard non-destructive Prisma push and training-template seed. The additive `PlanChangeCommand` schema supports private preview and retry receipts; no reset or data-loss override ran. The contract is in [plan-adjustments.md](plan-adjustments.md).
- Environment values/Secret Manager references, runtime identity, CPU/memory, concurrency, timeout, Cloud SQL, networking and scaling were preserved. `outbound-planning-maintenance` is pinned to the same image without execution; both jobs retain their prior commands and configuration.
- Candidate and production `/health` returned 200/`ok`; unauthenticated `GET /v1/planning/plan-changes/context` returned 401. These establish deployment and the authentication boundary, not authenticated scheduling behavior. Local backend/iOS compilation and the design checker passed. Bruce explicitly waived UX verification; no test suite or runtime UX checks ran.
- Private deployment/configuration evidence is under `/tmp/plainstride-plan-adjustments-deploy/`.

## Retained plan history and completed Today — 2026-11-17

- Backend source `24b29072` deployed as `outbound-api-hist-24b29072`, serving 100% of traffic. Cloud Build `8931dee5-63da-4121-a0bf-4e6918c33617` produced immutable image digest `sha256:2d1fa185ea7ccc29e0355e2bf365b2e7f30dcd546be8d42f9ffb52523ba70fd1`.
- The backend delta from prior production source `10049c21` contains only retained active-plan workout history and completed-day suggestion changes. Source deployment preserved service configuration; no schema, seed, reset or maintenance execution ran.
- Candidate and production `/health` returned 200; unauthenticated planning-state access returned 401. Authenticated history contents and phone presentation remain for Bruce's device verification; deployment health alone does not establish them.
- Local deployment/promotion evidence: `/tmp/plan-history-backend-deploy.log` and `/tmp/plan-history-backend-promote.log`.


## Private completed-workout headings — 2026-11-19

- All 21 reviewed task files are preserved exactly on main through the scoped recovery commits `581dce3e` (backend), `c0582ee2` (Android), and `9c04ef3c` (iOS). No duplicate merge was applied.
- Deployed committed source `d26c4d6d` as `outbound-api-title-d26c4d6d`, now serving 100% of production traffic. Cloud Build `45ce0269-77e1-47ac-abd4-e0b584752c5a` produced immutable image digest `sha256:0653fbcfc985475763f15dd11b35127c704e0061893f980f4329d8781699d0be`. Its backend delta from prior production `24b29072` contains only the three completed-heading implementation files; retained plan history remains included.
- Candidate and production `/health` returned 200/`ok`. Environment values and Secret Manager references, runtime identity, CPU/memory, concurrency, timeout, Cloud SQL attachment, networking and scaling were preserved. Planning maintenance was pinned to the same image with its prior configuration and was not executed. No schema synchronization, seed, reset or data migration ran.
- Backend TypeScript build and scoped diff checks passed; no test suite ran. Independent UX QA remains `Incomplete` because runtime visual/accessibility evidence is missing; that review is nonblocking under the current policy. The exact task iOS build was installed and launched on Bruce main on November 17; no new phone or runtime UX verification occurred during this deployment. Private deployment/configuration evidence is under `/tmp/completed-title-deploy/`.

## Saved Plan RPE Contract Rollout — 2026-11-23

- Merged fix `f8ef214f` (`deb119fa` implementation) makes generated step RPE targets arrays and normalizes saved scalar targets to `[value, value]` at shared planning-state serialization, without changing stored plans or effort meaning.
- Built current production revision `outbound-api-manual-completion-4defa4ac`'s recorded source archive with only the eight reviewed RPE-fix source overlays. Every existing overlay's pre-change bytes matched the live archive. Main's unrelated, undeployed route-planning feature was excluded. Cloud Build: `8edca7b8-e016-4f23-905e-563c8dbd43e1`.
- Candidate `outbound-api-rpe-ranges-f8ef214f` uses immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:c178dfb946f94b4ddc218b86f7a25c3555fdbf9497851fad36690165ae1413dd`. Candidate `/health` passed before explicit promotion to 100%; production `/health` returned 200/`ok` afterward.
- Full runtime/container specification matched the preceding revision except image; runtime annotations, environment/Secret Manager references, service identity, CPU/memory, concurrency, timeout, Cloud SQL, network/egress and scaling were preserved. `outbound-planning-maintenance` was pinned to the same image; its remaining configuration and previous execution record were unchanged. No schema, seed, reset, plan recreation or maintenance execution ran.
- TypeScript builds passed against both main and exact live-source staging. Manual synthetic shape evaluation covered 12 adapter examples plus scalar/range/null/missing/pace preservation; normalized nested output decoded using Swift's `[Int]?` contract. No test suite or phone/UI verification ran. Initial new-revision error/HTTP 5xx query returned no entries.
- Bounded read-only execution `outbound-db-query-once-957w4` imported the deployed `normalizeWorkoutStepTargets` serializer and read only the exact affected account's latest active-plan step modality/RPE inputs. At `2026-11-24T03:51:08Z`, all eight steps serialized with array RPE: six existing running arrays remained arrays and two saved walking numbers became arrays; exact effort meaning was preserved. The probe emitted only type counts/booleans, made no database writes, and did not invoke the state assembler's issuance/revision mutations. Scratch configuration was restored to a no-op on the deployed digest. This verifies the affected saved shape through deployed code; an authenticated full API response and Amy's phone remain unverified.
- Private configuration/staging evidence: `/tmp/outbound-rpe-deploy-manifest.json`, `/tmp/outbound-rpe-config-proof.json`, and `/tmp/outbound-rpe-*-service.json`.

## ORS Route Provider Activation — 2026-11-23

- Revision `outbound-api-ors-b94e1eda` serves 100% of production traffic. Cloud Build `cf71a744-0c81-4b56-acff-f37f929d4feb` produced immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:c3d31d83ca03eb1a1bb269e30b715d3a1a0f17c691ece5608d24c7162189190d`.
- Built the preceding production image's recorded source archive, retaining its RPE fix and all other deployed code, with only the route-planning module, endpoint registration and private local env loader added. Unrelated undeployed main changes were excluded.
- Preserved the complete runtime specification and annotations, including identity, networking, scaling and existing environment/secret bindings; additions are `ORS_API_KEY` from Secret Manager `outbound-ors-api-key:1` and `ORS_API_BASE_URL`. The local key is in owner-only `~/.config/plainstride/ors.env`; the tracked sample stays blank. No schema, seed, reset, or maintenance job execution ran.
- Candidate `/health` returned 200 and a valid unauthenticated route-generation POST returned 401; production `/health` returned 200 after promotion. These verify health and the authentication boundary, not an authenticated mobile API response.
- A bounded live ORS check through the backend route module used Bruce's requested Bellevue start and a 10 km target (9–11 km tolerance). It returned two closed loops, 10.78 km/255.8 m ascent and 10.33 km/192.4 m ascent, in 3.3 seconds; both started within 7 m, with 0.2%/0.6% repeated exact edges. Less-climbing ranking put the 192.4 m option first. This is provider/module evidence, not phone/UI verification.
- Temporary Cloud Run job `outbound-ors-probe-b94e1eda`, execution suffix `85w4t`, repeated generation using the deployed immutable image and the same Secret Manager version. It exited 0; generation took 2.56 seconds and returned the same two in-range distances/ascent values, 7 m start offsets and zero closure gaps. This verifies provider generation in the production image; it does not establish authenticated HTTP or phone behavior.
- Removed the temporary verification job and this rollout's candidate tag. The initial new-revision error/HTTP 5xx check returned no entries.
- Independent source UX QA found no actionable configuration issues and reported `Incomplete` because mobile UI/runtime evidence remains missing. No test suite or device/simulator interaction ran. Provider configuration and remaining limits: [route-planning.md](route-planning.md).

## Bounded Route Generation Reliability — 2026-11-24

- Backend implementation `64db1130` (merged as `b871fbf`) keeps the six-call/25-second/8-second-per-call budgets and ±10% geometry acceptance. It corrects out-of-range provider proposals, stops after three diverse accepted routes, preserves validated partial results on later failures, and distinguishes no-match, provider failure, and caller cancellation. See [route-planning.md](route-planning.md).
- Built the preceding production image's recorded source with only the four reviewed route source files overlaid. Cloud Build `169a841d-ba11-46a4-9672-f2d748d59ac6` produced revision `outbound-api-route-64db1130` and immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:518e021b12d1073a15de768ebd7c59f49143510e503fbffcae2903f2555c90c4`. Candidate `/health` returned 200 and unauthenticated route generation returned 401; the runtime configuration fingerprint matched the preceding revision.
- Bounded production-image provider/module probe `outbound-route-64db1130-probe`, execution suffix `l7d9d`, exited successfully: a 5 km target returned 4,756/5,203/5,146 m loops in 932 ms; a 10 km target returned 10,794/10,704/10,440 m loops in 2,339 ms. All six met ±10%, closed with zero gap, and started within 7 m. This verifies deployed provider/module generation, not an authenticated mobile API response or phone UX.
- Promoted `outbound-api-route-64db1130` to 100% of production traffic; production `/health` returned 200 on the exact image above. Runtime specification and functional annotations matched the baseline.
- No database, schema, seed, reset, or maintenance commands ran. TypeScript compilation and focused offline route-generation checks passed; no full test suite ran. Private release evidence is under `/tmp/outbound-route-reliability-release/`.

## Waypoint Distance Targeting — 2026-11-26

- Backend implementation `eb9c1525` (integrated as `ae3b6be9`) allocates the fixed start–waypoint baseline before shaping a loop and retries an out-of-range shape immediately. Distance, closure, start/waypoint, backtracking, diversity and request-budget gates are unchanged. See [route-planning.md](route-planning.md).
- Overlaid only `src/routePlanning/openRouteService.ts` onto the retained source of production image `sha256:518e021b12d1073a15de768ebd7c59f49143510e503fbffcae2903f2555c90c4`; unrelated undeployed source was excluded. Cloud Build `9e1320b4-a820-4ce3-aa59-a4299aab7c7f` produced immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:faba51bcfd813ca761237cc3c026992c7827b16a49d00f77356e2f6c934dff1d`.
- Revision `outbound-api-waypoint-eb9c1525` serves 100% of production traffic. Candidate and production `/health` returned 200; a valid unauthenticated candidate generation request returned 401. Runtime specification and functional annotations matched the baseline. No database, schema, seed, reset or maintenance commands ran.
- Provider-only execution `outbound-waypoint-probe-eb9c1525-zmlk6` used the exact deployed image and existing ORS secret binding. A synthetic 5 km request with a waypoint returned three loops of 4,954, 4,637 and 4,767 m; all met ±10%, closure and waypoint validation. This establishes bounded deployed-module evidence, not authenticated mobile behavior or universal waypoint feasibility. The temporary probe job and candidate tag were removed.
- Backend compilation, signed iOS compilation and design-system checks passed; the app was installed on Bruce main from clean revision `0cb96a1d` (integrated as `ad43c9cf`). Launch was blocked because the phone was locked. Independent source UX QA reported `Incomplete` with no actionable source findings; map framing, placement accuracy, themes, large text, VoiceOver and interaction remain unverified on device. No test suite or simulator runtime checks ran. Private release evidence is under `/tmp/outbound-waypoint-reliability-release/`.

### Invitation Universal Links correction — 2026-11-28

- Production revision `outbound-api-invite-links-df674aac` serves 100% of traffic. Cloud Build `e356555a-af97-4115-b503-c50ec9e88570` built immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:820beb061d5d90944c57b0fbee5054a456ccc3f1fad05ada3b0e153871da7f09` from the preceding named-run revision's source archive with **only** `src/routes/invites.ts` overlaid from `df674aac`. The previous invitation source matched the task base byte-for-byte; all other source files, including deployed route generation, were preserved.
- AASA must pair modern `appIDs` (array) with `components`; the previous live file mixed legacy `appID` with modern `components`. Invitation fallback HTML now includes Safari's Smart App Banner with the canonical invitation argument, platform-appropriate recovery copy, and no forced App Store redirect. Group JSON preview/consume and referral tracking are unchanged.
- The zero-traffic candidate passed health, AASA, iOS-Safari and Android invitation-response checks. Promotion preserved the complete runtime template except image, service scaling/ingress, and all prior traffic tags; the temporary invitation tag was removed. No schema, seed, reset, maintenance execution, or job change ran. The service's build/source annotations point to the new archive for future source overlays.
- The public origin and a bot-agent request return HTTP 200 with the corrected AASA. Apple's association CDN still returned the previous file at completion. CDN/device propagation and installed/uninstalled QR handoff remain unverified; do not equate deployment or HTTP checks with a working device handoff. Apple documents no direct CDN invalidation option; do not delete user app data to force a refresh.
- Backend compilation and exact-diff source QA passed; QA is **Incomplete** for missing browser/device evidence. Private build, source-overlay and configuration proofs are retained at `/tmp/run-together-invite-rollout`.

### Ad-hoc group invitation domain correction — 2026-11-28

- Production `PUBLIC_WEB_BASE_URL` still pointed at `https://run.plainstride.com`; the earlier AASA correction did not change the live-group URL generator. `services/appInvitationLinks.ts` now owns the group-invitation origin `https://plainstride.ai`, independently of that shared web setting. New create/join responses use the associated app host; unrelated web/safety URL contracts and runtime environment remain unchanged.
- Revision `outbound-api-group-invite-d3bd028d` serves 100% of traffic. Cloud Build `660eb7d6-3eaa-4dff-ab5b-8983cba3d385` produced immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:5281265c06b3f319dd6c64d5bb594487f292ad2be3a5df70d79b9cb2caaeabcc` from the preceding invitation-fix archive with only `src/routes/live.ts` and `src/services/appInvitationLinks.ts` overlaid. Every existing overlay's previous bytes matched production; all other deployed files were preserved.
- The zero-traffic candidate passed health/AASA checks and retained HTTP 401 for unauthenticated group creation. The full runtime template, service settings and all original traffic tags were preserved; the temporary group-invitation tag was removed. Build/source annotations reference the new archive. No schema, seed, reset, job or production-group creation ran.
- The compiled backend helper was checked with the old public-web setting and still produced the canonical group URL. iOS projects retained legacy URLs through the same canonical helper for both QR and Share without changing tokens, membership or consent. The actual URL helper plus unchanged UIKit renderer passed a synthetic Vision decode on Mac Catalyst; real phone scanning and OS handoff remain unverified. Source QA found no issues; overall verdict is **Incomplete** for device evidence.
- Signed iOS source `3fde39ae` installed on Bruce main (sequence `3196`); launch was blocked by the locked phone. Private rollout proofs are under `/tmp/group-invite-domain-rollout`; synthetic QR evidence is under `/tmp/qr-domain-verify` and contains no real invitation.

### Adhoc runs use ActivityEvent — 2026-11-28

- Production `outbound-api-adhoc-154c28c0` serves 100% on immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:d5e169399b71145cab8fbe7c84d463fe7903f93c9f02dbc03c5e179abde2b9ed`; Cloud Build `d67630b2-79f8-48a3-a79d-5f83f731657b`. The ten reviewed backend files were overlaid onto the exact repetition-ranking serving archive. Every existing overlay matched its base; all unrelated source, route-generation configuration, runtime identity, secrets, SQL/VPC, limits/scaling and pre-existing traffic tags were preserved. Build/source annotations reference the new archive.
- A dedicated temporary schema job applied the transactional expand phase before candidate promotion and the contract phase after new code served all production traffic. Aggregate before/after proofs preserved personal activities, plans, workout blocks/steps, events and participant results. Contract removed ten parentless ephemeral live rooms and retained nineteen event-backed maps. No full database reset, schema push, training seed or planning-maintenance execution ran. The schema and planning jobs now reference the current image with all other configuration and previous execution records preserved.
- Candidate health, valid unauthenticated event creation (401), removed standalone create/join endpoints (404), canonical invitation fallback and AASA checks passed. Production health returned 200. The temporary candidate tag and schema job were removed after verification. Follow the staged cutover and roll-forward guidance in [run-groups.md](run-groups.md#adhoc-event-schema-cutover); old binaries reference removed transport columns and cannot be blindly restored.
- Local disposable-database migration rehearsal preserved synthetic personal/planned data and event results. Twenty-six bounded manual API checks passed for concurrency, reusable QR links, consent, closure, retry/result preservation, expiry, scheduled late-map opt-in and authorization revocation. Backend compilation and mobile builds passed. No test suite or simulator/emulator ran. Independent UX source review at `79558f9b` found no remaining actionable findings and reports **Incomplete** for missing native visual/interaction evidence. Signed integrated iOS source installed on Bruce main (sequence 3252); automatic launch was blocked by the locked phone. Installation does not establish QR handoff, planned-workout recording/save or multi-device runtime behavior.
- Private rollout proofs are under `/tmp/adhoc-event-rollout`; local acceptance artifacts are under `/tmp/adhoc-event-local`. They contain no production invitation tokens or user-level data.

## Flexible Event Goals Rollout — 2026-11-28

- Production `outbound-api-flex-goals-2ef467b3` serves 100% of traffic on immutable image `us-central1-docker.pkg.dev/outbound-494602/cloud-run-source-deploy/outbound-api@sha256:4edf17f4a9fd2025c15727ba30d3096cc3b0a092da0b6c9ef25d4678953a879d`; Cloud Build `222199f1-38ad-4ee5-aa94-669ecb96a2d8` compiled successfully. Exactly twelve reviewed backend files from `2ef467b3` were overlaid onto the preceding ad-hoc activity revision's exact serving archive (build `d67630b2-79f8-48a3-a79d-5f83f731657b`). Existing task files matched their parent bytes; the complete 265-file uploaded-source manifest preserved every unrelated file.
- The zero-traffic candidate and public endpoint returned health 200. Bounded unauthenticated goal requests admitted 600-minute sessions with `runHike` context through schema validation to the 401 authentication boundary; weekday availability 1441 and an invalid endurance mode returned 400. These checks created no plans and do not establish authenticated plan generation or mobile behavior. No revision error-level/HTTP 5xx entries were observed during rollout.
- Fresh drift checks preceded staging and promotion. Complete runtime configuration, functional annotations, identity, environment/secrets, SQL/VPC, resources/scaling and all original traffic tags were preserved; only the temporary rollout tag was removed. Build/source annotations reference the new archive. Planning maintenance now uses the same immutable image; its remaining specification and prior execution record were preserved apart from Cloud Run's generated nonce label. No schema, seed, reset, user-goal mutation or job execution ran. No test suite ran. Private source/config/smoke evidence: `/tmp/plainstride-flexible-goals-deploy-20261128`.

## Private race catalog storage and schema dependency

For an explicitly authorized fresh installation, follow [fresh additive cloud installation](race-course-catalog.md#fresh-additive-cloud-installation) and use `backend/prisma/maintenance/install-race-catalog.sql`. It refuses an existing catalog and preserves existing table counts. Production received this additive installation on 2026-12-17. Destructive replacement SQL is restricted to separately authorized legacy development/staging resets and is never the production deployment path; do not reset the database or use an ordinary production schema push.

`RACE_CATALOG_STORAGE_BUCKET` binds a dedicated private immutable-object bucket when supplied to the deployment script. Runtime needs read-only object access; acquisition uses a separate operator create/read identity. Enforce uniform bucket-level access and public access prevention before uploads. No implicit media-bucket fallback or signed/raw download URL exists. Do not set the local-only `RACE_CATALOG_LOCAL_OBJECT_DIR` on Cloud Run. Merging this configuration provisions nothing and authorizes no deployment, IAM change, upload or third-party publication.

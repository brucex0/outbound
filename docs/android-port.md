# Android Public-Release Port

Open this when planning or implementing the Android app, changing a cross-platform client contract, or deciding how an Apple-specific capability maps to Android.

## Goal

Ship Plainstride on Google Play with the full product surface available on iOS. Android development proceeds in explicit phases and pauses for owner approval after each phase. A phase is complete only when its deliverables pass the stated verification gate and are committed.

This is not a reduced beta port. Camera recording, live coaching, Social, safety, routes, notifications, health integration, music, voice, and wearable support are release scope. Internal and closed testing may be used to validate builds, but public release waits for the complete scope and release gate.

Mainland China remains a separate market and infrastructure project. The first Android release targets Google Play devices with Google Play services.

## Porting Authority And Fidelity

- The current production iOS app is the authoritative, executable product specification for Android.
- Implement with native Kotlin and Jetpack Compose, but reproduce the iOS information hierarchy, navigation, visible states, interaction model, copy, assets, spacing, typography, color semantics, motion intent, and accessibility behavior. Native implementation is not permission to reinterpret the product.
- Mirror iOS architectural responsibilities with traceable Android counterparts: SwiftUI view to Compose screen/component, observable store to ViewModel/repository, coordinator to coordinator/service, persistence model to Room entity/mapper, and domain engine to pure Kotlin engine.
- Limit platform substitutions to platform boundaries such as Keychain/Keystore, HealthKit/Health Connect, MapKit/Google Maps, AVFoundation/CameraX, and background execution. Document every user-visible or behavioral exception and obtain an explicit product decision for it.
- An Android type with no iOS counterpart must document the Android platform need it owns. An iOS responsibility with no Android counterpart is a parity defect.
- Reuse the existing Plainstride backend and first-party access/refresh sessions.
- Keep recording, local save, offline history, active-session recovery, and immediate coaching policy on-device.
- Keep identity, synchronized activities, planning, companion orchestration, Social, safety sessions, recognition, media, and notification routing on the backend.
- Save completed activities locally before attempting remote sync, health export, or media upload.
- Use semantic identifiers in persistence and APIs; localize only at presentation boundaries.
- Add Android analytics for every ported behavior using the existing allowlisted, privacy-preserving event contract.
- Treat Android background execution and device variation as core product constraints, not late QA concerns.
- Prefer clean current contracts over backward compatibility with pre-release local or backend data.

### Shared Resources And Assets

- Reuse shared resources; never solve parity by copying strings, icons, audio, fixtures, or other assets into Android feature modules.
- `ios/Outbound/Outbound/Localizable.xcstrings` is the canonical localization catalog. Android ownership and generated names come from `shared-resources/localization/android-modules.json`; run `shared-resources/scripts/generate-android-strings` after catalog changes and never hand-edit generated `strings.xml` files.
- Shared artwork originates in `shared-resources/icons/source` and must be registered in `shared-resources/icons/platform-icons.json`; run `shared-resources/scripts/generate-platform-icons` rather than creating platform copies manually.
- Reuse the signed live-coach catalog and audio assets through the existing manifest/cache pipeline. Do not add feature-owned renditions of an existing semantic cue.
- Before adding any resource, search the canonical catalog, shared icon registry, and owning module. Add a resource only when no semantic equivalent exists.

## Screen-Level Parity Workflow

Port one complete iOS journey slice at a time rather than declaring a broad product area complete.

1. Record the exact authoritative iOS root and every dependent view, store, coordinator, service, model, asset, localization key, and analytics event.
2. Inventory every reachable state and transition, including loading, cached, empty, offline, error, disabled, permission, active, paused, resumed, completed, and deep-linked states.
3. Capture deterministic iOS references for the supported themes, locales, text sizes, and device class required by the slice.
4. Map each iOS responsibility to its Android counterpart before implementation. Reuse shared contracts/resources and identify only genuine platform substitutions.
5. Implement the complete vertical slice, including navigation, persistence, recovery, analytics, accessibility, and transient feedback.
6. Capture Android references with the same fixture content and compare hierarchy, dimensions, spacing, typography, colors, icons, scrolling, sheets/dialogs, motion, and interaction results.
7. Keep the slice open until every discrepancy is fixed or recorded here as an explicit owner-approved exception.

Each Android feature directory must maintain an `IOS_PARITY.md` manifest containing authoritative files and counterparts, states and transitions, shared resources, analytics and accessibility coverage, reference scenarios, current status, and approved exceptions.

“Implemented” or “ported” means that manifest is complete and its evidence passes. A similarly named screen or connected endpoint is not sufficient.

## iOS Baseline And Later Parity Catch-Up

`android/ios-baseline.toml` records the immutable repository commit used as the iOS and shared-backend baseline for this Android port. The initial baseline is `cc5d3011755e35aa89263c78cb6f830e3ed09ea9`.

Do not advance this marker while any changed iOS surface remains unaudited. Audit changes continuously at the end of every completed journey slice instead of postponing catch-up until Phase 9.

At the end of every journey slice, compare the baseline to the then-current integration commit:

```sh
git diff --name-status cc5d3011755e35aa89263c78cb6f830e3ed09ea9..<integration-commit> -- ios backend contracts Package.swift Tests docs
git log --reverse --oneline cc5d3011755e35aa89263c78cb6f830e3ed09ea9..<integration-commit> -- ios backend contracts Package.swift Tests docs
```

Review each result as one of:

- Android parity work required;
- shared backend or contract work already consumed by Android;
- iOS-only platform behavior with an Android equivalent required;
- documentation or tooling with no product parity impact.

Complete and commit the resulting catch-up work before moving the marker to the audited integration commit. A baseline update must never be bundled with unreviewed iOS changes, and a broad phase may not hide unresolved screen-level parity defects.

## Release Parity Contract

### Navigation Ownership

- Preserve each primary tab's real local history and scroll position. Today workout/plan setup, Group creation/composition, pickers, and confirmations remain explicitly owned flows.
- Entity pages are independently routable by stable IDs. Completed activities, Social posts, contacts/profiles, Groups, events, invitations, community/imported routes, and live sharing open directly on the app navigation stack.
- Never insert or render an anchor tab/list (Social, History, Connections, or route library) merely to host another destination. Preserve only the actual originating screen underneath it. Toolbar Back and system Back return to that same caller.
- Notifications, links, and in-app taps use the same canonical destination. Resolve opaque invite links into their target by replacing the resolver entry, without creating a Social entry.
- Destination arguments carry IDs and bounded source/mode values, not shared mutable selection objects. A restored destination loads its own data and presents loading, unavailable, and retry states. See `docs/android-navigation.md` for implementation and verification.
- Apply this ownership rule on both platforms when changing navigation; Android's shared destinations are implemented independently of tab presentation.

The following table is the release checklist. A row may use an Android-native replacement, but it may not be omitted without an explicit product decision recorded in this document.

| Product area | iOS source of truth | Android implementation | Release requirement |
| --- | --- | --- | --- |
| Identity and sessions | Apple sign-in, `AuthStore`, `SessionCoordinator`, Keychain | Credential Manager Google sign-in, Plainstride Google exchange, encrypted Keystore-backed session store | Sign-in, refresh rotation, logout, reauthentication, deletion, and deliberate Apple/Google account linking |
| App shell | SwiftUI `Social · Today · Me` shell | Compose navigation with equivalent selected-tab and active-session behavior | All entry points and deep links preserve destination and session state |
| Onboarding | Runner intake, understanding, calibration, first plan, optional health and cycle setup | Compose flow backed by the same personalization and planning contracts | Fresh, interrupted, resumed, completed, and debug/review states |
| Today and plans | Cached plan state, readiness, weather, workout customization | Room-backed cache, Android weather provider, shared backend contracts | Useful offline state and exact launch of the displayed workout |
| Recording | `ActivityRecorder`, `SessionCoordinator`, journal, camera/map HUD | Foreground location service, durable session journal, Compose HUD, Maps, CameraX | Run, walk, cycle, hike, and swim/manual behavior supported where applicable; process-death recovery and pause segments preserved. Recording and follower maps share route rendering and an articulated runner marker animated at the iOS stride cadence. |
| Camera and photos | AVFoundation capture, photo metadata and serialized persistence | CameraX capture with serialized local media persistence | Capture cannot interrupt location recording or allow Finish while a required write is pending |
| Local activities | `LocalActivityStore`, `ActivityStore` | Room database plus private app media storage and sync coordinator | Offline create/read/update/delete, pagination, tombstones, routes, photos, and idempotent convergence |
| Activity detail | Maps, elevation, splits, metadata, edit/export/share | Compose detail, Google Maps, Android share and document APIs | Equivalent metrics, segmentation, editing, GPX/GeoJSON, share card, and source attribution |
| Progress and gear | `ProgressStatsEngine`, `ProgressView`, `GearStore` | Pure Kotlin engines and Room repositories | Shared fixtures produce equivalent weekly totals, records, predictions, momentum, and mileage |
| Live coaching | Moment director, session planner, signed audio packs, planned cache, stream/fixed recorded-audio fallback | Pure Kotlin policy and scheduler, AudioTrack, verified recorded-audio packs, private planned-audio cache | AI coaching moments and workout instructions are running-only on both platforms; all sports retain local time, distance, split, and pace announcements. The backend rejects non-running AI sessions. Selected running workouts prepare coaching after a 400 ms debounce; account/request-matched unexpired preparations attach at start, with deduplicated generation and bounded ready-plan refresh during recording. Adoption preserves completed instruction/milestone state and prewarms the new plan. AI provider routing, deadlines, retries, and qualification remain backend-owned (`docs/ai-reliability.md`). Preserve matching locale/units, priorities, 1.5-second fallback, interruptions, and session access; do not substitute system TTS |
| Assistant and voice | Companion API, local fallback, speech recognition, App Intents | Companion API, Android speech APIs, App Actions/shortcuts where supported | Text and tap-to-talk assistant, activity preparation, live-session voice commands, and privacy boundaries |
| Social and Groups | Connections, feed, Groups, invitations, events, Cheers, and shared activity detail | Compose surfaces against the unified Social Group API | Cross-platform interaction, privacy visibility, pagination, reporting, blocking, notification routing, and map-first activity details that load the complete photo gallery after opening while preserving the two-photo feed payload |
| Recognition | Local presentation plus server reconciliation | Room cache plus the same recognition APIs | Idempotent awards and identical share-eligibility behavior |
| Routes | Community routes, bookmarks, publication, deterministic route guidance | Google Maps rendering and a fixture-equivalent Kotlin guidance engine | Direction, acquisition, deviation/rejoin, wrong-way, arrival, privacy trimming, offline cache, and export |
| Safety | Trusted contacts, private live links, location updates, group-map sharing | Android contacts/share UI and foreground-safe live updates | Arming, delivery/share fallback, stale/unavailable states, explicit stop, and cleanup. Private cheer-on live-share publishes each distinct location snapshot no more often than once per second, driven by the native location update rate; REST checkpoints remain at 60-second intervals. |
| Notifications | APNs/Firebase-backed coordinator and inbox | FCM registration, notification channels, runtime permission, deep links, inbox | Provider-neutral backend registration and equivalent preference/routing semantics |
| Health | HealthKit import/write and normalized sources | Health Connect import/write | Permission education, deduplication, supported workout mapping, route/HR metadata, and local-save-first export |
| Music | Apple Music and Spotify product behavior | Spotify plus Android-supported local/media-session integrations; Apple Music only if its Android SDK/API satisfies the same contract | Durable provider choice, playback state, audio focus, coaching ducking, disconnect and reauthorization behavior |
| Wearables | Apple Watch direction and normalized activity data | Wear OS companion plus Health Services; Health Connect for other-device imports | Start/pause/resume/finish, live metrics/HR, reconnection, and phone/watch session ownership |
| Weather | WeatherKit reduced-accuracy snapshot | Replaceable `core:weather` adapter using coarse Fused Location and the authenticated backend MET Norway proxy | Same 30-minute account/locale cache, two-decimal coordinate boundary, attribution, stale fallback, failure handling, and non-blocking guidance |
| Themes | Nine adaptive themes | Compose Material color schemes generated from the same semantic palette | Light/dark, contrast, reactive changes, and persisted account preference |
| Localization | English, Spanish, Simplified Chinese string catalogs | Android resources with locale-aware formatting and speech locale mapping | Complete visible, accessibility, permission education, sharing, notification, and spoken surfaces |
| Analytics and feedback | Typed allowlisted Firebase events and redacted diagnostics | Shared event names/properties with Android platform value and the same sanitizer policy | No coordinates, identifiers, health details, free text, exact timestamps, or credentials |
| Accessibility | SwiftUI accessibility labels/actions and Dynamic Type | TalkBack, font scaling, semantic traversal, switch access, reduced motion, and touch targets | Manual release matrix passes in all supported locales |

## Android Project Shape

Start with one Gradle project under `android/`. Use modules for stable technical boundaries and keep early feature packages inside `app` until build time or ownership justifies extracting them.

```text
android/
  app/
  core/designsystem/
  core/model/
  core/network/
  core/database/
  core/auth/
  core/analytics/
  core/location/
  core/media/
  core/testing/
  feature/auth/
  feature/onboarding/
  feature/today/
  feature/recording/
  feature/activities/
  feature/progress/
  feature/companion/
  feature/social/
  feature/routes/
  feature/settings/
  wear/
```

Baseline technologies:

- Kotlin, Gradle Kotlin DSL, version catalogs, and Jetpack Compose
- Coroutines and `Flow` for asynchronous and observable state
- Room for activities, route points, photos, session journal, caches, and sync work
- DataStore for small device and account preference snapshots
- WorkManager for constrained, retryable sync and media work
- Credential Manager and Google identity for provider authentication
- Android Keystore-backed encrypted storage for refresh-session material
- Hilt for dependency injection
- Retrofit/OkHttp with Kotlin serialization, unless Phase 1 validates a simpler equivalent
- Google Maps and Fused Location Provider for the first Google Play release
- CameraX for camera preview and still capture
- Media3 plus low-level audio playback only where streaming PCM requires it
- Firebase Analytics, Crashlytics, and Messaging behind Plainstride-owned interfaces
- Health Connect on supported Android versions
- Health Services and Compose for Wear OS

Exact versions are selected and locked in Phase 1 after checking current stable Android and Play requirements.

## Shared Contract Strategy

The backend remains the contract authority. Avoid maintaining independent Swift and Kotlin interpretations of undocumented payloads.

1. Add a versioned OpenAPI artifact derived from route validators or maintained beside them.
2. Keep canonical request/response examples under `contracts/<domain>/<version>/`.
3. Cover identity, preferences, activities, media, planning, personalization, companion, coaching, recognition, Social, Groups, routes, safety, notifications, feedback, and health-source metadata.
4. Store semantic values, meters, seconds, UTC instants, and explicit nullable fields in contracts.
5. Return stable machine error codes; clients own localized error presentation.
6. Add fixture suites for deterministic algorithms that must agree across Swift and Kotlin:
   - activity save eligibility;
   - route segmentation and simplification;
   - elevation gain;
   - goals and progress;
   - pace and unit formatting inputs;
   - training-plan fallback selection;
   - coaching moment detection and cooldowns;
   - route guidance states;
   - recognition claims.
7. Contract changes are complete only when the backend, iOS decoder, Android decoder, examples, and relevant documentation agree.

## Optional Post-Save Stretch Parity

Android enters its in-memory stretch state only after durable save success and after existing save side effects run once. Canonical ActivityKind eligibility includes Run, Bike, Hike, and Swim and excludes Walk; lifecycle stop pauses and process death loses only stretch progress.

## Phase Plan

### Phase 0 — Scope And Contracts

Deliverables:

- This public-release parity contract and platform mapping.
- Android project boundaries and ownership rules.
- Shared-contract and deterministic-fixture strategy.
- Phase gates and release definition of done.
- Explicit record that no current feature is silently deferred beyond public release.

Verification:

- Every current top-level iOS product area is represented in the parity table.
- Every Apple-only dependency has an Android replacement or an explicit product decision point.
- Documentation index routes Android work here.

### Phase 1 — Project Foundation

Deliverables:

- Gradle project, application and Wear OS placeholders, build variants, dependency injection, navigation, design system, localization foundation, logging, analytics sanitizer, and CI build commands.
- Core model, network, database, secure-session, clock, locale, and feature-flag interfaces.
- English, Spanish, and Simplified Chinese resource structure from the first user-facing string.
- Debug environment configuration that cannot be enabled in release builds.

Gate:

- Debug and release variants compile.
- Lint and static checks pass.
- A process-recreated sample state survives without credential or private-data logging.

### Phase 2 — Backend Contracts And Identity

Deliverables:

- OpenAPI and canonical fixtures for the initial vertical slice.
- Backend Google credential verification and Plainstride session issuance.
- Android Credential Manager sign-in, secure refresh rotation, logout, reauthentication, deletion, and account-linking UX.
- Auth analytics and localized errors.

Gate:

- A new Google user and an explicitly linked existing Apple user both reach the same stable internal account on Android and iOS.
- Rotation races, stale access tokens, offline launch, revoked sessions, and deletion behave safely.

### Phase 3 — Shell, Onboarding, Today, And Planning

Deliverables:

- Production navigation shell, onboarding, personalization, calibration, plan creation, Today, readiness, weather, workout detail/customization, Me foundation, and settings/preferences sync.
- Offline caches tagged by locale and account.
- Themes, accessibility, analytics, and all supported translations for these surfaces.

Gate:

- A new user can complete onboarding and launch the exact displayed workout online or from a valid offline cache.

### Phase 4 — Recording, Camera, And Recovery

Deliverables:

- Foreground recording service, map/camera modes, countdown, goals, structured workouts, GPS filtering, elevation, pause segments, live metrics, photo capture, active-session journal, finish reflection, discard confirmation, and local save. Today More and standalone setup share Pause at goal for explicit Distance/Time/Calories (including indoor), off by default; live overrides remain session-only. Goal editors retain target editing and the goal card passively indicates enabled pause. Motion auto-pause is internal, with per-sport defaults and indoor/simulation exclusions; obsolete customization is ignored on fresh starts and recovery. See `activity-launch-live-ux.md`. Launch state carries the optional `With dog` companion context through the journal, saved activities, and upload/restore; see `docs/dog-companion-activities.md`.
- Notification-channel and permission flows needed for recording.
- Battery, thermal, storage, lifecycle, and process-death handling.

Gate:

- Real-device long sessions survive screen lock, background restrictions, camera use, Bluetooth changes, and process recreation without lost distance, teleport lines, duplicate saves, or corrupt media.

### Phase 5 — Activity Sync, Detail, Progress, And Health

Deliverables:

- Full local activity database, media files, pagination, two-way synchronization, tombstones, photo transfer, edit/delete, manual sessions, share cards, GPX/GeoJSON, activity detail, splits, elevation, progress, gear, PRs, predictions, and Health Connect import/export.
- Cross-platform deterministic fixtures for core calculations.

Gate:

- Offline changes converge idempotently across Android, backend, and iOS.
- Swift and Kotlin engines produce equivalent semantic results for canonical fixtures.

### Phase 6 — Live Coaching, Assistant, Voice, And Music

Deliverables:

- Catalog and preference selection, coaching session planning, signed fixed packs, planned-audio cache, streaming and fixed recorded-audio playback, moment policy and progress scheduler, audio focus, ducking, interruptions, Bluetooth routing, companion chat, local fallbacks, speech recognition, live voice commands, app shortcuts, Spotify, and supported Android music integration.

Gate:

- Coaching and commands work during locked-screen recording with intermittent networking, music playback, wired/Bluetooth output, calls, and audio-focus changes in every supported language.

### Phase 7 — Social, Recognition, Routes, Safety, And Notifications

Deliverables:

- Feed, profiles, connections, Groups, events, invitations, Cheers, recognition, community routes, bookmarks, publishing, route guidance, trusted contacts, private live sharing, group live maps, inbox, FCM, deep links, reporting, and blocking.
- Equivalent visibility, route privacy, health/plan exclusion, and analytics safeguards.

Gate:

- Android and iOS accounts can complete every cross-platform interaction and receive correctly routed notifications without exposing private training or health causes.

### Phase 8 — Wear OS And Platform Integration

Deliverables:

- Wear OS start/pause/resume/finish, live metrics and heart rate, workout ownership, disconnection recovery, Health Services recording, phone synchronization, complications/tiles where product-approved, and activity-source deduplication.
- Final Android shortcuts, widgets, share targets, and platform polish.

Gate:

- Phone-only, watch-only, and phone-plus-watch sessions have one canonical recording owner. Phone-first Watch controls retain the phone UUID/owner; Watch-first phone presentation mirrors the Watch without opening phone GPS. Live compatible provisional starts within 30 seconds converge to the phone owner; finished/distinct recoveries never auto-merge or delete activities.
- Watch finishes retain per-session Data Items and local completed envelopes/tracks for retry, independent of the latest active-session state. Phone recovery binds the first signed-in account, serializes exact-ID persistence, retains terminal decisions, and holds likely distinct duplicates for explicit Skip / Import Anyway in Me Recent Activities or History. Existing saved activities are untouched.
- Watch saved HR uses Health Services session statistics with a deduplicated sample-average fallback; elevation uses the shared sanitized track calculator. Real paired-device timing, sensors and reconnect delivery require hardware verification.

### Phase 9 — Public Release

Deliverables:

- Supported-device/OS matrix, performance and battery budgets, Play policy audit, Data safety form inputs, privacy disclosures, content rating, store assets, native-speaker review, accessibility audit, security review, staged rollout controls, operational dashboards, and rollback/kill-switch runbook.
- Closed-track evidence is used for release validation, not as a reduced product destination.

Gate:

- All parity rows are complete or explicitly removed from both platforms by an owner decision.
- Release build passes compilation, lint, contract, integration, migration, device, localization, accessibility, privacy, security, battery, and recovery checks.
- Backend capacity, alerting, provider configuration, notification delivery, media storage, and account deletion are production-ready.

## Cross-Cutting Acceptance Matrix

Every feature phase must cover:

- signed-in, signed-out, expired-session, and account-switch states;
- first use, denied permission, permanently denied permission, revoked permission, and unavailable hardware/service;
- online, offline, slow, interrupted, retry, duplicate request, and stale-cache states;
- foreground, background, locked screen, process recreation, low memory, and low storage where relevant;
- light/dark and all Plainstride themes;
- English, Spanish, and Simplified Chinese, including TalkBack and spoken output;
- metric/imperial distance and Celsius/Fahrenheit combinations;
- analytics success/failure coverage without sensitive properties;
- account deletion and local/private-data cleanup;
- iOS/Android interoperability for shared backend state.

## Release Definition Of Done

Android is ready for public release only when:

- every parity row is implemented and verified or an explicit owner decision changes the product contract;
- local recording and save do not depend on backend availability;
- active sessions recover safely from normal Android lifecycle and process-loss scenarios;
- synchronized writes are idempotent and cross-device state converges;
- permissions are requested in context with useful denied-state behavior;
- all user-facing and accessibility text is localized in the three supported languages;
- analytics and diagnostics pass the existing privacy allowlist;
- account export/deletion, notification controls, and health permissions meet platform and product requirements;
- release builds contain no debug identities, development endpoints, verbose private logs, or test credentials;
- Play production rollout has monitoring, feature kill switches, and a documented rollback path.

## Phase Change Discipline

- Work on one approved phase at a time.
- At the end of each phase, run its documented checks without running unrelated test suites unless explicitly requested.
- Update this document when implementation reveals a changed boundary or release requirement.
- Commit only phase-owned files and leave unrelated worktree changes untouched.
- Report completed deliverables, verification evidence, known risks, and the next phase scope, then wait for owner confirmation.

## Account Configuration Sync

- Stretch selections/customizations and per-sport manual targets use the shared revisioned configuration API and account-scoped durable outbox. See `account-preferences.md` for the canonical contract, current-storage reset policy, rollout and remaining device acceptance.
- Targets are saved after recording enters active state; Today restores per-sport targets and the shared three-start learned goal mode. Planned/curated/race launches and canceled setup do not replace manual defaults.

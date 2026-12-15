# Device And App Integration Plan

Open this when deciding how Outbound should ingest health, wearable, or third-party fitness-app data.

For the Apple Workout coexistence and standalone Watch running implementation, see `docs/apple-watch-running-parity.md`.

## Devices & Accounts (iOS and Android)

- iOS and Android use a fixed native watch icon in toolbar tint for zero, one or multiple connected providers, without a plus badge. Provider-specific icons remain inside the destination. The toolbar label, tap target, navigation and analytics are unchanged.
- The existing Today, Social, Plan and Me toolbar glyph opens **Devices & Accounts**, grouped into Devices, Accounts, Health and Import a file. Provider focus, Done, Back and contextual page actions remain intact.
- Apple Watch reads pairing/app status only after `WCSession` activation; sleeping reachability does not determine installation. A negative app report shows **Check watch app**. Both setup disclosures explain how to install Plainstride if missing: Watch → My Watch → Apps (if shown) → Available Apps → Install, then open Plainstride on the watch. **Pair with this iPhone** also explains how to pair first. App activation refreshes setup status. Today → Activity Options still owns `watch.startWatchApp`.
- Garmin management remains available while disconnected, loading, paused or awaiting recovery. A connected iOS account shows automatic run sync and the last successful sync when known. Waiting and paused states are plain text, and pending disconnect is shown on the Garmin management row. The summary uses the existing account-scoped status. **Send to Garmin** still requires export capability and no pending disconnect. **Routes** opens the same finder as the Today dock, with an independent running route selection. Selecting a canonical route opens a confirmation naming that route. Send progress and the Garmin Connect result appear on Devices & Accounts. For a route that cannot be sent, the finder explains eligibility and stays open. See [Garmin course export](garmin-integration.md#explicit-iphone-course-and-scheduled-workout-export).
- File imports link directly to the existing activity importer (Strava ZIP/folder, GPX/TCX) and Saved Routes (GPX/GeoJSON). The activity importer owns an isolated store that resets on exit.
- Apple Health requests first-time access. Once reviewed, it shows Health → Summary → profile picture → Apps under Privacy → Plainstride, since repeating authorization cannot reopen reviewed permissions. Unknown status offers a check retry and actionable Health steps. Returning refreshes state; known workout write permission appears as On/Off, and read grants are never inferred. See [Apple’s access instructions](https://support.apple.com/en-us/108779).
- Navigation retains bounded `connections_toolbar` analytics. Health settings uses `health_access_settings` with `authorization_requested|access_checked`; identifiers, files, dates, Health contents and permissions are excluded.
- Isolated DEBUG Simulator fixture: `-OutboundDebugConnections -OutboundDebugConnectionsCount 0|1|2 -OutboundDebugWatchState checking|unavailable|notPaired|appUnavailable|ready|system -OutboundDebugHealthState notRequested|reviewed|unknown`, with Firebase/authentication disabled. `system` bypasses synthetic Watch state. Fixture Health data is empty and never requests system access. `ConnectionsToolbarUITests` checks disconnected/linked visibility, Garmin sync status and route export controls, conditional Watch help, file navigation, focus, large text and Health actions. `-OutboundDebugGarminImportWaiting`, `-OutboundDebugGarminImportPaused` and `-OutboundDebugGarminDisconnectPending` provide waiting, paused and pending-disconnect states. Fixtures cannot establish physical pairing, actual Health permissions or Garmin OAuth.

## Snapshot

Outbound can support external fitness data through three integration paths:

- Apple `HealthKit` on iPhone
- direct watch or sensor integration
- vendor or app cloud APIs with account linking

The existing foundation follows `HealthKit` first, Apple Watch second, and selected third-party OAuth imports after that. Bruce has now chosen **Garmin integration as the next focus**, with Connect IQ companion work deferred; see [Garmin integration direction](garmin-integration.md) for access prerequisites and the proposed activity-import then training-export sequence.

## What "Direct" Usually Means

There are several different levels of integration:

- device writes into Apple Health, and Outbound reads via `HealthKit`
- Outbound talks to a watch app running on Apple Watch during a live workout
- Outbound talks to a sensor or wearable SDK directly on the phone
- Outbound imports from a vendor or fitness app backend after the user signs in

These are not equally available. On iPhone, `HealthKit` is the broadest and most reliable integration surface.

## Recommended Default Strategy

The general foundation order below remains background guidance; the explicit Garmin next-work priority above takes precedence:

1. read from Apple Health
2. write Outbound workouts back to Apple Health
3. add a dedicated Apple Watch companion for live sessions
4. add OAuth-based imports for a few high-value services
5. consider direct BLE or vendor-SDK work only for a clear product need

Why this order:

- lowest user friction
- strongest iOS fit
- broadest ecosystem coverage through one integration
- avoids building separate importer logic for every watch or app too early

## Source Categories

### Apple Health on iPhone

Status:
- strong yes

- Import review opens on new workouts; the heading's type filter changes bulk selection without hiding individual rows. Type defaults persist on this device per account; individual row changes apply only to the current review.
- Every workout has an explicit Skip action. It removes only that candidate from review and the notification inbox, persists on this device per account, and returns to the prior view after the last candidate is skipped. It never deletes Apple Health or saved Plainstride activities. Unchecking a workout and Not Now do not exclude it from future reviews.
- Possible duplicates appear separately and start unchecked. Type filtering never selects or clears an explicit duplicate override; Import Anyway and Skip remain individual decisions.

Best use cases:
- historical workout import
- route, distance, duration, calories
- heart rate and resting heart rate
- VO2 max and cardio-fitness context when available
- sleep or recovery inputs if Outbound later wants readiness signals

Notes:
- data access is permission-based
- not every metric is available for every user
- some samples arrive after a delay depending on source-device sync behavior

Recommended v1 data types:

- workouts
- workout routes
- heart rate
- active energy burned
- distance walking/running
- resting heart rate

Recommended v2 data types:

- heart-rate variability
- respiratory rate
- sleep analysis
- VO2 max
- step count

### Apple Watch

Status:
- dedicated Plainstride watchOS companion is implemented alongside HealthKit-backed imports

Mode 1: HealthKit-backed watch sync
- Apple Watch records through the system or another app
- data lands in Apple Health
- Outbound reads it on iPhone

Mode 2: dedicated Plainstride watch experience
- the `Plainstride Watch` target (`plainstride.outbound.watchkitapp`) starts from either device and uses HealthKit workout mirroring as its live transport
- Apple Watch owns the `HKWorkoutSession`, `HKLiveWorkoutBuilder`, heart-rate stream, and Apple Health save whenever it participates
- iPhone remains the primary camera, guidance, and activity-history experience; Watch also records outdoor GPS routes independently; it receives live BPM, effort/zone, aggregate metrics, lifecycle controls, and the saved HealthKit workout UUID
- a versioned session UUID and sequence-number protocol makes repeated handlers, duplicate messages, stale messages, delayed saves, and recovery idempotent
- if Watch preparation does not complete within six seconds, phone recording starts normally and phone HealthKit write-back remains enabled
- if connectivity drops after start, each device keeps recording independently and reconciles lifecycle and saved-workout ownership when mirroring returns
- Watch lifecycle is authoritative; iPhone remains authoritative for route, camera, coaching, sharing, and the Plainstride review/save-or-discard decision. Discarding the local review never deletes the already-saved Apple Health workout
- the watch recovers an active HealthKit workout after process termination; iPhone installs its mirroring handler during application launch so background delivery is not UI-dependent
- a Watch-first background launch may not receive permission to begin iPhone route collection immediately. The Watch workout continues, the phone begins route collection when the app is permitted to run, and final Watch distance/heart-rate metrics fill an otherwise route-less phone summary without creating a second activity
- the phone reconciles workouts carrying Plainstride session metadata by session UUID; Watch-only workouts can import after Health sync without creating a second activity
- heart-rate zones use one deterministic, non-medical five-zone engine on both devices. It accepts reliable personal max/resting values when supplied and otherwise uses a documented 190 BPM max fallback; gaps are capped so a removed watch does not inflate time in zone

### Popular Fitness Apps

There are two common cases.

Case 1: app syncs to Apple Health
- Outbound can often read the resulting workout or metric through `HealthKit`

Case 2: app has its own API
- Outbound can import with OAuth and vendor-specific mapping

Examples worth evaluating after HealthKit:

- Strava
- Oura
- TrainingPeaks

These are good candidates because they cover social fitness, recovery, and guidance/training use cases.

### Popular Watches And Wearables

General rule:
- many wearables are not practical as true local-direct integrations on iPhone
- the realistic options are Apple Health sync or vendor cloud APIs

Vendor notes:

- Garmin: likely via Garmin Connect APIs or Apple Health sync, not local-direct watch integration
- Fitbit: usually via Fitbit account APIs or Apple Health sync where available
- Oura: best treated as an OAuth/cloud integration
- WHOOP: best treated as an OAuth/cloud integration
- Polar, COROS, Suunto: usually cloud/API or Apple Health sync, not direct local watch access

## Recommended Product Scope

### Phase 1: Health Foundation

Goal:
- make Outbound compatible with the data users already have

Ship:
- Apple Health permission flow
- import of recent workouts and routes
- read heart rate for activity detail and guide context
- write Outbound-recorded workouts back to Apple Health

Current implementation:

- first-time onboarding offers Apple Health after the runner intake and calibration explanation, before the initial plan is created
- when connected, the app reads up to eight weeks of non-Plainstride workouts plus available birthday, biological sex, height, and weight; running history refines the onboarding baseline and profile details are saved to the private training profile
- after connection, app launch and foreground checks rescan the last eight weeks for delayed Watch sync; imported HealthKit UUIDs in activity source metadata prevent duplicates
- running, walking, cycling, hiking, and swimming workouts are supported
- new candidates open a selection-and-confirmation sheet, which is also available from the import icon in Me -> Recent; ordinary candidates are selected by default, users can exclude a whole type or individual workouts, and a brief warning notes that walking workouts may crowd activity history
- distinct Health workouts are flagged for review against the account-owned saved ActivityStore cache when sport agrees, starts are within 120 seconds, elapsed overlap is at least 80%, and moving duration and available positive distance agree within 15%; missing distance requires starts within 30 seconds and duration agreement within 5%. Similarity never merges or deletes records, and multiple matches use a generic warning rather than guessing a title. This is a cache-based warning, not a server-wide duplicate search.
- flagged workouts start unchecked, stay excluded by sport-wide selection, and require explicit Import Anyway. Skip persists locally by account and HealthKit workout ID; closing review, importing other rows, and inbox batch dismissal leave unresolved flagged workouts available. Historical device-wide dismissals still apply to ordinary candidates only. Exact HealthKit IDs and Plainstride session UUIDs retain their existing reconciliation path and active-Watch protections.
- Focused UI regression: `HealthImportDuplicateUITests/testExplicitSkipClearsLastOrdinaryCandidateAndPersistsAfterRelaunch` exercises the real review in the isolated synthetic harness: uncheck/Not Now retains candidates, partial skip preserves the other row, final ordinary Skip dismisses review, the authoritative pending count becomes zero, saved activity remains, and rescanning after relaunch preserves exclusions. This harness does not render Notification Center or exercise real HealthKit authorization/data.
- saving an Outbound-recorded activity also creates a running or cycling workout in Apple Health when write access is authorized
- the workout includes start/end time, duration, distance, estimated active energy when onboarding weight is available, Outbound metadata, and the recorded route when at least two points exist
- local activity persistence completes first; HealthKit failure does not discard the Outbound activity
- route, distance, and active-energy write types are included in the Apple Health authorization request

User value:
- Outbound stops feeling like an isolated tracker
- guide features can use real fitness context

### Phase 2: Better Guidance Inputs

Goal:
- improve readiness and in-run guidance quality

Ship:
- read resting HR, HRV, sleep, and recent training load proxies
- use imported history for suggested actions and comeback logic
- show source attribution on imported activities

User value:
- suggestions feel more personalized and credible

### Phase 3: Apple Watch Depth

Goal:
- support users who want live wearable-driven sessions

Shipped:
- watchOS start/pause/resume/finish plus matching phone controls
- live and final heart-rate metrics, five-zone time accumulation, distance, energy, and elapsed time
- route continuity on iPhone with Watch-primary HealthKit persistence and late-save reconciliation
- watch-first launches that route iPhone into the existing recording experience without creating a second session

User value:
- Outbound can support serious runners without giving up its camera-first phone experience

### Phase 4: Targeted OAuth Integrations

Goal:
- cover the external ecosystems users most care about

Ship candidates:
- Strava import/export
- Oura recovery import
- TrainingPeaks workout-plan import

Selection rule:
- only add an integration when it unlocks a distinct product benefit, not just parity

## Architecture Recommendation

Add a small integration layer rather than mixing vendor logic into recording or guide code.

Suggested modules:

- `Integrations/HealthKit/HealthKitService.swift`
- `Integrations/HealthKit/HealthAuthorizationStore.swift`
- `Integrations/Imports/ImportedWorkout.swift`
- `Integrations/Imports/WorkoutImportCoordinator.swift`
- `Integrations/Vendors/<VendorName>/...` only when needed later

Responsibilities:

- authorization and permission state
- sample queries and writes
- normalization into one Outbound activity model
- deduplication between local and imported workouts
- source attribution for UI and analytics

Keep these boundaries:

- `ActivityRecorder` remains focused on live recording
- guide logic consumes normalized session or history inputs, not raw `HealthKit` samples
- vendor-specific mapping stays isolated from core app flows

## Data Model Guidance

Normalize imported data into a source-aware model.

Important fields:

- source kind: `local`, `healthKit`, `strava`, `oura`, `trainingPeaks`, other vendor
- external source identifier
- workout type
- start and end date
- distance
- duration
- calories
- average and max heart rate
- route availability
- import timestamp
- write-back status

Avoid assuming all sources can provide:

- route geometry
- cadence
- elevation
- splits
- live heart rate

## UX Guidance

Keep the first version simple.

Recommended entry points:

- onboarding card: connect Apple Health
- Me tab: manage connected sources
- Me motivation surface: optional "imported yesterday" or readiness context
- activity detail: show source badge such as `Apple Health` or `Garmin via Health`

Permission copy should explain the user benefit clearly:

- read workouts and heart rate to personalize guidance
- save Outbound workouts back to Apple Health

Do not ask for every health permission at once unless the product needs it immediately.

## Current Repo Constraints

Current repo state:

- `Info.plist` already includes `NSHealthShareUsageDescription` and `NSHealthUpdateUsageDescription`
- `Integrations/HealthKit` contains permission, recent-workout read, and Outbound workout write-back services
- Debug and Release device builds both include the HealthKit entitlement
- `docs/build-test-device.md` notes that Apple provider sign-in/device validation should use a paid Apple Developer team

Device validation still requires signing with the paid team and granting workout, route, distance, and active-energy access in the Apple Health sheet.

## Decision Summary

Apple Health remains the general iPhone integration foundation. For the next Garmin-specific work, follow [Garmin integration direction](garmin-integration.md).

Why:

- covers Apple Watch indirectly
- can absorb data from many apps that sync into Health
- keeps the integration surface native and smaller
- creates a stable base for later watch and OAuth work

If choosing the first three concrete deliverables, choose:

1. Apple Health read permissions plus workout import
2. Apple Health write-back for Outbound-recorded workouts
3. normalized integration layer that can later accept Strava or Oura imports

## iPhone Garmin route selection

Devices & Accounts → Send to Garmin → Routes reuses the Today map finder with an inline Nearby/Saved mode menu. Saved includes private local/imported/generated and account routes regardless of distance, sport, or location permission; cached routes remain usable while the account list refreshes. Generate remains explicit. This entry does not change Today’s selected route or publish local geometry.

Choosing a route opens named consent before any export request. Cancel sends nothing. Community courses use their server ID; eligible generated, imported and public courses send canonical coordinates through Plainstride to Garmin only after Send. Saved keeps its original sport and direction, with an inline reverse action. Oversized tracks use the existing navigation-fidelity gate to fit 10,000 points; unsupported geometry/metadata receives temporary feedback. Attribution remains visible locally and is not included in the inline wire payload.

# Build, Test, Signing, And Device Notes

Open this when validating changes, installing on device, editing signing settings, or debugging simulator/device execution.

Current authorization follows `AGENTS.md`: narrow isolated simulator/emulator inspection and focused regression tests for changed logic are permitted by default; full suites require an explicit user request. This supersedes older permission wording retained in dated verification records below. Hardware-specific paired-Watch validation remains opt-in.

## Signing And Entitlements

- Bundle ID: `plainstride.outbound`.
- Watch background modes: `WKBackgroundModes = [workout-processing]` and `UIBackgroundModes = [location]`. Keep location out of `WKBackgroundModes`; App Store validation rejects it there. Both declarations are needed for workout processing and standalone background route recording.
- Watch app bundle ID: `plainstride.outbound.watchkitapp`; its companion bundle ID is `plainstride.outbound`.
- Development team in the project: Plainstride Labs Inc. (`WT54K7D7VH`).
- Current iOS deployment target in Xcode: `18.0`.
- Version 1 targets iPhone only (`TARGETED_DEVICE_FAMILY = 1`) and supports portrait orientation only. Revisit iPad orientation and multitasking behavior separately if iPad support is added.
- Debug device builds use `ios/Outbound/SupportFiles/OutboundDebug.entitlements`, and Release builds use `ios/Outbound/SupportFiles/Outbound.entitlements`.
- Both configurations include Sign in with Apple, HealthKit, and WeatherKit for the paid Plainstride Labs team.
- The app and `OutboundLiveActivityExtension` share the `group.ai.plainstride.shared` App Group so the Home Screen widget can read the app-published workout suggestion. `OutboundGPXShareExtension` and `OutboundLinkShareExtension` use the same App Group for pending route imports. Keep the capability enabled in the app and all three extension provisioning profiles.
- Use a paid Apple Developer team before validating Apple provider sign-in on device or shipping.
- Do not add `aps-environment`, HealthKit clinical-record access, or HealthKit background delivery unless the matching capability and implementation are required.
- Device installs still require an Apple Development identity and development provisioning profiles for `plainstride.outbound`, `plainstride.outbound.liveactivity`, `plainstride.outbound.share`, `plainstride.outbound.linkshare`, and `plainstride.outbound.watchkitapp`.
- To refresh signing in Xcode: open `ios/Outbound/Outbound.xcodeproj`, go to Xcode Settings > Accounts, select the Apple ID for Plainstride Labs Inc. (`WT54K7D7VH`), use Manage Certificates to create an Apple Development certificate if needed, then select `Outbound`, `OutboundLiveActivityExtension`, `OutboundGPXShareExtension`, `OutboundLinkShareExtension`, and `Plainstride Watch` and keep Automatically manage signing enabled with team `WT54K7D7VH`.
- If Xcode offers to register `Bruce main` or create/download provisioning profiles during the next build, allow it.

If a device build fails because `codesign` cannot access the signing key in the login keychain, run:

```sh
./scripts/fix-codesign-keychain.sh
```

Enter the Mac login password when prompted. The helper unlocks `~/Library/Keychains/login.keychain-db` and grants Apple tooling and `codesign` access to its keys. It does not store or print the password.

## Device IDs

- User device name: `Bruce main`.
- CoreDevice ID: `591E461F-4950-5FBD-A797-4777F1E83532`.
- The device UDID may still appear inside `devicectl` JSON and local hostnames, but the build helper no longer depends on Xcode listing the phone as a direct build destination.
- If launch fails with "profile has not been explicitly trusted by the user", trust the personal development profile on the phone: Settings -> General -> VPN & Device Management -> Developer App -> Trust.

## Read Device Coaching Logs

- Prefer the connected phone's Console stream filtered to process `Outbound`. Read recent history with `log collect --device-udid DEVICE_UDID --last 30m`; Apple's attached-device collector requires administrator access. Never restart an active recording just to attach a console.
- When Console is stalled and administrator access is unavailable, `pymobiledevice3` can read the existing Apple tunnel. Install it in a temporary virtual environment, then use the selected phone's actual UDID:

  ```sh
  python -m pymobiledevice3 syslog live --native --udid DEVICE_UDID \
    --process-name Outbound --insensitive-regex 'coach|cadence|guide|speech|audio'
  ```

- `--native` can temporarily displace Xcode/CoreDevice's tunnel connection; it does not restart the app. Stop this reader before opening another native reader. USB devices can omit `--native`.
- Historical `syslog collect` archives may contain unrelated private device logs. Keep them local, filter to the app's coaching/audio diagnostics, and remove the broad temporary archive after extracting the necessary evidence. Never paste tokens, request bodies, location, or user content into diagnostics or commits.
- Beat diagnostics are in subsystem `com.plainstride`, category `CadencePacer`; session/prewarm errors use `plainstride.outbound`, category `ActivityLifecycle`. See `docs/live-coach-operations.md` for the confirmed prewarm incident and the distinction between playback requests and listening verification.

## Build-Only Checks

Use an appropriate build-only check for compilation; see Focused Verification below for behavior and runtime evidence.

```sh
xcodebuild -quiet -project ios/Outbound/Outbound.xcodeproj -scheme Outbound -destination 'generic/platform=iOS Simulator' build
xcodebuild -quiet -project ios/Outbound/Outbound.xcodeproj -scheme Outbound -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -quiet -project ios/Outbound/Outbound.xcodeproj -scheme 'Plainstride Watch' -destination 'generic/platform=watchOS' CODE_SIGNING_ALLOWED=NO build
```

### Recovering Build Environment Failures

- If backend build reports `sh: tsc: command not found`, the backend dependencies are missing. From the repository root, install the locked dependencies and retry the compile:

  ```sh
  cd backend
  npm ci
  npm run build
  ```

  This is a local dependency-install issue; do not change `package.json` or the lockfile to work around it.
- If Xcode fails package resolution because it cannot write `~/Library/Caches/org.swift.swiftpm/manifests/ManifestLoading/*.dia`, the failure is the host sandbox denying SwiftPM's manifest diagnostic cache writes. Moving DerivedData, cloned packages, and package cache to `/tmp` alone does not redirect this cache. In the restricted shell, forcing `HOME`/`CFFIXED_USER_HOME` to `/tmp` changed the error to `sandbox-exec: sandbox_apply: Operation not permitted`.
- The working recovery was to run the normal `xcodebuild` with host cache/build-service access, while keeping generated build/package data in `/tmp`:

  ```sh
  xcodebuild -quiet \
    -project ios/Outbound/Outbound.xcodeproj \
    -scheme Outbound \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath /tmp/outbound-groups-derived \
    -clonedSourcePackagesDirPath /tmp/outbound-groups-source-packages \
    -packageCachePath /tmp/outbound-package-cache \
    CODE_SIGNING_ALLOWED=NO build
  ```

  If the execution sandbox still denies host cache writes, request the needed elevated execution access instead of repeating cache-path overrides. CoreSimulator connection warnings can appear in this environment; the generic simulator build still completed successfully after package resolution.

The Watch scheme requires the matching watchOS platform component in Xcode. If the host has SDK headers but reports that watchOS is not installed, install the watchOS device platform in Xcode Settings > Components before relying on the scheme build. A compiler-only fallback can type-check the Watch and shared Swift sources against the installed SDK, but it does not validate embedding or signing.

## Xcode 27.1 And iPhone Duo

- Xcode 27.1 uses **Device Hub** at `/Applications/Xcode.app/Contents/Applications/DeviceHub.app`; an older running Simulator interface can retain stale device/runtime lists after an update.
- Confirm setup with `xcodebuild -version`, `xcodebuild -checkFirstLaunchStatus`, `xcrun simctl list runtimes`, and `xcrun simctl list devicetypes` before selecting a Duo destination. First launch may require accepting the Xcode/SDK agreement and installing platform components.
- Use a fresh Duo simulator with local synthetic fixtures for layout checks. Device Hub exposes Closed, Partially Open, Open, and rotation controls. Check state retention across transitions, vertical bars, asymmetric safe areas, sheets, keyboard avoidance, and scrolling; a build alone does not establish readiness.
- `xcrun simctl io SIMULATOR_UUID enumerate` identifies display names. Capture the active outer display with `screenshot --display=primary OUTPUT.png` and inner display with `screenshot --display=primary-1 OUTPUT.png`. An inactive display can capture as black; inspect pixels and actual dimensions before treating a capture as evidence.
- Expected App Store dimensions are outer `1398 × 2034` and inner `2007 × 2853`, or reversed for landscape. Recheck [Apple screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications) before preparing assets. Submitting Duo screenshots triggers an optimized-for-Duo badge, so Debug fixture captures and build success are not sufficient release evidence.
- Manual English checks on 2026-10-17 reached activity setup, Cheer Me On, plan text entry, Progress, group activity detail, and synthetic recording/pause/finish/save/stretch with fold transitions. This was partial coverage: full onboarding, software keyboard avoidance, reliable scroll reachability, all poses/orientations, and two-participant live sharing remain unverified. No Duo readiness claim or store screenshot submission was made.

## Apple Watch Paired-Device Validation

Hardware-specific Watch checks are opt-in; run when Bruce requests paired-device verification.

- In Xcode, select a paired iPhone + Apple Watch destination and run the `Outbound` scheme; confirm `Plainstride Watch.app` is embedded and installs on the watch.
- Grant Health access on Apple Watch, then start once from iPhone and once from Watch. In both directions confirm one session, matching elapsed time, live BPM/effort, and pause/resume/finish from either device.
- During an active workout, move the devices out of range or disable the connection. Confirm both surfaces say recording continues, route recording remains active on iPhone, and controls reconcile after reconnection.
- Terminate and relaunch each app during an active workout. Confirm Watch recovers the HealthKit session and iPhone returns to the same Plainstride activity rather than creating a second record.
- Finish while disconnected, reconnect, and confirm the delayed Apple Health workout UUID attaches to the existing activity. A later Apple Health import scan must not offer that workout again.
- Deny Watch Health authorization or test without a paired/available Watch. After the six-second preparation window, confirm the iPhone begins a normal phone-only workout and performs its usual HealthKit write-back.

After pulling the destructive pre-release Social Groups schema replacement, rebuild local backend data and generated Prisma types before launching the app:

```sh
cd backend
npm run db:rebuild
```

For a non-destructive compile-only backend check, use `npm run db:generate && npm run build`.

## Focused Verification and Test Commands

- For a UI change, inspect the changed screen and critical interaction with isolated synthetic/local data; select a relevant failure case. Use a dedicated simulator/emulator so existing user apps, preferences, journals, permissions, and boot state are preserved. Do not reset or inject fixtures into a user destination. Retain and inspect screenshots/results; capture alone is insufficient.
- Choose a named bounded UI test when useful, or focused regression tests for changed business/state logic. Do not add tests that mirror trivial styling/copy. Broaden only for a concrete risk; share exact-revision evidence with the reviewer to avoid duplicate runs.
- State simulator limits for physical camera/GPS/audio/paired-Watch or other hardware behavior. Physical-device installation policy remains in `AGENTS.md`; these focused checks do not establish hardware verification.
- Keep one task-owned Android emulator or iPhone simulator active at a time across platforms and local worktrees. Yield to an active check; coordinate with its owner rather than shutting down its destination. Preserve user/default devices and their boot state. Shut down task-owned devices after every attempt, including failed and explicitly retained attempts.
- Use `python3 scripts/create-qa-simulator.py NAME DEVICE_TYPE [RUNTIME]` when a repository runner needs to create a temporary iOS simulator. The helper counts all devices in the default CoreSimulator inventory, including shut-down devices, unavailable devices, and devices for other runtimes. A per-user kernel lock serializes the inventory check and creation across local worktrees. Leave `~/Library/Caches/Outbound/qa-leases/simulator-create.lock` in place. The helper returns the new device ID on success and refuses creation whenever the inventory already contains three or more devices.
- If the limit is reached, wait for the owning runner's cleanup or use `xcrun simctl list devices` to identify a retired task-owned device and remove it by its verified ID with `xcrun simctl delete UDID`. The helper leaves deletion to the runner's own cleanup or the operator. Existing destinations can still be selected where the runner supports them.
- Reuse a task-owned destination only when the next check permits its existing app/data state. A separate failure investigation needs a fresh session and isolated destination; do not reset or rerun the failed original. Keep one original unresolved failure device per case, with its result bundle, logs and screenshots; avoid accumulating duplicate failed devices. After resolution and evidence review, retire only that task's resolved devices while retaining evidence. Never delete devices based only on a name match.
- Docs/config-only changes need no app build or runtime check. Full suites remain opt-in by explicit user request.

For a focused unit case/type, replace the example identifier with the affected test (filtering still compiles the target):

```sh
xcodebuild -quiet -project ios/Outbound/Outbound.xcodeproj -scheme Outbound \
  -destination 'platform=iOS Simulator,id=DEDICATED_SIMULATOR_UUID' \
  -parallel-testing-enabled NO -only-testing:OutboundTests/CHANGED_TEST_TYPE \
  OUTBOUND_APP_TEST_MODE=NO test
```

Apple Health possible-duplicate review uses `-only-testing:OutboundTests/HealthKitStoreTests` for matching, explicit skip/account scope, different-UUID Watch review/override and exact identity recovery. `-only-testing:OutboundTests/WatchSessionIdentityTests` covers Watch-first UUID adoption, phone-first identity preservation, stale/unrelated-message ordering, initial Watch handshake policy, back-to-back Watch starts after review clearing, retained-recorder rebinding, and late-save isolation. Its bounded simulator UI checks use scheme `OutboundAppTests` with `-only-testing:OutboundUITests/HealthImportDuplicateUITests`; the opt-in `-OutboundDebugHealthImport` harness injects synthetic Health details through the real store/persistence path. Run it only on a dedicated simulator. The duplicate fixture reproduces different Watch/phone UUIDs, a 10-second start offset, 3,206 m/1,709 moving seconds on Watch versus 3,020 m/1,458 moving seconds on phone, and a shared end time. It does not contact real HealthKit, test sensor/Watch delivery, or modify production activities.

The following broad target/package/app-suite commands require an explicit user request:

```sh
xcodebuild -quiet -project ios/Outbound/Outbound.xcodeproj -scheme Outbound -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' -parallel-testing-enabled NO -only-testing:OutboundTests OUTBOUND_APP_TEST_MODE=NO test
./scripts/run-app-tests.sh 'id=SIMULATOR_UUID'
swift test
```

### Focused delayed feedback diagnostics

- Run `-only-testing:OutboundTests/FeedbackDiagnosticHistoryTests` with the focused `Outbound` command above for real writer recreation, 8-hour upgrade/boundary expiry, capacity/corruption/account purge, automatic attachment, privacy scrubbing, and whole-line/UTF-16 attachment limits.
- On a dedicated simulator, use scheme `OutboundAppTests` with `-only-testing:OutboundUITests/FeedbackHistoryUITests/testAutomaticEightHourHistoryAcrossProcessRelaunch`. The Debug simulator-only harness seeds seven-hour-old and nine-hour-old enum events through the real writer, drains it, terminates/relaunches the process, then submits the real Feedback form to a loopback fixture. It verifies automatic logs contain the seven-hour events and exclude the nine-hour event even with optional app/device details turned off. It retains the disclosure screenshot and synthetic attachment in the result bundle. No production feedback is submitted.
- Simulator results do not verify Data Protection before/after device unlock, exact suspension/termination timing, or persistence through iOS cache eviction. History is best effort; it does not replay workout data or recover an unsaved run.

### Focused Route-Planner Presentation Regression

Use when route-planner presentation is affected; select a relevant case with `OUTBOUND_UI_ONLY_TESTING` rather than running every runtime/case by default:

```sh
./scripts/run-route-planner-ui-test.sh /tmp/outbound-route-planner-ios27
OUTBOUND_UI_SIMULATOR_RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-26-5 \
  ./scripts/run-route-planner-ui-test.sh /tmp/outbound-route-planner-ios26
```

The runner executes only `LoopPlannerPresentationUITests` through the `RoutePlannerUI` scheme on a dedicated iPhone simulator with a synthetic GPS start. It serves delayed synthetic loop geometry over loopback HTTP through the normal app networking path. The opt-in DEBUG simulator refresh probe changes the normal Today prescription, theme and discovery store while the native menu, input sheet and details are open. It checks Close/reopen, Use/Back and retention of an explicit 47-minute Run; a bounded screenshot predicate requires painted blue and orange route strokes outside the numbered-pin strip before details open. This waits for MapKit rendering rather than treating accessible cards as proof of geometry; retained screenshots must also be inspected. This fixture does not establish ORS availability, real device behavior, continuous frame stability, place-search/entrance accuracy or the full accessibility/layout matrix.

`OUTBOUND_UI_ONLY_TESTING` selects one focused XCTest identifier. The stability cases explicitly open the distance editor, leave its draft untouched, and trigger real CoreLocation/MapKit responses while it remains open; the natural-opening case permits location during map entry. Automatic-flow coverage checks direct map entry, the balanced 5 km default, distance Done, 10 km retention across My location/address selection without an entrance gate, stale-result disabling, preference Done, and the secondary saved/import entry. `LoopPlanningSessionTests` provides focused command checks for nearby GPS reuse versus exact addresses, start-snap revalidation, pending GPS/pin changes, 429 stale-result rejection, and cancellation of unapplied saved-route drafts, and delayed same-text search publications; run only that type with the Outbound scheme when its business/state logic is affected. All unrelated discovery tips are disabled so their modal popovers cannot intercept the toolbar tap. Each case must reach the planner before it provides any planner evidence.

After installing a signed Debug build, pass `-OutboundDebugMapFirstRouteFinder` as an app launch argument to preview the layout for that process on Bruce main. If the phone is locked during installation, build the Debug app with `OTHER_SWIFT_FLAGS='$(inherited) -D OUTBOUND_MAP_FIRST_PHONE_PREVIEW'` as an `xcodebuild` setting to make the preview available when the installed app is opened manually. Both previews use the normal account and backend and retain catalog checks. Release builds use the authenticated capability.

For address-search triage, inspect the recorded tap position and visible search feedback. The keyboard can remain visible after a magnifier submission even when real MapKit results arrive; loading/result feedback proves submission, while keyboard disappearance does not. Keep the actual result-selection and generated-request start/distance assertions.

DEBUG builds accept `-OutboundDebugPlannerFrameProbe` on simulator or phone. It adds a native display-link observer, without publishing SwiftUI state or changing authentication, API, GPS, camera or presentation behavior. Safe `ui_stability component=loop_native` logs identify the actual planner's nested input controller (the route library is a separate stable host), count controller/map replacement and missing frames, and measure the sheet's presentation-layer position after its initial transition. Counts intentionally continue if the binding disappears; explicit close/drag/detent changes must be distinguished from unprompted changes. Start-present and park-count fields contain no coordinates or place names. Use the flag alone for a physical-device reproduction with normal account/network data; test seed, reset, deferred-location and API override flags are simulator fixture controls. Inspect a recording alongside counts: one controller and map identity do not establish that map tiles or route strokes painted continuously.

The route runner holds a nonblocking per-user kernel lease across local worktrees/checkouts, refusing a second route runner before provisioning. The lease lives in the user-owned `~/Library/Caches/Outbound/qa-leases/route-planner.lock`, rejects symlinks/foreign owners, and releases automatically after an interrupted runner and its build children exit; leave its lock file in place (deleting it can bypass a live lease). This covers this runner only: coordinate other iOS/Android checks manually under the one-active-device policy. A forced kill or host crash can bypass shell cleanup; use the recorded simulator ID to inspect and shut down only that attempt's device before resuming.

Build and package caches persist under `$(git rev-parse --absolute-git-dir)/outbound-route-planner-ui-cache/`, isolated by checkout so worktrees do not share build products. The primary checkout keeps its cache across runs; a linked worktree keeps it only until `git worktree remove` retires that worktree and its Git metadata. `OUTBOUND_UI_CACHE_ROOT`, `OUTBOUND_UI_DERIVED_DATA`, and `OUTBOUND_UI_PACKAGE_CACHE` override the root or individual paths; keep overrides exclusive to this checkout. App data is isolated in a fresh simulator for every attempt. Use a fresh output directory; an existing `RoutePlanner.xcresult` is rejected before simulator provisioning. The runner reapplies the same synthetic coordinate every five seconds during compilation/testing, keeping CoreLocation timestamps fresh across long builds and repeated app launches. The app's real accuracy/freshness checks remain active; the runner stops and reaps its updater before preserving or removing the simulator. Refresh timestamps are retained in `location-refresh.log`.

Every exit shuts down the dedicated simulator. Success then removes it and retains the result bundle/screenshots; set `OUTBOUND_UI_KEEP_SIMULATOR=YES` to retain the shut-down device for visual acceptance. Failure preserves the shut-down original simulator, `.xcresult` when produced, logs and simulator ID. Cleanup failures are printed, recorded in `cleanup.log`, and make an otherwise successful command fail; inspect the named device before another attempt. Follow the UI failure policy below: open a fresh investigation session and use a separate simulator; do not rerun or modify the failed original run.

### Focused Speed-Warning Regression Tests

When speed-warning business/state logic is affected, run only the relevant detector or recorder/guide pipeline tests on a dedicated simulator:

```sh
xcodebuild -quiet -jobs 2 \
  -project ios/Outbound/Outbound.xcodeproj -scheme Outbound \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' \
  -parallel-testing-enabled NO \
  -only-testing:OutboundTests/SuddenSpeedChangeDetectorTests \
  -only-testing:OutboundTests/SpeedWarningPipelineTests \
  CODE_SIGNING_ALLOWED=NO test
```

Unit mocks conform to the current service contracts; do not exclude test source files. `-only-testing` filters execution but still compiles the entire target. Use `OUTBOUND_APP_TEST_MODE=NO` for unit tests, including onboarding.

The tests advance sensor/session timestamps synchronously and capture audio requests. They cover detector gates, 4→19/6→24/7→24/24→7 km/h recorder ramps at 1×/10×, recent target coaching, busy/stale queues, unavailable/failed playback, and both directions through the actual generated WAV files. Across English/Simplified Chinese and both voices, every iOS fallback must have a matching recording; countdown lookup and rejection of unrelated sentences remain intact. An older cached manifest must not hide bundled warnings. Positive checks use the approved app bundle directly and prepare every cue with AVAudioPlayer. A separate unreviewed fixture verifies approval rejection. These checks do not establish physical audibility or listening QA. The simulation creates and clears a recovery journal inside its dedicated simulator and never saves/syncs an activity.

Check backend cue/locale/display mappings and fallback-plan integrity without network or AI calls:

```sh
cd backend
npm run build
node scripts/verify-live-coach-cues.mjs
```


### Complete App UI Regression Suite

Run the current non-Spanish app UI regression suite only on explicit user request. It creates and removes a dedicated iPhone simulator unless an explicit simulator destination is supplied:

```sh
./scripts/run-app-tests.sh
./scripts/run-app-tests.sh 'id=SIMULATOR_UUID'
./scripts/run-app-tests.sh 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'
./scripts/run-app-tests.sh --prepare-only
```

The runner prepares the generated Prisma client and current backend build, then starts the isolated synthetic PostgreSQL/API fixture on loopback ports 28479–28481. It fails before setup if any port is occupied. It enables Social compilation, boots the selected simulator, maintains a fresh synthetic Bellevue GPS fix, uses a unique result/DerivedData directory, and cleans up its own fixture/GPS processes and created simulator. An explicitly supplied simulator is retained and its initial boot state is restored; the runner clears its injected GPS fix on exit. `--prepare-only` validates prerequisite startup and cleanup without building the app or running tests. Backend preparation compiles code; it does not run a backend suite or contact production data.

Before actual testing, the runner removes only the project's installed UITestRunner so reused destinations load the new test binary; it preserves the Outbound app container. This reset is bounded and a failed installed-runner removal stops the run. `--prepare-only` leaves installed runners alone. Tests default to a three-minute allowance, capped at six minutes; the comprehensive three-mode goal-editor test explicitly gets five minutes without dropping its preset, draft, normalization or shared-toggle checks.

The current scope is 59 UI methods, including four explicit English/Simplified-Chinese light/dark launch states. At Bruce's request, Spanish validation is paused: the two Spanish DirectWorkoutEdit methods are excluded, the launch test does not generate Spanish configurations, and the two unit audio datasets retain only English and Simplified Chinese. Existing Spanish product resources remain unchanged.

Coverage includes the primary shell and navigation, seeded Social connections, requests, groups, notifications, group-run RSVP, Cheers, comments and activity sharing, complete activity history, Settings, recording and post-run lifecycle, a seeded live 10K run, planner presentation/cancellation, and launch performance. Fixtures use local authentication, loopback HTTP and real local persistence; planner location and park/address checks use CoreLocation and MapKit. The suite skips initial onboarding and checks opening/dismissing the reusable plan builder only; use `run-local-e2e.sh` separately for Firebase and server persona coverage. Seeded launches reset recording journals explicitly; recovery relaunches retain them. Live recording fixtures seed once per process so rebuilding the flow after save/discard cannot restart a synthetic session.

Verified 2026-11-01 on a fresh iPhone 17 Pro / iOS 27.0 Simulator: all 31 maintained UI tests passed (36 executions including launch configurations), with zero failures or skips. This includes group recovery, photo editing/export/import/persistence, launch controls, and all six Watch transport fixtures. Physical shake-to-report, camera hardware, and paired-Watch behavior were not exercised.

UI automation failure triage:

- For each failing UI test, open a separate Codex session in the `outbound` project to investigate it. Include the test name, assertion location and expected/actual result, and the `.xcresult` path. Leave the original full-suite run and simulator alone; inspect the result bundle first, then reproduce only the failing case on a separate simulator.
- Use `launchFixtureApp` for seeded app launches so location/permission prompts are handled consistently. Group recovery first settles first-install permissions in a separate launch, then arms its recording fixture. Recovery relaunches remove only the setup/reset flags and preserve the journal.
- Live-location freshness adds `-OutboundUITestLiveLocationSingleFix` to the seeded group fixture. This DEBUG simulator-only flag delivers one measured fix through the recorder's normal location/snapshot pipeline and suppresses physical GPS callbacks, making both the first REST checkpoint and subsequent age-out independent of Simulator GPS. It pins the synthetic event intent at the recording-start boundary, then joins the group after recording starts so Today setup/countdown work cannot replace the intent or age the fresh roster out before assertions; the first older REST checkpoint still merges against that join snapshot.
- On iOS 27, XCTest can return an invalid AX hit point for the custom Start dock. The group-recovery test taps the control's visible center and still requires the real countdown, recording controls, two disk-backed recoveries, and original-session API counts.
- Photo-management tests dismiss the contextual photo tip through launch preferences; the native popover otherwise blocks thumbnail interaction. Keep discovery-tip behavior in its own UI flows.
- Native photo drags need time to lift and settle at the destination. Verify selection before dragging, use a slow drag with a short destination hold, and assert the resulting order before saving or cancelling.
- Metadata tests use native Select All, deletion, and replacement, then wait for the exact value before saving. The shake reporter must not claim first responder from text inputs when selection/keyboard windows change key status.
- Keep temporary diagnostic probes outside the synchronized `OutboundUITests` folder; Xcode automatically includes untracked Swift files there in broad runs.

### On-Demand UI Flows From Terminal

Select only the named flow relevant to the change; simulator runs are authorized by default. Use a dedicated destination. Physical-device flows remain subject to the existing device policy.

```sh
./scripts/run-ui-flow.sh --list
./scripts/run-ui-flow.sh appearance
./scripts/run-ui-flow.sh appearance-palette
OUTBOUND_UI_SIMULATOR_RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-26-5 ./scripts/run-ui-flow.sh activity-photos
./scripts/run-ui-flow.sh launch-controls
./scripts/run-ui-flow.sh companion
# Explicit simulator or connected test iPhone (use its Xcode UDID):
./scripts/run-ui-flow.sh appearance 'platform=iOS Simulator,id=SIMULATOR_UUID'
./scripts/run-ui-flow.sh appearance 'platform=iOS,id=DEVICE_UDID'
```

- Each command runs only the named XCTest UI flow. The default creates and removes a dedicated iPhone simulator, preserving existing simulator apps and data.
- `companion` checks the single fox launcher, separate envelope, notification routing and Back, dismissal persistence, recording/sheet suppression, and save-only celebration. It requires a simulator and uses only synthetic fixtures. Policy coverage lives in `OutboundTests/CompanionPresenceStoreTests`; Android uses the isolated navigation-test app's `FoxCompanionAttentionTest` and companion cases in `NavigationInteractionTest`.
- `appearance` opens Settings > Appearance > Theme, selects Indigo in the shared chooser, returns to Settings, and verifies the selection after reopening. `appearance-palette` is an alias for this same focused case; Today no longer has an appearance shortcut or discovery tip.
- Verified 2026-11-06 on an isolated iPhone 17 Pro / iOS 27.0: the single appearance case passed with zero failures/skips. Both retired Today-tip cases waited for a removed accessibility element; the replacement uses the visible center of the Me dock tab to avoid iOS 27’s invalid AX hit point. Results and chooser screenshots: `/tmp/outbound-appearance-regression-verified.xcresult`. Only this focused case was run; the original full-suite simulator was left untouched.
- `activity-photos` runs `SavedActivityPhotoUITests` plus the save-page photo management regression on Simulator. It covers inline camera/import with Save Changes, real Photos album export, metadata/photo persistence after relaunch, saved/new preview, selection, mixed saved/new drag ordering, deletion, and Cancel restoring the original photo draft. The DEBUG simulator-only `-OutboundUITestSeedPhotoDraft` flag seeds two distinct photos through real disk persistence for ordering assertions; only camera hardware is substituted. The runner retains XCTest screenshots/results and disables verbose failure sysdiagnoses, which previously stalled on this host. Select the runtime explicitly with `OUTBOUND_UI_SIMULATOR_RUNTIME`. For iOS 27 permission, keyboard-focus, and drag handling, follow the failure-triage notes above. Physical camera capture still requires device verification.
- Verified 2026-10-30: all five focused photo UI tests passed with zero failures/skips on an isolated iPhone 17 Pro / iOS 26.5. Screenshot review confirmed intact captions, the edit card layout, and mixed photo order after relaunch. The run caught and fixed Form-row drag interception, inherited accessibility identifiers, and thumbnail caption clipping; the title-entry helper now uses native Select All.
- `launch-controls` runs `LaunchControlUITests` plus the existing Start lifecycle test: repeated Voice Guide/Watch/Auto Pause toggles and navigation/relaunch retention; all four manual sports plus Planned; With dog and Indoor/Outdoor; Distance/Time/Calories presets, custom input, Cancel/Done, and Pause at goal; Music/Cheer/Shoes destinations; Curated/Race and overflow Route/Group/Photo destinations. Existing `OutboundUITests.testTodayFreestyleStartOpensRecordingFlowAndCanFinish` covers Start through finish/discard. These are phone UI checks, not physical camera capture, audio playback, GPS, or paired-Watch validation.
- Preference regression tests opt out of the fixture's default preference launch arguments: the UserDefaults argument domain overrides persistent writes and would prevent a real toggle/persistence check. They derive initial values from the UI and use an isolated simulator. The explicit DEBUG simulator-only `-OutboundUITestLaunchControls` flag, paired with seeded data, supplies synthetic 70 kg body context in memory so Calories can be edited without a backend weight save.
- Verified 2026-10-30 on iPhone 17 Pro / iOS 26.5 Simulator: all six focused cases passed (five in the combined run, then the goal-editor case after matching the existing 25-kcal normalization). No cases were skipped. The Planned check caught and now verifies the shell's reusable plan-setup presentation.
- Screenshots and XCTest assertions are retained in `Flow.xcresult`, with the build/test log in the fresh `/tmp/plainstride-ui-flow.*` directory printed by the runner. Open the result bundle in Xcode to inspect failures and screenshots. The command returns nonzero on failure.
- Connected phones require pairing, Developer Mode, an unlocked screen, and valid development signing. Use a dedicated test phone: flows relaunch the app with local test authentication and fixtures, and some scenarios change local app state. They do not test production sign-in.
- The runner controls the app through Apple's XCTest runner; no network command listener is added to the app. Device availability and signing are reported by `xcodebuild`.
- Add a focused test to `UIFlowTests.swift` with stable accessibility identifiers and meaningful visible-state assertions, then register its name in the script's `case` list. Keep fixture setup in launch arguments and retain screenshots at key transitions. Do not map a flow to the entire suite.
- Run one command at a time; runners share `/tmp/plainstride-ui-flow-derived` to reuse build products.

### Watch And Phone-Only Regression Flows

```sh
./scripts/run-watch-flow-tests.sh
# Or an existing iPhone simulator (never a personal device):
./scripts/run-watch-flow-tests.sh 'platform=iOS Simulator,id=SIMULATOR_UUID'
```

- Verified 2026-11-01 in the complete UI suite on an unpaired iOS 27.0 iPhone 17 Pro simulator: all six current fixtures passed with zero failures/skips, including Watch app off and Health-save ownership. Tests require an explicit user request.
- Runs only `WatchWorkoutFlowUITests`: unavailable Watch, preparation timeout, connected phone controls, remote controls/disconnect/reconnect/stale messages, Watch app off with phone Health write-back ownership, Watch save failure, and Watch-first live presentation from an already-visible idle Today screen.
- The bounded `WatchWorkoutFlowUITests/testWatchFirstStartWhileTodayIsVisiblePresentsLiveAndSaves` case starts with an idle recorder and an unrelated cycling prescription, injects an encoded outdoor Watch run identity through the coordinator, and checks open-run attribution, live controls, remote pause/resume, stale-message rejection, and finish/save as running. It does not seed an already-active phone run. This isolates presentation after an accepted identity; physical mirroring/handshake delivery still needs paired-device verification.
- Each flow records a seeded eligible activity, pauses/resumes/finishes, saves through the real review screen, checks exactly one activity with the expected Health ownership/reference, and exits the celebration through Done without starting another recording. The explicit simulator fixture clears its recording recovery journal on launch so failed scenarios cannot contaminate the next case.
- The default creates and removes an isolated iPhone 17 Pro simulator. Results and screenshots remain in the printed `/tmp/plainstride-watch-flows.*` directory. Run one instance at a time because the build cache is shared.
- Uses a DEBUG simulator-only transport behind both seeded-data and explicit scenario flags. Messages pass through the real codec/coordinator; only Watch launch and outgoing transport are replaced. No fixture code is compiled into Release or physical-device builds.
- These checks establish phone lifecycle, message ordering, fallback, Health persistence ownership, and visible save completion under the fixture. They do not establish physical Watch installation, real HealthKit mirroring, sensor/GPS accuracy, Health sync, haptics, or battery life. Keep paired-device validation above as a separate release gate.

### Seeded Live 10K

The focused automated test is `OutboundUITests.testSeededLive10KRunMetricsAndLifecycle`. It runs on a simulator with local UI-test authentication, not a Firebase test account:

```sh
xcodebuild -quiet \
  -project ios/Outbound/Outbound.xcodeproj \
  -scheme OutboundAppTests \
  -destination 'id=SIMULATOR_UUID' \
  -derivedDataPath /tmp/outbound-app-test-derived \
  OUTBOUND_APP_TEST_MODE=YES \
  -parallel-testing-enabled NO \
  -only-testing:OutboundUITests/OutboundUITests/testSeededLive10KRunMetricsAndLifecycle \
  test
```

The fixture opens a 10 km goal in progress at 7.82 km, 45:53 elapsed time, 5:41/km current pace, 61 m elevation gain, 152 bpm heart rate, and a deterministic San Francisco street loop. The completed summary reports a 5:52/km average pace. The test verifies pause, resume, finish, summary metrics, and discard. The seed code and launch trigger are compiled only in Debug; Release builds do not contain them.

To exercise the same lifecycle manually on `Bruce main` while using the Firebase test account already signed into the app:

1. End or discard any real session currently in progress. Install a fresh Debug build without launching it:

   ```sh
   ./scripts/build-install-bruce-main.sh
   ```

2. Unlock the phone, then launch the installed app with the seed flag:

   ```sh
   xcrun devicectl device process launch \
     --terminate-existing \
     --device 591E461F-4950-5FBD-A797-4777F1E83532 \
     plainstride.outbound \
     -- \
     -OutboundUITestLive10K \
     -measurement_unit_system_v1 metric
   ```

   The `--` ends `devicectl` option parsing. Without it, `devicectl` can mistake the app's `-measurement_unit_system_v1` argument for its own `-t` timeout option.

3. If the app is signed out, sign in normally with the test account. On Today, tap **Quick start**. Opening the recording screen activates the seeded live run immediately; no countdown, GPS movement, HealthKit sample, or hour-long wait is required.
4. Confirm the map route and metrics, then use **Pause**, **Resume**, **Pause**, and **Finish**. On the summary, choose **Discard activity** unless the seeded run is intentionally meant to be saved and synchronized to the test account.

Launching the app normally afterward, including with `./scripts/build-install-bruce-main.sh --launch`, omits the seed flag. The flag does not replace or bypass first-party authentication on a physical device.

### Interactive Redmond Run Simulation

Use the DEBUG-only simulator to manually verify evolving map rendering, Route Guidance, and the real live voice-guide pipeline without moving the phone:

```sh
./scripts/build-install-bruce-main.sh --launch --simulated-run
```

Add `--simulator` to run it in an iPhone Simulator. The launch flag preselects the Redmond Harvest route on Today; it does not bypass authentication or start recording automatically.

1. Confirm Voice Guide is enabled, then tap Start and let the normal spoken countdown finish.
2. In the Run Simulation overlay, change the simulated running speed with minus/plus.
3. Use Play to advance continuously. Select 1×, 10×, or 60× to control simulated-time acceleration, or use `+1m` and `+5m` for deterministic jumps.
4. Watch the orange recorded trail, current-position marker, route progress, pace, distance, and guide message update from the same recorder snapshots used by a real outdoor run.
5. Pause/Resume with the normal session controls. When finished, choose Discard activity so the synthetic workout is not saved or synchronized.

Without the launch flag, the same simulator is available in a Debug build from the activity setup's More > Testing > Simulated Harvest Run toggle. Release builds do not compile the simulator or its controls. The supplied GPX contains one return-leg discontinuity (`47.7900`); the fixture corrects it to the matching outbound latitude (`47.6900`). The resulting supplied geometry is approximately 18.1 km, even though the source name describes a half marathon.

### Debug Group Run Simulation

In a simulator Debug build, open activity setup > Group run > Start test group to add three local mock runners. Start a simulated run to move their pins alongside the local run location and try the runner strip, map focus, and stop controls. The fixture bypasses the live group API. It is available only in simulator Debug builds.

For a scheduled Group activity, the same setup also shows **Simulate attendees**. It seeds three nearby runners and one remote runner about 15 km away, linked to the event so the scheduled-attendee management UI is exercised. Start a simulated run, then select the remote runner in the strip to check distant-location focus. This fixture is local-only and bypasses the event live-map API.

Run the automated local server E2E test with one seeded persona. The runner starts the local API and embedded PostgreSQL, resets deterministic seed data, obtains a first-party session from the debug-only endpoint, then verifies authenticated account, activity, and social API state:

```sh
./scripts/run-local-e2e.sh new
./scripts/run-local-e2e.sh active
./scripts/run-local-e2e.sh social
```

API and database ports can be overridden with `OUTBOUND_E2E_API_PORT` and `OUTBOUND_E2E_DATABASE_PORT`. The script refuses occupied ports and prints its temporary log directory on completion. This command tests the real local first-party session boundary; simulator UI tests remain separate.

The Active Runner seed attaches three running photos to `Easy neighborhood run`. Each photo includes a deterministic distance and the matching coordinate from the seeded route so Activity Detail renders its thumbnail at the captured point on the map.

The simulator ID above is the current available `iPhone 17` simulator used for stable UI test runs. If that simulator disappears, rerun `xcodebuild` once to inspect the available destination list and refresh this doc.

## Device Build And Install

For affected iOS changes, follow `AGENTS.md` and install a suitable verified build on connected Bruce main during the work, alongside remaining QA and review. Keep fixture UI tests on an isolated simulator and report installation and launch separately. Android development installs use [the Android runbook](android-build.md#development-phone-install).

Preferred shortcut:

```sh
./scripts/build-install-bruce-main.sh
```

Build/install only a paired physical Watch (without installing or launching the phone app):

```sh
# Auto-select only when exactly one eligible Watch is reachable.
./scripts/build-install-bruce-main.sh --watch --launch
# Select one Watch unambiguously by its hardware UDID.
./scripts/build-install-bruce-main.sh --watch "WATCH_UDID" --launch
# Compile watchOS without device discovery, signing, cache changes or installation.
./scripts/build-install-bruce-main.sh --watch --build-only
```

`--watch [NAME_OR_ID]` accepts an exact name (normalizing whitespace), CoreDevice
identifier or hardware UDID; `WATCH_DEVICE_ID` supplies a default selector.
Discovery requires a paired reachable physical `appleWatch` on `watchOS`, excludes
simulators and connecting devices, and refuses missing or ambiguous matches before
building. Keep the paired phone nearby, Watch unlocked, and Developer Mode enabled.
The companion iPhone app must already be installed; this mode does not update it.
The signed build uses the standalone `Plainstride Watch` scheme, the selected
hardware UDID destination, and Xcode provisioning/device-registration updates.
A missing signing identity or denied developer-account registration still blocks
installation; the script cannot bypass these requirements.

The Watch app signature is verified before caching or installation. Its bundle and
provenance stay under `/tmp/outbound-latest-watch-build/Debug-watchos/`, separate
from the iPhone cache. Executable and executable-named Debug dylib hashes are
checked again before install. `--launch` targets `plainstride.outbound.watchkitapp`;
report installation and launch separately. Watch mode rejects `--simulator`,
`--all-devices`, phone Social/Debug launch flags, and `--build-only --launch`.
It supports device Watch builds only; use the direct Xcode simulator command for
Watch simulator inspection. Default phone and `--all-devices` behavior is unchanged.

Bounded no-hardware regression checks:

```sh
bash -n scripts/build-install-bruce-main.sh
python3 scripts/tests/test-build-install-watch.py
```

Build once and install the same signed app on every available paired iPhone:

```sh
./scripts/build-install-bruce-main.sh --all-devices
./scripts/build-install-bruce-main.sh --all-devices --launch
```

`--all-devices` discovers physical iPhones through CoreDevice before building,
including USB and local-network connections. It skips unpaired, unavailable,
and connecting phones; simulators, iPads, and Apple Watches are not direct install
targets. CoreDevice can omit `reality` for physical phones; discovery accepts that
while excluding simulator markers. `available (paired)` phones with USB or
local-network transport are eligible even before their developer tunnel connects.
Discovery reads the current `properties` JSON fields with legacy-field fallback.
If no eligible phones are found, it exits before building. Device names
and IDs are printed before the build. `CORE_DEVICE_ID` and `TARGET_DEVICE_NAME`
are ignored in this mode. It requires `python3` to read CoreDevice's JSON inventory.

Every target phone must be covered by the development provisioning profiles and
have Developer Mode enabled. Unlock the phones when using `--launch`. The helper
attempts each phone in turn, continues after an install or launch failure, prints
installed/launched totals and failure details, and exits nonzero if any attempted
operation fails. `INSTALL_TIMEOUT` applies separately to each install and device
launch. Phones that disconnect during the build can therefore fail individually.

The existing Social and Debug launch flags also apply to every target phone.
`--all-devices` cannot be combined with `--simulator` or `--build-only`.

Target the first available iPhone simulator instead:

```sh
./scripts/build-install-bruce-main.sh --simulator --launch
```

Set `SIMULATOR_ID` to select a specific simulator. The helper boots it when
needed, installs the app, and launches it without requiring Xcode.

The helper now prints timestamped phase logs and streams `xcodebuild` output, so if it appears slow you can see whether it is still in the build, device-check, install, or launch step.
For install builds, it reports missing local signing inputs and still runs `xcodebuild -allowProvisioningUpdates` so Xcode can refresh certificates and provisioning profiles from the signed-in account.
Before caching or installing, the helper verifies the built app with `codesign --verify --deep --strict` (including nested code). It saves `build-provenance.json` beside the cached app with the source revision and clean/dirty state captured before building, executable and optional `Outbound.debug.dylib` SHA-256 hashes, artifact bundle ID/version/build, and UTC completion time. Each install logs that revision and rechecks both code hashes, refusing installation if another build replaced it. Dirty provenance identifies an uncommitted source snapshot, not a reproducible commit.
Before installing, it saves the installable app at `/tmp/outbound-latest-build/Debug-iphoneos/Outbound.app` or `/tmp/outbound-latest-build/Debug-iphonesimulator/Outbound.app`. It still deletes the full temporary DerivedData directory on exit. Device installation fails after 120 seconds instead of waiting indefinitely; set `INSTALL_TIMEOUT` to change this limit.
If `xcrun devicectl list devices` shows `Bruce main` as `connecting`, the helper stops before installing. Unlock the phone and connect it to the Mac by USB, then rerun once CoreDevice shows it as available. A paired device can still have a stalled local-network tunnel.

To reinstall the most recent existing build without rebuilding:

```sh
./scripts/reinstall-latest-ios.sh --main
./scripts/reinstall-latest-ios.sh --emulator
```

The reinstall helper checks the saved app, active temporary builds, and Xcode's Outbound DerivedData, then selects the newest compatible Debug app. It installs over the existing app to preserve local data. Add `--launch` to open it afterward, `--app /path/to/Outbound.app` to select a specific build, or `--reset` to uninstall first and delete local app data. Set `SIMULATOR_ID` to choose a specific emulator.

If Xcode itself shows stale package errors for dependencies that are no longer in the project, clear only Outbound's local DerivedData entries and reopen the project:

```sh
backup_dir=/tmp/outbound-xcode-derived-backup-$(date +%Y%m%d-%H%M%S)
mkdir -p "$backup_dir"
for dir in ~/Library/Developer/Xcode/DerivedData/Outbound-*; do
  [ -e "$dir" ] || continue
  mv "$dir" "$backup_dir"/
done
```

This project previously hit an Xcode state where stale `Blueprint.xcscmblueprint` package metadata caused indexing and package resolution to hang.

Build without installing:

```sh
./scripts/build-install-bruce-main.sh --build-only
```

This mode disables code signing with `CODE_SIGNING_ALLOWED=NO`, so it is useful for compile validation even when Xcode is not signed into an Apple Developer account. The output app is not installable on a physical device. This mode does **not** update `/tmp/outbound-latest-build` or its provenance: a subsequent manual cache install can install an older app. For a phone fix, run the helper without `--build-only` and retain the successful install output with its revision/hash; compile success alone does not prove the phone received the fix.

Social is disabled by default for beta/App Review builds. To compile the optional Social tab locally:

```sh
./scripts/build-install-bruce-main.sh --build-only --with-social
```

Use `--without-social` to make the default explicit:

```sh
./scripts/build-install-bruce-main.sh --build-only --without-social
```

Build, install, and launch:

```sh
./scripts/build-install-bruce-main.sh --launch
```

To send events from the launched app to Firebase Analytics DebugView with minimal delay:

```sh
./scripts/build-install-bruce-main.sh --launch --analytics-debug
```

Add `--simulator` to use a simulator. `--analytics-debug` requires `--launch` and passes
Firebase's `-FIRDebugEnabled` app argument. Debug mode persists for that development device
until the app is launched once with `-FIRDebugDisabled`, including from an Xcode scheme.
Use Firebase Console → Analytics → DebugView to inspect the events and their parameters.

To launch on `Bruce main` with the Debug test-persona picker connected to the local API's first-party session endpoint:

```sh
./scripts/build-install-bruce-main.sh --launch --with-test-personas
```

For Simulator, add `--simulator`; the helper uses localhost automatically:

```sh
./scripts/build-install-bruce-main.sh --simulator --launch --with-test-personas
```

When `--with-test-personas` is present, the helper reuses or starts the local backend stack, including
embedded PostgreSQL on port `54329` and the API on port `3000`. Persona seeding
remains explicit because it resets deterministic test data. Production startup rejects the debug-persona flag.
If it finds this repository's stale local API without its embedded database,
the helper stops that stale API gracefully and restarts the complete stack. It
does not stop unrelated processes occupying the required ports.

The helper detects the Mac's LAN address from `en0` or `en1` and passes it to
the app. Set `OUTBOUND_LOCAL_HOST` explicitly if the phone must use a different
reachable address. The phone and Mac must be on a network that permits local
device connections.

Underlying commands:

```sh
xcodebuild -allowProvisioningUpdates \
  -project ios/Outbound/Outbound.xcodeproj \
  -scheme Outbound \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/outbound-device-derived \
  -showBuildTimingSummary \
  build

xcrun devicectl device install app \
  --device 591E461F-4950-5FBD-A797-4777F1E83532 \
  --timeout 120 \
  /tmp/outbound-latest-build/Debug-iphoneos/Outbound.app
```

Optional launch, only when the phone is unlocked:

```sh
xcrun devicectl device process launch \
  --device 591E461F-4950-5FBD-A797-4777F1E83532 \
  plainstride.outbound
```

## Focused Group Recording Recovery UI Test

Use only when the named changed flow/risk needs this bounded UI check; choose a narrower case when sufficient:

```sh
./scripts/run-group-recovery-ui-test.sh
# Optional result directory (must not already contain GroupRecovery.xcresult):
./scripts/run-group-recovery-ui-test.sh /tmp/outbound-group-recovery-results
```

The runner selects the newest runtime supporting iPhone 17 Pro, creates and removes a dedicated simulator, and uses an in-process synthetic attendees/live-map server on an available loopback port. The Debug setup flag supplies a group intent and indoor setup only; the test starts and pauses a real recorder, then terminates and relaunches twice without the setup flag. It does not seed the recovery journal, use run simulation, or call production APIs.

Assertions cover the retained event title, exactly one assistant button, five attendee pills, sharing status, and Stop sharing after each restart. The dedicated `testFinishedRecordingRestoresReviewAndAllowsStartAfterDiscard` case starts/finishes a real indoor recording, relaunches twice from its durable awaiting-save journal, requires visible review after workout-snapshot intent reconciliation, then discards/relaunches and starts another real indoor recording. It runs independently of the paused group-panel assertions. The singleton regression also backgrounds/reactivates the paused recording three times, requires one Finish control, and relaunches after discard to reject a stale recovered copy. This does not exercise a second Group-detail start request while the live surface is open. `GroupRecovery.xcresult` keeps restart screenshots. The test asserts exactly one join and at least two reads of the original live-map session after relaunch. No personal activity is saved. The focused `GroupRecoveryUI` scheme excludes unrelated unit-test targets; existing broad UI tests are not run.

Verified on iPhone 17 Pro / iOS 26.5 Simulator: one initial join, two app restarts, two reads of the same live-map session, with all group UI assertions passing. This covers recordings started by the current build; older journals without group context cannot reconstruct it.

Verified 2026-11-01 singleton extension on iPhone 17 Pro / iOS 27.0: one focused UI test passed, zero failures/skips, including three scene reactivations, two recoveries, and idle relaunch after discard.

### Today group selection and per-user sharing regression

`./scripts/run-group-recovery-ui-test.sh` also runs `testTodayJoinAndIndependentLocationSharing`: verifies the Going attendee's Today Join/sharing defaults, opts out of sharing, and proves reselecting Join and relaunching preserve that opt-out. It then explicitly enables sharing, starts from Today, verifies group attribution in the live panel, disables only the current runner's sharing, and confirms another attendee remains sharing. Finish/discard/relaunch must remove the completed event's Today controls. The simulator-only fixture supplies an eligible event and indoor setup; it does not bypass the real checkbox, start/countdown, or recorder.

The live disclosure's header owns its accessibility identifier; assigning it to the whole disclosure overrides native child switch identifiers on iOS 27. Tests tap the native switch thumb, not the label center.

Verified 2026-11-01 on iPhone 17 Pro / iOS 27.0, before the Going/first-selection defaults changed: both focused UI regressions passed, zero failures/skips. The new Today scenario caught and fixed a countdown reset caused by mutating setup intent during start; event attribution now joins the immutable recording start intent. UI results: `/tmp/outbound-group-controls-ui-results-3/GroupRecovery.xcresult`. Android build and backend compile/deploy are separate checks; no cross-device location delivery or physical-phone installation was verified in this run.

### Live workout options UI regression

Use only when the named changed flow/risk needs this bounded UI check; choose a narrower case when sufficient:

```sh
xcodebuild -quiet -jobs 2 \
  -project ios/Outbound/Outbound.xcodeproj -scheme OutboundAppTests \
  -destination 'id=SIMULATOR_UUID' -derivedDataPath /tmp/outbound-live-options-derived \
  -parallel-testing-enabled NO \
  -only-testing:OutboundUITests/OutboundUITests/testLiveWorkoutOptionsToggleAndCheerPicker \
  OUTBOUND_APP_TEST_MODE=YES CODE_SIGNING_ALLOWED=NO test
```

- Verified on iPhone 17 Pro / iOS 26.5: one focused UI test passed, zero failures/skips. Freebuff assisted test authoring and execution; the regression exposed a live goal-eligibility dependency on mutable setup state, now replaced with the recorder's checkpointed goal mode.
- The test toggles Voice Guide, automatic pause, and Pause at goal in the expanded dashboard, checks the sharing disclosure and Cancel flow, confirms recording stays active, and verifies toggle values after collapse/expand. It finishes/discards its synthetic recording afterward.
- Debug simulator compilation also passed. Actual speech, GPS-triggered pause/resume, process-death recovery, Watch behavior, and cross-device invitation/removal delivery were not verified by this UI fixture.

## Focused Group Membership And Recurrence UI Tests

Use only when the named changed flow/risk needs this bounded UI check; choose a narrower case when sufficient:

```sh
./scripts/run-group-improvements-ui-test.sh
# Optional fresh result directory:
./scripts/run-group-improvements-ui-test.sh /tmp/outbound-group-improvements-results
```

The runner creates/removes a dedicated iPhone simulator and uses its own package cache. It runs only `GroupImprovementsUITests` against a stateful loopback HTTP fixture. Debug-only `-OutboundGroupNetworkUITest` keeps test authentication but routes Group/Social stores through their real networking paths. Coverage includes owner policy saving and approve/deny, ordinary-member invitation submission, acceptance waiting for review and withdrawal, and weekly creation retaining its draft/idempotency key after a rejected save. Screenshots are retained in `GroupImprovements.xcresult`. This fixture does not prove backend authorization, push delivery, or cross-device behavior; backend API checks are separate in `docs/social-qa.md`.

`GroupImprovementsUITests/testRecurringGroupShowsNextAndBrowsableExactFutureDates` uses a synthetic recurrence family with an edited segment and a separate one-off. It verifies collapsed Up Next rows, later date-specific RSVP/counts, and exact selected occurrence navigation; screenshots attach to the result bundle. `OutboundTests/GroupUpcomingActivitiesTests` covers chronological identity grouping, active/end rollover, cancellation, one-offs, and cached payloads missing recurrence identity.

The owner policy case starts with an open community Group whose invitation-approval flag is true. The visible approval switch must follow `joinPolicy`, initially off, then save `request`/approval-on and `open`/approval-off while retaining member invitations. This intentionally covers the simplified switch's authority when the two stored fields disagree.

Focused verification (2026-11-06, iPhone 17 Pro / iOS 27.0): reproduced both outdated assertions in `/tmp/outbound-group-failures-before.xcresult`. The updated owner policy/review case passed in `/tmp/outbound-group-failures-after.xcresult`; the updated Today case passed in `/tmp/outbound-group-failures-verified.xcresult`, including persisted sharing opt-out, explicit rejoin, live per-user sharing, and finish/discard/relaunch. Persistence-check relaunches omit `-OutboundUITestResetRecording`, which also clears saved Group choices. Only these two affected UI cases were run; no full-suite rerun or physical-device/cross-device check was performed.

### Isolated Today weather layout fixture

A DEBUG Simulator launch with `-OutboundUITestWeather` supplies a fresh synthetic Redmond forecast to inspect the full Today weather label. Add `-OutboundUITestWeatherLongPlace` for the synthetic long place name. The snapshot is in memory only, with no coordinates or persisted user cache changes; Release and physical-device builds omit this fixture.

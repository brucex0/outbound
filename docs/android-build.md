# Android Build And Verification

Open this when configuring the Android toolchain, building the phone or Wear OS apps, or checking an Android phase before commit.

## Toolchain

- JDK 17
- Android SDK Platform 36.1 for compilation; the phone app targets API 36
- Android SDK Platform 35 or newer for Wear OS
- Android SDK Build Tools 36.0.0
- The checked-in Gradle wrapper under `android/`

The fixed iOS/shared-server comparison point is stored in `android/ios-baseline.toml`. Do not update it during the Android phase plan; audit and advance it only after the post-Phase-9 parity catch-up is complete.

Set `ANDROID_HOME` or create an untracked `android/local.properties` with the local SDK path. Never commit a machine-specific SDK path.

## Unreleased Android Data Policy

Android remains unreleased until Bruce explicitly confirms release. Follow `AGENTS.md`: use only current models, with no app-version migration or historical-payload compatibility code. Room opens `plainstride-v<schema-version>.db`; a schema change creates clean local data and does not copy an older database. Only the current schema export is retained. Private effort and issued-workout attribution use schema v9 (`plainstride-v9.db`), with nullable activity fields independent of reflection prose. Upgrading a development install opens clean local data, including a fresh outbox; unsynced older rows are not copied. Only the current v9 schema export is retained. Schema v9 adds atomic activity mutation generations, exact completion receipts and account planning/statistics read cursors. Rebuild with `cd android && ./gradlew :app:assembleDebug`.

The active recording journal uses its own versioned Room file, `plainstride-recording-v1.db`. The first build with this journal starts with a fresh recovery store. Earlier unfinished sessions are not imported. The v9 activity database, saved activity history, and upload outbox keep their existing storage. Each checkpoint commits bounded sample chunks with session metadata in one transaction. Account deletion clears this journal as well as any old journal rows in v9.

Automatic pauses spool buffered route observations to private temporary files once the in-memory tail fills. They are cleared on resume, finish, discard, or recorder teardown. An interrupted service recovers the last committed track and metrics. In-progress automatic-pause probes are temporary and stale files are pruned at the next fresh start. If temporary storage fails, auto-resume can still promote the complete prefix it can read with matching route, distance, and elapsed increments.

For an explicit full development reset (also clears login/preferences/media):

```sh
adb shell pm clear com.plainstride.outbound.debug
```

Backend data is not reset and can synchronize after sign-in. Supported Android OS API handling and current backend/iOS contracts still apply.

## Build-Only Verification

Run from `android/`:

```sh
./gradlew :app:assembleDebug :app:assembleRelease :wear:assembleDebug :wear:assembleRelease -PPLAINSTRIDE_SKIP_CRASHLYTICS_MAPPING_UPLOAD=true
./gradlew lint
```

The build must not require Firebase files, signing secrets, provider credentials, or a reachable backend. Release publishing configuration will be added only through secret-backed local or CI inputs.

For shared coach-wording or fallback-resource changes, a focused compile is sufficient:

```sh
./gradlew :feature:livecoach:compileDebugKotlin
```

`backend/scripts/verify-live-coach-cues.mjs` also checks current Android fallback keys and all three locales against the shared recorded catalog. It does not establish Android device audibility.

## Health Connect permission recovery

- The app manifest registers both the legacy rationale action and the Android 14+ protected permission-usage alias, and declares provider package visibility. Both open the published `https://plainstride.ai/privacy` policy used by authentication.
- Health Connect education requests permissions through the platform contract, refreshes its snapshot when resuming from settings, and reports launch failures or an empty permission result with temporary feedback. Denial never grants access or imports workouts.
- The focused `HealthConnectManifestTest` checks that both policy intents resolve and that the Android 14+ alias is protected. For runtime verification, open Me → Settings → Health Connect → Choose permissions on a supported device, then use Back to confirm return and no-grant feedback.
- Android import parity remains incomplete: Me's activity-history import action and Health Connect row currently open permission education. The onboarding importer saves supported runs/walks/rides from the last eight weeks with source-identity deduplication; it has no workout review, persistent type defaults, or possible-duplicate override/skip UI.

## Variants

Android 12+ uses `plainstride_splash_icon` with proportional padding to keep the
complete fox inside the system's circular splash mask. Keep this separate from
the launcher foreground, whose fixed insets serve a different canvas. For visual
verification, cold-launch on a device and capture the splash before the app loads.

- `debug`: uses the production API URL by default and permits explicit debug identity tooling.
- `release`: uses the production API URL, disables debug identity tooling, enables code shrinking, and contains no debug credentials or endpoints.

The debug package is registered in Firebase as `com.plainstride.outbound.debug` and uses its own Firebase application ID. Override that ID with `PLAINSTRIDE_FIREBASE_DEBUG_APPLICATION_ID` only when targeting a different Firebase project; the Google server client ID remains shared with release. Gradle supplies the Firebase application ID, API key, project ID, and messaging sender ID as Android string resources so Firebase's startup provider can initialize Crashlytics, Analytics, and Messaging before `Application.onCreate`. Override the default sender ID with `PLAINSTRIDE_FIREBASE_MESSAGING_SENDER_ID` when targeting another project.

Debug builds use the RevenueCat Test Store key by default; override it with `PLAINSTRIDE_REVENUECAT_DEBUG_PUBLIC_SDK_KEY`. Set the production Google RevenueCat SDK key as `PLAINSTRIDE_REVENUECAT_PUBLIC_SDK_KEY`; Play release verification rejects an absent key or a `test_` key. See `docs/subscriptions.md` before enabling it in a store build.

Application startup enforces that debug identity support cannot be enabled in a release build.

To develop against a backend running on the Android emulator host, override the debug API URL:

```sh
./gradlew :app:assembleDebug -PPLAINSTRIDE_DEBUG_API_BASE_URL=http://10.0.2.2:8787
```

Network diagnostics log request methods and paths, response status/request IDs, timing, and exception types under `PlainstrideNetwork`. Authentication stages use `PlainstrideAuth`, `PlainstrideGoogleAuth`, and `PlainstrideAuthRepo`. Tokens, transfer codes, account IDs, email addresses, request bodies, headers, and query values are never logged.

## Crashlytics

Configured Debug and Release phone builds collect crash reports at startup, including before sign-in. Navigation fixtures omit the SDK and Firebase startup provider. Crashlytics uses crash and app/device diagnostics, installation identifiers, and Firebase Sessions quality metrics. Product Analytics keeps its existing sign-in gate. Firebase can attach Analytics events, including existing allowlisted product events, as breadcrumbs after sign-in. The app supplies no custom Crashlytics user IDs, keys, or logs.

A minified Release build with Firebase configured uploads its matching R8 mapping through `:app:uploadCrashlyticsMappingFileRelease`. The same `PLAINSTRIDE_FIREBASE_APPLICATION_ID` drives the release APK and the mapping destination. For build-only verification with configured Firebase, use `-PPLAINSTRIDE_SKIP_CRASHLYTICS_MAPPING_UPLOAD=true`. Play artifacts require the upload to be enabled. A build without Firebase configuration needs neither a `google-services.json` file nor a mapping upload.

### Verify a pre-sign-in fatal crash

Use one isolated emulator with a fresh Debug installation and the existing Debug Firebase properties configured. Set `EMULATOR_SERIAL` to that emulator's serial and run from `android/`.

```sh
./gradlew :app:assembleDebug -PPLAINSTRIDE_CRASHLYTICS_TEST=true
adb -s "$EMULATOR_SERIAL" install -r app/build/outputs/apk/debug/app-debug.apk
adb -s "$EMULATOR_SERIAL" shell setprop log.tag.FirebaseCrashlytics DEBUG
adb -s "$EMULATOR_SERIAL" shell am start -W -n com.plainstride.outbound.debug/com.plainstride.outbound.diagnostics.CrashlyticsTestActivity
adb -s "$EMULATOR_SERIAL" shell am start -W -n com.plainstride.outbound.debug/com.plainstride.outbound.MainActivity
adb -s "$EMULATOR_SERIAL" logcat -d -s FirebaseCrashlytics
```

Relaunch uploads the pending report. In Firebase Crashlytics, select `com.plainstride.outbound.debug` and confirm the fatal issue contains `Plainstride Android Crashlytics test crash` and the `CrashlyticsTestActivity.onCreate` frame. Verify the new fatal issue alert in Firebase Alert settings for the intended recipients. The adb test activity is disabled by default and exists only in Debug.

## Wear Pairing Identity

- Phone and Wear must use the same application ID and on-device signing certificate for Data Layer delivery: `com.plainstride.outbound.debug` for Debug, `com.plainstride.outbound` for Release. Both Debug modules use the standard Android debug keystore. Play-distributed phone/Wear artifacts must use the same Play app-signing certificate; a common upload key alone is insufficient.
- The unreleased Wear package changed from `com.plainstride.outbound.wear` to the matching phone ID. Install the new Wear APK as a fresh package on a test watch; do not uninstall or clear any existing user installation/data automatically. Namespace and Wear activity class remain `com.plainstride.outbound.wear`.
- Build both with `./gradlew :app:assembleDebug :wear:assembleDebug`. Install the phone APK only on the phone and the Wear APK only on the watch. Check both certificates with SDK `apksigner verify --print-certs`.

## Development Phone Install

For affected Android changes, install a suitable verified build on Bruce’s connected Android phone during the work, alongside remaining QA/review and independently of iOS. Keep fixture UI tests on an isolated emulator. Use the physical phone’s serial to target the install.

```sh
adb devices -l
cd android
./gradlew :app:assembleDebug
adb -s PHONE_SERIAL install -r app/build/outputs/apk/debug/app-debug.apk
adb -s PHONE_SERIAL shell am start -W -n com.plainstride.outbound.debug/com.plainstride.outbound.MainActivity
```

Replace `PHONE_SERIAL` with the connected authorized phone’s serial. Reuse a suitable verified Debug APK from the current task revision when available. The normal development package is `com.plainstride.outbound.debug`; use its matching signing identity and `install -r` to preserve existing app data. Report build revision/variant, installation result and launch result separately. If connection/authorization, signature, version, or installation fails, report the exact blocker and preserve the existing installation and app data. Use the signed Release helper below when explicitly asked for a Release build.

## Signed Release Install

Connect and authorize an Android phone, then run from the repository root:

```sh
./scripts/build-install-android-release.sh
```

The helper loads the existing upload-key passwords from macOS Keychain, uses the
keystore at `~/.config/plainstride/android-upload.jks`, and reads production
Gradle properties from `~/.gradle/gradle.properties`. It validates the Play
release configuration, builds the minified signed phone APK locally, verifies
its certificate, and installs it with `adb install -r`. The local build excludes
Crashlytics mapping upload. Set `ANDROID_SERIAL` first
when more than one device is connected. Override `PLAINSTRIDE_VERSION_CODE` and
`PLAINSTRIDE_VERSION_NAME` when preparing an upload; local installs default to
version code `1` and version name `1.0`.

## Tests

Do not run the test suite unless explicitly requested. Each Android phase still needs its documented build, lint, static, and manual verification gate.

`:feature:recording:connectedDebugAndroidTest` pins Espresso `3.8.0-alpha03`
because `3.7.0` fails on API 37 emulators with `NoSuchMethodException:
android.hardware.input.InputManager.getInstance`. Keep that pin until a stable
Espresso release supports API 37.

## Recording Voice Audio

Bundled countdown recordings and tap-to-talk stats use navigation audio attributes on the media
stream, matching AI guidance routing. Countdown audio no longer depends on device TTS; requested stats still do. See `docs/android-voice-audio.md` for preparation and offline behavior. Do not use hidden stream 9: Samsung device
logs showed successful synthesis at TTS volume 0/15 while media was 14/15.
`activity_voice_enqueue` reports cue category, enqueue result, and media route
without speech text. Enqueue success does not establish audibility.

Manual acceptance: with media audible and the separate TTS volume at zero, hear
three-two-one-Go and requested stats on speaker and headphones. Periodic
distance/time updates use cloud coaching audio; verify a distance/time milestone
separately, including network timeout behavior. No device listening verification
was completed for this routing correction.

## Group recording controls verification

- Build with `JAVA_HOME=/Library/Java/JavaVirtualMachines/openjdk-17.jdk/Contents/Home ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:assembleDebug --max-workers=2 --no-parallel`.
- Today event selection attaches only the event ID; all three Today start paths retain their workout/goal/route/test configuration. Group Start can attach an unlinked active/paused recording and persists the updated launch context.
- Inspect checkbox and location-switch behavior, individual attendee status after toggling, and removal of Today controls after finish on an Android/iPhone pair. Device delivery and process-death recovery need separate runtime verification; do not infer them from compilation.

Verified 2026-11-01: `:app:assembleDebug` passed for the group checkbox, separate location switch, completion cleanup, retained attendee roster, and consent revision guards. No Android UI suite or physical-device verification was performed for this change.

## Live workout options UI checks

When explicitly requested, run the focused dashboard-option instrumentation on an emulator (select it explicitly if a physical phone is attached):

```sh
cd android
ANDROID_SERIAL=emulator-5554 ./gradlew :feature:recording:connectedDebugAndroidTest \
  -Pandroid.testInstrumentationRunnerArguments.class=com.plainstride.outbound.feature.recording.LiveWorkoutOptionsTest \
  --max-workers=2 --no-parallel
```

- Verified on Pixel 10 / Android 17 emulator: two focused UI tests passed. They cover current-session toggle presentation/callbacks, unchanged launch defaults, paused/external state updates, explicit-goal eligibility, already-reached goal signaling, and the sharing action.
- The full phone Debug build also passed. The UI fixture does not establish service-command delivery, actual speech/GPS auto-pause, process-death recovery, or server invitation/removal delivery; verify those separately on connected devices.

### Voice and AI Coach manual acceptance

- On Today select Run and confirm text-only `Voice` and `AI Coach` pills; select Walk, Hike, Bike, and a non-running Planned workout and confirm AI Coach is hidden. Confirm the run-only control returns with its remembered choice.
- Exercise all four Voice/AI Coach combinations on a run: on/on speaks and displays advice; off/on displays adaptive advice silently; on/off keeps countdown, workout steps, progress and voice Cheers but suppresses adaptive advice and scheduled coaching tips; off/off stays silent and suppresses adaptive advice.
- In active and paused Workout options, change each independently. Voice must stop ongoing speech/Cheers immediately; AI Coach must clear pending advice and stop its ongoing cue. Confirm spoken stats honor Voice. Live sharing and visual route guidance continue when Voice is off.
- Relaunch/recover an interrupted recording and check both journaled overrides. Finish/discard and start again: live Voice is session-only, while live AI Coach also becomes the next launch choice. Launch choices default on and persist locally.
- Inspect English, Spanish and Simplified Chinese, light/dark bright/dark themes, narrow width and large fonts; the settings row must scroll and the live options remain reachable.
- `today_voice` is Android's current Voice resource. The older `today_voice_guide` annotation in the iOS catalog is historical metadata, is not imported by `scripts/import-android-localizations.mjs`, and must not replace the Android Voice copy.

Build-only verification for this change: `:app:assembleDebug` and the design-system checker passed. Automated tests were not requested. Runtime speech/provider delivery, process-death recovery, and physical-device listening require the manual checks above; compilation does not verify them.

## Focused Group UI Regression

When UI tests are requested, run on an available Android device/emulator:

```sh
./gradlew :feature:social:connectedDebugAndroidTest \
  -Pandroid.testInstrumentationRunnerArguments.class=com.plainstride.outbound.feature.social.GroupImprovementsScreenTest
```

The six Compose checks exercise production policy/review controls, the admin boundary, accepted-invitation waiting/withdrawal, multi-weekday composer retry state, and stopping repetition for following occurrences with retry preservation. Freebuff CLI authored and ran the latter two checks. They use deterministic callback fixtures rather than backend authorization. New Group contracts reset the Social home and Group/event/invitation destination cache namespaces; there is no Room schema change, old-cache migration, or effect on local recordings.

## Synthetic Plan Picker Preview

The existing DEBUG-only `debug_running_plan` launch harness can preview the production More Plans and recommendation Plan Details UI without account reads or writes. Put a synthetic `PlanRecommendationsResponse` JSON object in the app's `files/plan-recommendations-fixture.json`; each recommendation uses the current network model (`id`, `template`, duration/session/minute counts, rationale, and tradeoff). Use the bundled catalog as template content, never customer data.

```sh
adb -s emulator-5554 push /tmp/plan-recommendations-fixture.json /data/local/tmp/plan-recommendations-fixture.json
adb -s emulator-5554 shell run-as com.plainstride.outbound.debug cp /data/local/tmp/plan-recommendations-fixture.json files/plan-recommendations-fixture.json
adb -s emulator-5554 shell am force-stop com.plainstride.outbound.debug
adb -s emulator-5554 shell am start -n com.plainstride.outbound.debug/com.plainstride.outbound.MainActivity --ez debug_running_plan true --es running_plan_picker detail
```

- `running_plan_picker` accepts `list`, `detail`, `loading`, `refreshing`, `empty`, `error`, or `replacing`. Retry returns to the fixture list. Build/use only dismiss this synthetic preview; they do not create or replace a plan.
- Add `--ez running_plan_active true` to inspect the existing replacement confirmation and `--ez running_plan_dark true` for dark Ocean; otherwise the preview uses light Victory Gold. While this DEBUG picker fixture is open, `adb shell am broadcast -a com.plainstride.outbound.debug.PLAN_PREVIEW_APPEARANCE -p com.plainstride.outbound.debug --ez dark true` switches the same page to dark Ocean; use `false` to return to light Victory Gold. The receiver exists only inside this DEBUG launch fixture and does not persist settings.
- Change app strings with `adb shell cmd locale set-app-locales com.plainstride.outbound.debug --user 0 --locales es` (or `en`/`zh-CN`). Template prose remains in the fixture's language.
- For 320dp at the emulator's 420dpi setting, use `adb shell wm size 840x1900` and `adb shell settings put system font_scale 2.0`; restore with `adb shell wm size reset` and `adb shell settings put system font_scale 1.0`.
- When a running Gradle daemon reports stale source as up-to-date, rebuild with `--no-watch-fs --no-configuration-cache` before installing or recording UI evidence.

## Hybrid route planner build and data policy

- Build-only validation: `JAVA_HOME=/Library/Java/JavaVirtualMachines/openjdk-17.jdk/Contents/Home ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:compileDebugKotlin --max-workers=2 --no-parallel`. No emulator or test suite is implied.
- Accepted route snapshots use `route_planner.accepted.v2`, with current quality/provenance, actual geometry shape and directional elevation metrics. Older accepted planner cache entries are ignored; no migration or copy is performed. Private generated suggestions now use a separate account-scoped seven-day/30-route cache with `hybrid-repetition-utility-v5` policy; only explicit Use writes an accepted canonical snapshot. See `docs/route-suggestion-cache.md`. The DAO adds account-cache queries; Room schema is unchanged.
- Capability discovery gates hybrid controls and optional request fields; default loop generation remains compatible with the deployed ORS endpoint before backend activation. Strict From-here validation uses recomputed length, first/snapped/last50m, closure100m and segment-via100m on all sources. Nearby trails/sections have an explicit Adopt start + distance action; open point-to-point shape and generated source survive recording handoff/recovery without changing workout goals.
- Both mobile clients retain provider surface/scenic evidence during partial OSM assessment, use the shared crossing/path/scenery/repetition tuple, and show partial/unknown mapped-crossing data explicitly. More consumes validated continuation; exhausted choices require an intent change. Failed continuation retains valid current previews.
- Source/build checks cover the change. Physical Android interaction, process-death recovery, accessibility and theme/large-font rendering remain manual checks; no runtime verification was requested.

## Full live recording parity fixtures

Use an isolated emulator and the `navigationTest` APK (local MockWebServer only):

```sh
./gradlew :app:assembleNavigationTest :app:assembleNavigationTestAndroidTest :feature:recording:assembleDebugAndroidTest
adb -s EMULATOR_SERIAL shell am instrument -w -r -e class com.plainstride.outbound.NavigationInteractionTest#fullLiveRecordingScreensPreserveSessionAcrossMapDashboardAndCamera com.plainstride.outbound.navigationtest.test/androidx.test.runner.AndroidJUnitRunner
adb -s EMULATOR_SERIAL shell am instrument -w -r -e class com.plainstride.outbound.NavigationInteractionTest#acceptingRunInvitationDuringRecordingRetainsSessionAndLiveScreen com.plainstride.outbound.navigationtest.test/androidx.test.runner.AndroidJUnitRunner
adb -s EMULATOR_SERIAL shell am instrument -w -r -e class com.plainstride.outbound.feature.recording.HoldToPauseControlTest com.plainstride.outbound.feature.recording.test/androidx.test.runner.AndroidJUnitRunner
```

Install the corresponding fixture APKs first and grant location/camera permissions to the isolated `com.plainstride.outbound.navigationtest` package. The first check seeds a synthetic recoverable recording, resumes the production service and captures full map, selected-participant, expanded-dashboard and camera surfaces. The active-invitation check exercises the app's incoming link and consent callbacks and verifies that event attachment retains the recording session, original start time and ACTIVE state. The hold checks cover brief tap, completed hold, movement cancellation and direct accessibility activation. These fixtures never write production data. The navigation variant deliberately omits the Maps key, so its screenshots establish overlay/layout behavior with the map-unavailable fallback, not actual map tiles/pins or physical GPS/audio delivery.

## Recent group-run parity checks

- Run together setup separates Start now (group creation and the explicit location choice) from personal recording. Plan for later opens the scheduled activity composer. Close dismisses; the host End action retains participant-wide confirmation. Invite shares the existing link through Android sharing.
- Open ad-hoc membership restores by authorized event detail. Organizers recover an existing QR through `GET /v1/social/activity-events/open-room`; restoring never issues a link or joins a map. Only the account-scoped event ID is persisted for membership; invitation bearer links are not persisted. Existing location-consent snapshots remain separate.
- Today uses the same group card for scheduled and open ad-hoc events, with a separate minimize/restore action. Workout goals remain independent.
- Android live group checkpoints run every five seconds alongside realtime publication, using the server's exact `joinedAt` string as `sharingStartedAt`. Superseded requests are cancelled and consent generations reject stale responses; repeated checkpoint failure logs are coalesced until success.
- Run focused `NavigationInteractionTest` methods as separate instrumentation invocations with fresh fixture app data. Use an isolated destination for relaunch restoration so a prior case’s in-memory group cannot satisfy the check. The setup/recovery fixtures cover explicit location consent, read-only and explicit Start retries, existing invitation reopening, direct Join and host End. Today fixtures cover route retry, solo restoration, and planned workout coexistence.
- In the same `navigationTest` variant, `GroupEventRouteComposerTest` covers route cancel, reverse and removal. `GroupCoachOverviewParityTest` captures collapsed, expanded and minimized states at default and large text. The latter uses synthetic runner data and a voice preview button. Hardware GPS, camera scanning and cross-device audio require physical verification.

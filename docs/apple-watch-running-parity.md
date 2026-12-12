# Apple Watch Running Parity

Open this for Apple Workout coexistence, standalone Watch recording, and the running replacement roadmap.

## Indoor identity handoff

- Watch-origin phone recording passes the accepted identity’s explicit indoor flag to `ActivityRecorder.start`. That recorder owns indoor auto-pause policy, recovery journal and saved indoor metadata; do not replace the environment with a default at this boundary.
- Focused encoded-message regression: `WatchWorkoutFlowUITests/testIndoorWatchFirstPreservesEnvironmentThroughSave` checks indoor recording, disabled auto-pause, manual pause/resume and saved indoor metadata. The existing outdoor Watch-first test checks the opposite environment/default. These simulator fixtures do not validate physical HealthKit or Watch transport.

## Product decision

- P0: let runners keep Apple Workout while using Plainstride on iPhone.
- P1: complete phone-free route recording and the everyday running experience.
- P2 (deferred): execute prescribed interval workouts on the wrist; establish broader Apple Fitness/training-load parity through paired-device validation.
- P3 (deferred): sport-specific swimming, cycling, hiking, and multisport depth.
- watchOS permits one active workout session. Two live Watch recorders cannot run together. Apple reference: <https://developer.apple.com/documentation/healthkit/hkworkoutsession>.
- WorkoutKit plan export is a separate future integration, not part of this implementation.

## Watch app toggle and Health saving

- Native Watch and phone Health writes use the existing save minimum: at least 300 rounded active seconds **or** 500 meters. A shorter Watch completion discards its builder and local route journal, sends final metrics with a normal finished acknowledgement (`too_short`, no Health UUID), and shows “Too short to save.” The phone keeps its review and GPS; if its own summary is eligible, its usual Health write-back remains available.
- Automatic tagged Health recovery applies the same minimum, including older short Watch records already in Health. Manual external Health imports retain their existing behavior. No existing Health workouts are deleted.

- The activity setup dock has a text-only `Watch app` toggle. Selected means on, unselected means off; accessibility announces On/Off and explains that this starts Plainstride on Apple Watch. It defaults on and persists in `watch.startWatchApp`.
- This replaces the former recorder selector. The old `watch.useAppleWorkout` preference is no longer used; the new toggle starts on until the runner changes it.
- On retains automatic Watch launch, mirrored start/pause/resume/finish, and live heart rate. Off records on the phone without launching our Watch app or assuming Apple Workout is running. Manually starting Plainstride on Watch still supports Watch-first recording.
- Phone route, photos, and coaching continue in either state. Apple Workout, if used, must be started and finished independently; there is no live Apple Workout detection or control.
- Saving the phone activity attempts normal Health write-back unless a successful Plainstride Watch save is confirmed for the same session UUID with a valid saved Health workout UUID. Watch ownership, the toggle state, and time/sport overlap alone never suppress the save. The confirmation can come from the matching Watch save acknowledgement or an exact session-linked Health import.
- If the Watch is disconnected, its save fails, or confirmation has not arrived when the phone saves, the phone attempts Health write-back. A later Watch save or an independently recorded Apple workout can therefore produce a second Health workout; preserving the recording takes priority over speculative deduplication. Health write permission is still required.
- Completed Plainstride Watch workouts reconcile silently when an exact session UUID exists locally or remotely. A different UUID with a likely saved-activity match stays unchecked in the existing Health import review (Skip or Import Anyway); similarity never merges or deletes activities. Unmatched Watch workouts still recover automatically. Exact remote-identity lookup failures remain retryable.
- Watch-first mirroring waits for and acknowledges the Watch UUID. Phone-first mirroring retains the phone UUID; the Watch adopts it only during its initial phone handshake. Unrelated/stale messages cannot replace an established identity or grant Health ownership.
- Similarity review checks the current saved projection again after loading Health details. It does not retrospectively merge or flag a disconnected phone activity saved after an unmatched Watch activity was already recovered; connected saves on either device share the exact session UUID. Apple and other external workouts remain in the existing Health import review.
- Imported Health UUIDs make repeated scans idempotent. No fuzzy merge deletes user data.

## P1: Standalone Watch recording

- Watch owns workout metrics and Health persistence. Outdoor run/walk/cycle/hike sessions also collect Watch GPS.
- Normal Watch finish teardown does not show the disconnected/phone-continues toast: both mirroring delegate paths suppress it once phone completion begins or the native session is stopped/ended, including native teardown before the finish message. Unexpected active/paused disconnections retain their existing feedback and analytics, with safe operation/state diagnostics.
- Saving or discarding the phone review retires its live session UUID immediately while keeping the recorder available for the next Watch run. Late Watch save acknowledgements reconcile only the retired exact UUID; old identities, controls, metrics, and transport callbacks cannot restart the cleared run or modify a newer one. Rebinding the recorder cannot recover a UUID already retired in this process.
- A valid Watch-first identity starts the phone recorder and opens its existing live screen even when Today is already visible. Presentation observes the settled idle-to-recording transition and canonical Watch-origin recording metadata; recovery/appearance remains the fallback for a recreated host. Initial adoption uses an open intent for the accepted Watch sport rather than the idle Today prescription; an existing recovered recording intent is retained. Repeated metrics or identity messages do not reopen/reset an existing live screen.
- A local route journal appends valid GPS samples at most every ten seconds and flushes on pause/finish (up to ten seconds of buffered points can be lost to abrupt termination); pause stops collection, and recovery reopens the same session journal.
- Finishing attaches the route to the Health workout. Failed route writes retain the journal for retry on a later Watch launch. Retry checks for an existing attached route before writing again.
- Health sync carries completed Watch-only workouts to iPhone even when live mirroring was unavailable. Plainstride session UUIDs link mirrored records or create one imported activity.
- Routes can arrive after workout metadata; foreground reconciliation revisits recent linked records for late route data. A clearly incomplete phone route can be replaced by the Watch route when its recorded distance is below 80% of the Watch distance.
- GPS/location permission is optional for workout recording; denied GPS means metrics can save without a route.
- Discarding a phone review still does not delete the independently saved Health workout. Discarded/deleted Plainstride session UUIDs are remembered locally so delayed Watch import does not resurrect them.

## P1: Everyday running UI

- Swipe between summary/controls, pace, and heart-rate pages; pace/heart pages can be hidden in Running settings.
- Summary shows elapsed time, distance, active energy, goal completion, pause/resume, manual lap, and confirmed finish.
- Pace includes current rolling pace, average pace, current lap pace, and recent lap paces. Current pace requires at least five seconds and two meters in a rolling 15-second window; unavailable data displays a dash.
- Miles/km setting controls distance, pace, and automatic split length (one mile or one kilometer).
- Automatic splits and manual laps vibrate and add lap events to the Health workout.
- Watch settings support open, distance, or time goals; goals notify without ending a workout. The goal value uses a full-width row above native adjustment controls; distance-mode zero displays None; all zero goals announce None to VoiceOver, including the repeat shortcut. Time-mode zero omits the visible value and VoiceOver announces None; the native adjustment controls remain. Time/distance steps, limits and the time-toggle reset are unchanged.
- Optional zone-change alerts have a 30-second cooldown; optional target-pace alerts use a 30 sec/km tolerance and a 60-second cooldown. They are simple haptic notifications, not prescribed workout execution.
- Watch idle repeats the most recent successfully started **Watch-origin** workout in one tap, with sport, indoor/outdoor mode, and any timed/distance goal visible. The button says Start; open goals omit the redundant visible caption while VoiceOver retains sport, mode and goal. Choose workout opens the full picker in one tap. Phone-origin workouts do not replace the shortcut because phone plan/route context cannot be repeated on the wrist.
- The preset is committed only after HealthKit collection starts; authorization/session/collection failures leave the previous shortcut intact. Its time/distance goal is frozen for that session and persisted for recovery, independent of later settings changes. Other running settings remain current preferences.
- Finished workouts show a compact status, sport/mode, elapsed time, distance and Done. Saved to Health requires a non-nil Health workout; Too short to save preserves the existing 5 min **or** 500 m rule; Save failed never claims Health ownership. A route attachment failure retains its existing retry behavior and does not negate the saved Health workout.
- New display strings include English and Simplified Chinese. Spanish-specific work remains paused.

## Analytics and diagnostics

- `activity_configuration_changed`: `change_type=watch_app`, selection `enabled` or `disabled`.
- `watch_workout_origin`: source `iphone` for phone starts, including Watch app off; `apple_watch` for Watch-first starts.
- `health_workout_write_back`: source `iphone` with result `success`/`failure`, or source `apple_watch` with result `skipped_confirmed_save`; failures include only a normalized error category.
- `watch_control_used`: source `apple_watch`; allowlisted controls `lap`, `auto_lap`, `goal_reached`, `zone_alert`, `pace_alert`, `repeat_last` over live mirroring. Offline control events are not uploaded individually.
- `watch_workout_save_result`: intentional short-session completion uses result `skipped_too_short` for current and late acknowledgements.
- `health_import_completed`: selection `automatic_watch`, coarse count and success/failure.
- GPS, checkpoint, route save/retry, and Health import failures log operation and safe error category/code. Routes, Health values, UUIDs, and user content are excluded from diagnostics/analytics.

## Verification

- Watch app toggle / confirmed-save update (2026-10-18): generic iOS Simulator build passed with signing disabled; Swift syntax, English/Spanish/Simplified Chinese catalog coverage, and diff whitespace checks passed. Source review covered on/off launch routing, confirmed/missing/failed/late acknowledgements, session-ID mismatch, and clearing coordinator state after save. No tests were run; visual toggle checks and paired-device Health delivery remain unverified.

- Automated simulator flow coverage and the repeatable runner are documented in `docs/build-test-device.md` under **Watch And Phone-Only Regression Flows**.

- Do not run tests unless explicitly requested. Use build-only commands in `docs/build-test-device.md`.
- Paired-device acceptance still required: Watch app on/off persistence and selected styling; phone save with no Apple Workout running; Apple Workout already active when phone recording starts; independent pause/finish; confirmed/missing/late/failed Watch saves; repeated imports; phone left at home; Watch airplane mode; GPS denial; pause/resume route gaps; process recovery; finish without connectivity; late Health route arrival; miles/km; laps/goals/haptics; and battery behavior on a long run.
- Build verification: standalone `Plainstride Watch` generic watchOS build and combined `Outbound` generic iOS build with signing disabled. Plist lint, localization catalog coverage, and `git diff --check` also passed. The historical recorder-selector Watch/phone flow suite passed six cases on an iOS 26.5 iPhone simulator before the Watch app toggle change; the updated fixture has not been rerun.
- Source review covered phone-first session-ID adoption, Watch-only import, repeated imports, route-before/after-workout delivery, phone-left-home distance reconciliation, pause/finish checkpoints, and suppression of discarded/deleted sessions. Manual activity edits remain authoritative during Health enrichment.
- Compilation and source review establish API/type correctness and review the intended paths; they do not establish GPS, Health delivery timing, ring credit, or real-device reliability.

## Overlapping Watch and iPhone starts

- An independently started Watch workout can replace a provisional iPhone session identity only within 30 seconds of a fresh phone launch, with a Watch start in the preceding 30 seconds, matching sport and indoor/outdoor mode, and no explicit companion conflict. A nil Watch companion keeps the iPhone companion context. The auto-launch Watch toggle controls launching, not adoption.
- An identity announcement without active/paused lifecycle waits for Watch readiness. Confirmed, recovered, finished, incompatible and established phone sessions keep their existing identity; a conflicting active Watch announcement during a pending launch gets temporary feedback.
- Countdown adoption waits for the normal iPhone start path so plan, route, event and live-group bookkeeping stays intact. During recording, adoption updates the canonical Watch UUID/start in place, preserving phone GPS, samples and committed context. An optional `preservesPhoneRoute` recording-session marker survives recovery, save, sync and Health acknowledgements; later Health enrichment may fill an empty route but cannot replace a nonempty phone trail for this overlap.
- Focused regression: `WatchSessionIdentityTests` covers active/countdown adoption, pause, GPS/journal/group retention, stale/incompatible/conflicting identities and route enrichment. `WatchWorkoutFlowUITests/testOverlappingWatchStartKeepsPhoneGoalAndSavesOnce` checks existing live controls, retained phone distance goal and one local save with Watch ownership/reference using encoded simulator transport. Real paired-Watch timing, sensors and Health writes require paired-device verification.
- If the Watch finishes before the phone countdown commits a recorder, cancel that countdown and preserve the Watch completion for the normal save/import path. A successful pending Watch save or a subsequent distinct Watch start retires that no-review identity. Canceling the phone countdown does not finish an independently started Watch workout. Once the phone has recorded, late acknowledgements belong to its normal review and never trigger a parallel Watch auto-save.

## Repeat / finish focused checks

```sh
swiftc ios/Outbound/AppleWatchShared/SharedWorkoutModels.swift \
  ios/Outbound/PlainstrideWatch/WatchRunningSettings.swift \
  Tests/WatchWorkoutPresetTests/main.swift -o /tmp/watch-preset-tests
/tmp/watch-preset-tests
```

This checks exact sport/mode/open-distance-time goal snapshot round trips and immunity to later preference edits. HealthKit startup failure ordering, overlapping starts and save ownership still need manager source review and paired hardware checks.

An isolated DEBUG Watch simulator can launch with `-WatchVisualFixture repeat|repeat-open|repeat-distance|saved|short|failed` (pass one value) for synthetic rendering evidence. The fixture does not start HealthKit, write presets, or establish sensor/save behavior; it is excluded from device and Release builds. Check the 40 mm screen in English and Simplified Chinese, including larger text, and inspect reachable Choose workout / Done actions.

The DEBUG simulator-only `-WatchSettingsFixture open|time-zero|time|distance|miles` entry opens the real settings view, seeds only the isolated simulator preferences, and scrolls to its goal section. Use `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL` for the largest-text 40 mm check. It is excluded from physical-device and Release builds.

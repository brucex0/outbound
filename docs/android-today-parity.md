# Android Today goal and route parity

Open this when changing Today manual goals, selected routes or the pre-start map. Current iOS embedded Today source is authoritative; standalone setup has a different layout. See [activity-launch-live-ux.md](activity-launch-live-ux.md), [design-system.md](design-system.md) and [product-analytics.md](product-analytics.md).

## Source audit — 2026-11-28

| Surface | iOS authority | Android correction |
| --- | --- | --- |
| Goal entry | `ActivityFlowView+CompactGoal.swift` | Free shows Set goal; other modes show contextual Goal/Workout/Race title, authored workout detail, race strategy or calorie estimate. Opening any card first shows the mode chooser. |
| Summary layout | `ActivitySetupView.swift`, `ActivityFlowView+Setup.swift` | Measure both ideal widths before centering a row; stack centered cards when they do not fit. Route name and goal text wrap; no half-width caps or permanent mode row. |
| Goal editing | `ActivityFlowView+GoalEditor.swift`, `ActivityGoalRecommendations.swift` | Presets and custom input are drafts until Done; Cancel/outside/Back discard target edits. Selecting a manual mode updates its remembered mode/default before editing, as on iOS. Presets wrap, show checkmarks and use the theme action pair. |
| Units/recommendations | `ActivitySetupViewModel+Presentation.swift` | Distance summary/input use km or mi and canonical meters. Distance/time suggestions use the same defaults, last-30 goal-use counts, custom buckets, thresholds and four-to-six choice policy. Calories offers150/250/300/400/500. |
| Calorie prerequisites | `ActivityFlowCoordinator+Setup.swift` | Missing private weight prompts in kg/lb with25–350kg validation; successful profile save resumes the calorie editor. Load/save failures toast and preserve existing configuration. Existing body-profile fields remain intact. Account-scoped current profile caching supports offline eligibility and estimates; saves require a fresh profile and preserve its other fields. Previously selected calorie goals remain editable without an available profile; estimates are optional. Draft estimates refresh for the pending valid target. Async prerequisite reads/saves are canceled and invalidated by a new goal choice/card opening, sport/account change or launch; stale completions cannot replace the current goal or reopen an editor. |
| Pause at goal | `ActivityFlowView+CompactGoal.swift` | Passive accessible indicator on eligible goal card; independent persisted toggle in More settings. Target cancellation cannot change it. |
| Selected route | `ActivityFlowView+GoalEditor.swift` | Compact name/distance details and Reverse/Change/Remove controls. Removal/change dismiss details first. Authoritative route distance and workout targets stay separate; distance mismatch/loop advice uses the same threshold and small units. |
| Route plot | `ActivityMapSurface.swift`, `RouteDirectionMap.swift` | Today-only action-colored5dp line with8dp white casing, directed chevrons with a128-sample pool and12-mark/70dp-spacing cap, endpoint avoidance, green runner start and checkered finish. A loop within20m has one start/finish pin. Reversing updates geometry and marks. Route fitting accounts for both measured top control clusters plus their existing top inset and the measured bottom summaries; late user location cannot replace route framing. |

## Behavior preserved

- Route attachment never rewrites goal values, authored workout targets or phase details. Existing accepted route snapshots and offline selection remain unchanged.
- Per-sport goal drafts, persisted audio/options, recorded-session launch context, planned workout navigation, caches and account isolation remain in place. No backend/iOS changes or storage migration.
- The native Android modal chooser/dialog replaces the corresponding iOS sheet/popover. Map providers and system materials differ between platforms; the bounded Samsung checks below do not establish paired iOS pixel parity.

## Verification and remaining evidence

- Build: `JAVA_HOME=/Library/Java/JavaVirtualMachines/openjdk-17.jdk/Contents/Home ANDROID_HOME="$HOME/Library/Android/sdk" ./android/gradlew -p android :app:assembleDebug --max-workers=2 --no-parallel`.
- Static: `python3 scripts/check-design-system.py --base 0865be93` and `git diff --check`.
- Independent GPT-6.1 Sol / Medium UX QA reviewed application revision `fd7f9c43` and returned `Incomplete`: no unresolved actionable findings remain in the inspected source and Samsung evidence, while the broader checks below remain unperformed. Source and compilation alone cannot establish runtime or pixel parity.
- Physical Samsung source revision `4e0ba36b` exposed a distance-format placeholder defect (`5.0 5.0`) and a hidden unit on the blank/unfocused Custom field. The follow-up uses explicitly indexed numeric/unit arguments in all three locales and an always-visible trailing unit slot. Evidence: `/tmp/android-today-parity-evidence/distance-editor-4e0ba36b.png`; the corrected units were verified on the same phone at `f2586a17` (`/tmp/android-today-parity-evidence/distance-editor-f2586a17.png`).
- A fresh route attachment at `f2586a17` placed its northern extreme behind the top controls (`/tmp/android-today-parity-evidence/route-fit-f2586a17.png`). The follow-up measures the actual top control heights and supplies top map content padding, retaining the existing route-fit margin and bottom padding. At `fd7f9c43`, Debug assembly passed, the APK installed successfully and the app launched. After a fresh launch → Run → Route → Saturday Morning Run → Use, without map gestures, the full northern route extreme remained below the top controls and both endpoints remained above the summary cards. Evidence: `/tmp/android-today-parity-evidence/route-fit-fd7f9c43.png`.
- Physical Samsung checks observed Free’s Set goal entry and the mode chooser; corrected Distance preset units and the visible Custom-field unit; selecting a preset then Cancel preserved the committed 10 km goal. Attaching a 20.5 km route kept that 10 km goal unchanged, and Reverse swapped the route endpoints. These observations cover the exercised states only.
- Still unverified: paired iOS runtime/pixel parity; other font sizes, narrow layouts, themes and locales; TalkBack; offline/cache behavior; weight-profile server save/failure/resume; and keyboard reachability/dismissal. Route Remove/Change and other route/target combinations also require separate checks.
- No test suite, simulator or emulator checks were requested or run.

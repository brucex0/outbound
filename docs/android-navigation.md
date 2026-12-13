# Android Navigation Ownership

Open when adding a destination, changing a link/notification entry point, or investigating Back/restoration behavior.

## Contract

- Always navigate with the entity ID (plus bounded context). The destination resolves that ID from its account-scoped cache first, then refreshes from the network; it never requires an object or selected state supplied by its caller. Persist a newly fetched snapshot for later offline/restored entry.
- Push the requested page directly over its actual caller. Do not insert or render a tab/list as a host for an entity page.
- Toolbar Back and system Back pop the same destination; neither switches a detail into a list.
- Social, Today, Plan, and Me are singleton tab states within one `app_shell` destination, never stacked routes. Selecting a tab replaces the selected tab in place; system Back at any tab root leaves the app. Detail pages stack above the shell, hide the primary toolbar, and return to the selected tab with its saved list state.
- A cold link uses the shell's normal launch/restored root as the fallback caller; it does not manufacture Social, History, or a route-library entry.
- Pickers, comments, photo/share previews, confirmations, Group creation/composition, and Today route selection are explicit contextual flows. They may preserve their real owner underneath, but cannot serve as implicit anchors for external detail entry.

## Implementation

- `MainActivity` uses `singleTask` so launcher, link, and callback intents reuse the existing shell through `onNewIntent`. Assistant destination actions dismiss the assistant in the shell, ignore repeated outgoing taps, and reuse the current tab when it already matches. Tab switches update the shell’s saveable selection, with per-tab saveable UI state and shell-scoped ViewModels. All tab handoffs (toolbar, assistant, reminders, recording completion/exit, and route selection) use `selectTab`; none navigate to a tab route.

- Every detail close/replacement requires its exact captured back-stack entry to remain current. Repeated or asynchronous callbacks from an outgoing page cannot dismiss its caller or replace a newer instance of the same route, including invitation resolution, scanner results and route deletion. Explicit tab selection repairs an empty/missing shell; Companion and recording entry points ensure the shell exists before reading its shared Today model. Companion activity preparation dismisses and opens recording in one host-owned handoff. Recovery logs `restore_app_shell missing_root` without user data.

- Scheduled activity invitation acceptance opens the accepted event’s ID in the existing activity detail above the actual caller. Keep the explicit Join and share consent and adhoc routing unchanged. The consent coroutine uses `Dispatchers.Main.immediate` so post-network state writes, ownership/account rechecks, navigation and submission cleanup remain on the UI thread; the network adapter remains suspending. Repeated top destinations use `launchSingleTop`.

- Active-session navigation projects the session account as well as its status. Auto recovery and explicit preparation/entry refuse a different account’s active snapshot, return to the safe shell, and leave that service/journal untouched. Active-session recovery enters recording once when the session becomes available. It does not redirect intentional navigation to Companion or push a duplicate recording above an existing recording entry; explicit return remains available.
- Pending idle recording setup is activity-owned by `PendingRecordingLaunchViewModel`. Saved state contains a UUID only; an account-checked atomic snapshot in app-private `noBackupFilesDir/pending-recording` contains the full launch (including route geometry) and expected suggestion. Restore finishes before recording configures. Exit, accepted start and account changes invalidate pending state; the active-session journal remains the live-session owner. Failed/missing pending restore closes safely instead of configuring a default workout. Writes run on IO and validate the requesting entry/account before and after preparation.
- Planned-start validation compares the exact expected `ActivitySuggestion` with the configured canonical shell Today model, preserving same-ID prescription changes across recreation. Companion and recording configure that shared model even when a restored shell has not rendered. Start analytics keep their existing acceptance boundary; lifecycle restores and stale callback rejection add no personal-data events.
- Route selection mode, sport and distance are bounded destination arguments. A browsing library never inherits another picker's selection context; host Back works during the remote map-gate loading state. Tab selection discards contextual entries with their own context, while explicit Use still commits selection and Cancel preserves it.

- `android/app/.../AppDetailRoutes.kt` owns route patterns and encoded route builders. Navigation arguments contain identity plus bounded source/mode values.
- `PlainstrideApp.kt` registers pages and dispatches in-app, notification, connection-link, and Group-invite entry points to those routes. `MainActivity` consumes notification intents and saves only pending links across recreation, preventing a consumed launch link from being replayed above a restored nested page. The inbox has no competing automatic deep-link handler.
- Me connection avatars open the tapped person’s ID-based profile directly; Back returns to Me. The Connections heading’s `All` action opens the full list. The preview requires an explicit profile callback so it cannot silently route avatar taps to the list.
- Connections is a reusable destination, not a Social-hosted dialog. Me, Social, Trusted Contacts, and notifications open the same page with the corresponding `connections_opened` entry source. QR scanning and personal QR navigation preserve Connections as their real caller.
- Personal activity History is a list destination. Server-only activities retain a known local identity or use their server ID when no client activity ID exists, including activities from other supported sources. `ActivityDetailDestination` loads by local/client or server ID and returns directly to its caller; loading it does not emit `activity_history_opened`. Missing local activities can fetch by server ID without loading History.
- Social post, profile, Group, event, and invitation pages use destination-scoped ViewModels. A profile loads by person ID or opaque connection code. Search/feed/contact taps persist their already-exposed share-safe preview in the account cache (`social.profile-preview/<personId>/und`) before navigating. The current profile API refreshes basic identity and connection state for self, accepted, pending, and unconnected people; cached previews preserve offline/restored presentation. Recognitions remain subject to the backend's connection/privacy rules. Opening a nested activity/profile/event does not clear the calling destination's state.
- Events, Groups (including invitation context), invitations, posts, and connection-code previews use account-cache snapshots under `social.detail.*`; profile snapshots remain under `social.profile-preview`. Cached content renders while HTTP refresh runs. Known forbidden/not-found responses clear visible content; transient failures retain a usable cached page.
- Group invitations resolve to the canonical Group page with an invitation ID; Group-invite token resolvers replace themselves with the Group route. Event invitation actions remain on their independent destination.
- Community route detail loads by route ID, using an account-scoped cached snapshot for offline fallback. Imported routes are stored in the existing account cache under `routes.imported/library/und`, remain device-local, and resolve by their `import:` ID. Existing account-cache cleanup removes these rows alongside other account caches; no Room schema change or migration is required.
- Route-detail `Use route` selects the route and direction, then switches to the existing Today root with its map and launch dock. It preserves per-tab UI state and does not restore a nested Today detail stack or start recording automatically.
- Route library screens only browse/select; they navigate to the shared detail page. Today retains its explicit selection mode. Successful bookmark/removal refreshes the source library; deletion returns to the real caller.
- Safety/live and informational notification details resolve their route ID independently. Informational inbox snapshots use `inbox.detail/<id>/und`; live follower and Group-run snapshots remain bounded in memory, without adding persistent location storage. Viewing a Group-run does not replace another active participation, and its leave action addresses the viewed session. Group-run links render the session alone, without Safety settings as a host. These details carry their kind/ID in the back stack rather than shell selection variables. Warm/cold `group_run` links use the same live-group destination as inbox taps.

## Plan Tab

- The shell reserves Scaffold’s measured bottom-bar padding for Plan, including system-bar clearance. Embedded plan and recommendation pages scroll within this viewport; they never need a duplicated dock-height constant. Map-led tab overlays retain their existing layout.
- The shell-scoped TodayViewModel shares canonical planning data, but owns separate recommendation presentation state for the embedded Plan tab and Today’s explicit More Plans dialog. Opening the Plan browser cannot set Today’s modal-open flag. Per-tab saveable scroll state and recommendation selection survive tab switches; explicit change-plan dialogs still return to their actual caller.
- Manual checks: with no active plan, scroll the final Plan recommendation clear of the dock, switch to Today and back, and confirm Today has no unsolicited More Plans page. Repeat with an active plan; explicit Change plan, recommendation details, Done and system Back must retain their existing return behavior. Include gesture/three-button navigation, large fonts and a narrow screen.

## Today Action Rail

- Today’s Stretch action opens `stretch?source=today` over the shell; standalone callers use the same route with `source=standalone`. No activity ID or saved recording is required. Back/close returns to its caller, and active playback uses the shared end confirmation.
- Routine choices, instructions and options are contextual sheets owned by the stretch destination. The editor remains a contextual full-screen dialog. Post-save stretching remains inside its recording completion owner so Share/Done retain their original saved-activity handoff.
- Run together opens the group-run setup controls from Safety in a dedicated destination above Today. Visible and system Back both return to Today. Opening the destination does not create a room, join a room or share location.

## Diagnostics And Analytics

- Unavailable entity pages retain Back and retry; they do not silently redirect to a host page. Handled load failures log operation, exception/API category, and available HTTP status without entity IDs, user data, URLs, or tokens.
- Existing activity, profile, connections, Group, event, invitation, and route action events retain their privacy-safe properties. Profile/detail loading does not emit Social-tab or History exposure events.
- `route_detail_opened` records only `source_type=community|imported` and `result=success|failure`; no route identity, name, geometry, or location is recorded.

## Verification Matrix

Use manual UI checks; do not run the test suite without an explicit request.

| Entry | Required return behavior |
| --- | --- |
| Switch Social / Today / Me repeatedly, then system Back | Leave the app in one press; no previous primary tab |
| Me / Today / Social → Companion → Open Me (including repeated taps) | One Me tab; Back never reveals a duplicate Me or Companion; launcher/link reentry retains one shell activity |
| Me → Connections (All) → system/toolbar Back | Me in one step; Social/Me tab presses still work |
| Trusted Contacts → Connections → Back | Trusted Contacts; no Social entry |
| Social Feed/People → profile → post → Back → Back | Same profile, then original tab/list position |
| Connections → profile → post → Back → Back | Same profile, then Connections with its query/position |
| Me recent activity → detail → Back | Me; no History page |
| History → detail → Back | Original History position |
| Inbox → activity/post/profile/event/Group/invitation → Back | Inbox; no synthetic Social/History entry |
| Cold/warm connection and Group invite links | Requested target; no inserted Social entry |
| Social Routes / Me My Routes → route detail → Back | Actual originating library and scroll/filter state |
| Social Routes / Me My Routes → route detail → Use route | Today map shows selected route and direction; Change/Remove available; recording waits for Start |
| Imported route → detail → Back / delete | Actual library; deleted import removed from library |
| Connections → QR / scanner → profile → Back | Actual previous page; no hidden Social host |
| Event/Group → nested event → Back | Same original detail, including its local state |
| Process recreation while on profile/activity/route/event/Group | Identity restored from route arguments; finite unavailable/retry state if data cannot load |
| Offline cached detail / unavailable or revoked target | Cached content where available, otherwise actionable retry and Back |

Build verification: `./gradlew :app:assembleDebug :app:compileReleaseKotlin` from `android/`. Record actual device checks and remaining gaps with the change; build success alone does not establish navigation or visual correctness.

## Verification Record — 2026-10-30

- Build-only checks: debug APK assembly and release Kotlin compilation; no test suite was run.
- Samsung phone, existing debug account: a warm Connections link over Me returned to Me with system Back; a contact profile returned to Connections with system Back; an unavailable profile returned to its Connections caller with the search state retained.
- Source review additionally covered canonical route registration/builders, direct inbox/link dispatch (including Group-run parity), local/server activity-ID lookup, destination-scoped nested state, pending-link recreation handling, cached/uncached route loading, summary-to-detail geometry retention, imported-list order retention and persistence-result analytics, exact invitation-ID forwarding, and share-safe pending/unconnected profile previews.
- The final preview-cache change was build-verified; it was not rechecked on device. Populated nested profile → activity returns, valid Group/event/invitation/live flows, route import/detail/deletion, process-death and offline recovery, locale/font/TalkBack presentation remain manual checks. Device interaction was stopped when the phone state changed during verification.

## Automated Navigation Regression Tests

Run only when tests are explicitly requested, on a dedicated running emulator:

```sh
ANDROID_SERIAL=emulator-5556 ./android/test-navigation.sh
```

- `navigationTest` is a separate `com.plainstride.outbound.navigationtest` APK using device-local HTTP fixtures at `127.0.0.1:18787`, synthetic credentials, its own Room database/preferences, and disabled Firebase/billing configuration. Test setup checks that package and endpoint before clearing fixture data. No production account or backend is needed.
- `NavigationInteractionTest` exercises the real app graph, callbacks, destination ViewModels, Room, and HTTP: Me/Connections/tab responsiveness, search query retention, profile → activity nesting, toolbar/system Back, warm/cold links, Group invite replacement, recreation, cached/network detail lookup, offline content, denied/missing entities, informational inbox detail, imported-route deletion, and the viewed Group-run leave action.
- The runner also runs the existing profile control tests for Connect/Sent, incoming Accept/Decline, disconnect confirmation, and processing-state controls. It requires an explicit emulator serial and checks instrumentation output because `am instrument` can exit zero on test failure.
- Recreation coverage uses `ActivityScenario.recreate()`; full OS process death, production realtime transport, map rendering, and real camera/file pickers remain separate device/manual checks.


## Verification Record — Cache-First Follow-Up

- Dedicated API 37 emulator: 21 navigation/lookup interaction tests and 5 existing profile-control tests passed using `android/test-navigation.sh`.
- Final activity identity refinement: cached and uncached server-ID cases rerun, including refresh without a client ID preserving one existing local record.
- Debug APK assembly and release Kotlin compilation passed. `bash -n android/test-navigation.sh` and `git diff --check` passed.
- No physical-phone or production-data interaction. Full process death, production realtime, camera/file-picker UI, and map rendering remain unverified by this fixture suite.


## Verification Record — Me Avatar Profile Follow-Up

- Three affected app navigation tests passed on the isolated emulator: avatar → cached profile while HTTP is blocked → recreation → system/toolbar Back to Me; `All` → Connections with responsive tabs; Connections search → profile/activity with query retention.
- Navigation fixture APK assembly, instrumentation compilation, and release Kotlin compilation passed. Avatar taps now record `me_destination_opened` with `destination=connection_profile`, followed by the existing profile-open event with `entry_source=me_preview`.


## Verification Record — Route Selection Handoff

- Three focused `NavigationInteractionTest` cases passed on the isolated Pixel 10 emulator: Social community route → Today in reverse → explicit Start with cycling type and canonical latitude/longitude order; forward selection → Change → Close retains the route; imported route → Today → Remove retains the device-local import without a route-detail network request.
- Assertions cover the Today route card, selected direction, Change/Remove controls, absence of standalone setup, and recording configuration only after Start.
- Fixture app and instrumentation APK assembly passed. Map tile/polyline rendering, GPS acquisition, live recording, full process death, and altitude handling are outside these tests.

## Verification Record — Assistant Shell Reuse

- Source review: opening the current tab only dismisses Companion; switching tabs uses the existing saved-tab navigation; settings still requests Me settings; music/history/health keep direct navigation. Repeated outgoing navigation taps are ignored.
- `MainActivity` now reuses the existing task instance for external reentry; pending-link handling remains in `onNewIntent`.
- Build-only verification: debug APK assembly and release Kotlin compilation. No test suite was run. Physical-device Back behavior, repeated taps, saved-tab restoration, and launcher/link/OAuth reentry still require manual verification.

## Verification Record — Singleton Primary Tabs

- Debug APK assembly and release Kotlin compilation passed; no test suite was run.
- Samsung SM-S901U1: Today → Companion → Open Me, repeated Companion → Open Me from Me, then one system Back returned to the launcher. Social and Today root Back also returned to the launcher.
- Me → Social → Me retained the scrolled Me position. Me → My Routes → system Back returned directly to the same scrolled Me page.
- Source review covered all primary-tab handoffs, saved selection/UI state, shell-owned ViewModels, and unchanged ID-based detail routes. Full process death, notification reentry, recording save/exit, and route-detail Use route were not exercised on device in this change.

## Plan tab and planner parity — 2026-11-28

- Social, Today, Plan, and Me are singleton shell tabs. Me Current focus, Today plan management and assistant Plan navigation select the existing Plan root. Root Plan has no Done action; workout details, recommendation details and adjustment editors are contextual pages with Back/Done returning to that root.
- Plan uses the shared issued schedule, past-week disclosure, completion association, benchmark and event-goal controls. A cached/active plan remains manageable while refreshing; a non-authoritative plan state remains a syncing/retry page; authoritative no-plan opens the embedded picker. Selecting a recommendation opens a contextual detail page and preserves the recommendation list on dismissal.
- Today’s left launch control toggles adaptive AI Coach for running, with the existing persisted choice and configuration analytics. The duplicate More-menu coach toggle is removed; the companion launcher retains assistant and notification/inbox behavior. The second navigation slot (Today/Start) and the sport selector share the absolute screen center. Navigation uses the iOS 52dp slot/5dp inset geometry; launch More reflows below the five centered 48dp targets on narrow screens.
- The planner’s My routes flow embeds the actual route library, with discovery/search, nearby, filtering, import, details, direction, removal and an explicit selection draft. It disables nested Find a route. Cancelling returns to the existing planner draft; only explicit Use/Remove changes the attached route. Attached canonical routes reopen as the selected preview without locating or generating again.
- Build-only validation: debug APK assembly and source/diff/design-system review. No tests, emulator, simulator or runtime UI checks were requested. Device interaction, process recreation, backend preview/apply responses, offline rollover, themes, large text and TalkBack remain unverified until exercised.

## Navigation lifecycle regression checks — 2026-12-04

- Debug APK assembly, release Kotlin compilation, navigation fixture APK and instrumentation compilation passed. Design-system added-line check and scoped diff check passed.
- Nine selected `NavigationInteractionTest` cases passed on an isolated API 37.1 emulator with synthetic local HTTP/account data: `meTabsRemainResponsiveAfterRepeatedCompanionDismissal`, `idleCompanionCyclingSetupSurvivesRecreationWithFreshModelsWithoutRecording`, `pickerLoadingBackDoesNotTurnMeLibraryIntoSelectionMode`, `blockedInviteCannotReplaceNewerWarmLink`, `shellNavigationRejectsStaleEntriesAndRepairsMissingRoot`, `syntheticActiveSessionAllowsCompanionAndExplicitReturnWithoutDuplicateRecording`, `freshPendingOwnerRestoresLargeCyclingRouteAndExactPlannedPrescriptionWithBoundedSavedState`, `obsoletePreparationCannotReplaceCurrentSnapshotAfterDiskWrite`, and `freshCanonicalTodayModelRejectsSameIdChangedRestAndMutatingPrescriptions`.
- Actual app checks cover repeated Companion system/toolbar dismissal and responsive Me/Social tabs; a 12 km idle cycling setup restored with a fresh Activity/Navigation model store; system Back during a blocked map gate followed by ordinary Me route browsing; and an old blocked invite resolution preserving a newer warm event. Screenshots were captured and inspected. No Start action or real recording was issued.
- Owner checks cover one-shot synthetic recovery, exact same-route instance rejection/replacement, foreign-account automatic/explicit entry refusal, a 40,000-point route plus exact planned prescription restored into a fresh owner, a saved-state Parcel below 512 bytes, cancelled initial read retry, stale write rejection and canonical same-ID prescription/rest/mutation validation.
- The controlled-clock fixture stalled inside `ActivityScenario.launch` before its first draw; an instrumentation-only lifecycle/pre-draw listener releases the window hold so test code can advance frames. The production app's own readiness predicates still run (both were ready in the passing screen checks). This fixture does **not** verify the production first-draw hold itself. Real process termination, GPS/service start, recording completion, TalkBack, large text and additional themes remain outside these checks; no full suite ran.

Run a named bounded check only on an isolated emulator after assembling/installing the `.navigationtest` app and test APK, for example:

```sh
adb -s emulator-5580 shell am instrument -w \
  -e class 'com.plainstride.outbound.NavigationInteractionTest#pickerLoadingBackDoesNotTurnMeLibraryIntoSelectionMode' \
  com.plainstride.outbound.navigationtest.test/androidx.test.runner.AndroidJUnitRunner
```

### Samsung manual smoke (preserve app data; do not start an activity)

1. On Me, open Companion and close with system Back; repeat with Close. Tap Social → Today → Plan → Me and confirm each responds.
2. Ask Companion to prepare a 12 km bike activity. Confirm idle distance setup, rotate/recreate, and confirm the same distance; close without pressing Start.
3. From Today open Route, press Back promptly during loading, then open Me → My Routes. Confirm ordinary Nearby/Saved browsing, then Back to Me.
4. Open a harmless detail/link above Me and press Back; confirm Me is the actual caller. At a root tab, system Back should leave the app.
5. If a real active session already exists, open Companion from recording and return using Back; confirm one existing recording page. Do not create a recording solely for this smoke check.


## Planned invitation regression

- `NavigationInteractionTest#scheduledInvitationOpensDetailAfterConsentAndBackReturnsToCaller` uses the real app graph and a synthetic loopback invitation: no acceptance before explicit consent, the accepted event outside Upcoming opens with its exact title, and system Back returns to Me with Settings available.
- The fixture captures `public-routes-scheduled-invitation-detail.png` and `public-routes-scheduled-invitation-back.png` in the `.navigationtest` app’s external files directory. Run only this named case with the bounded instrumentation command above.
- The pre-navigation failure was a main-thread lifecycle violation after the suspending HTTP callback; ActivityScenario teardown then reported a secondary invalid lifecycle transition. Inspect the original exception before teardown when diagnosing navigation fixture crashes.

## Connections in page headers

- Only the signed-in Today, Social, Plan and Me root headers explicitly render `ConnectionsAction` supplied by the app host. Plan opts in for active-plan, no-plan and loading roots through an empty-by-default header slot. Native Material bars and shared Plan pages do not add the action implicitly; pushed pages, group creation/planned activities, dialogs, sheets, recording and review retain their own contextual controls.
- Today order is Connections, weather, inbox, rail toggle. The weather place label collapses when the trailing cluster needs room.
- Empty opens Add connection; one opens its details; multiple opens a native dropdown with every connection and Add connection. Picking one updates the focused provider icon and opens details without disconnecting other sources. Focus and presentation are account-scoped.
- The app-scoped owner refreshes on foreground and Wear capability changes, retains useful data on failure and validates the account request before publishing. Capability `plainstride_watch` identifies the actual Plainstride companion; matching updated phone **and Wear APKs** are required. Paired nodes lacking that capability are not advertised as Plainstride watches. Unreachable declared companions remain listed as Unavailable; reachability does not promise sensor access.
- The shared Garmin icon uses the unchanged, original-color [official Garmin Connect tile](https://developer.garmin.com/brand-guidelines/connect/) bundled as `drawable-nodpi/garmin_connect.png`, at the existing 24 dp size in the toolbar, dropdown and detail dialog. Its accessibility name and account-sync behavior are unchanged.
- Health Connect appears only when a requested permission is granted. Setup/manage reuses existing permission education. Garmin uses authenticated read-only status without an iOS capability header; an already-linked account is shown as Account sync. New Garmin linking and activity import remain unavailable on Android. Account sync is never described as a live watch link.
- `connections_action` records only bounded action/provider values through the existing privacy-filtered analytics owner. It contains no device names, node IDs, health samples or account contents. Diagnostics contain only operation/status/error category.
- Bounded DEBUG fixture: launch MainActivity with `--ez debug_connections true`. It renders the production presentation with 0/1/4 synthetic entries and no network, account, health or recording access. `GarminConnectionStatusTest` checks linked/unlinked responses and absence of the iOS capability header. Report actual device/emulator coverage separately.

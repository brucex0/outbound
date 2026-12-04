# Android icon parity

Open when adding or changing Android product icons, or reviewing icon parity with iOS.

## Semantic contract

Use Android-native Material vectors for the same concept as iOS; do not embed SF Symbols artwork. `PlainstrideIcons` in `android/core/designsystem` owns the recurring Plan, Routes, RoutePath and Cheer concepts. Callers retain localized accessible labels, sizes, action handlers, selection cues and semantic tint. Pure icon changes reuse existing analytics; they introduce no new interaction or event.

| Role / entry point | Current iOS reference | Android choice / audit outcome |
| --- | --- | --- |
| Plan tab and Today Planned selector | `text.book.closed` | `PlainstrideIcons.Plan` is an original outlined textbook with cover text, a spine, and a page edge. Calendars remain for dated schedules. |
| Me root tab | `person.crop.circle` in `SimplifiedAppShell` | Outlined `AccountCircle`; replaces standalone `Person`. Person silhouettes remain for people/avatar concepts. |
| Routes launch control | `map` in `ActivityFlowView+LaunchControls` | Shared `Routes` → outlined `Map`; replaces the path icon. Map views and route-library entry points continue using map symbols. |
| Find a route / path geometry / generated private route | `point.topleft.down.to.point.bottomright.curvepath` in `CommunityRouteViews` | Shared `RoutePath` → outlined `Route`; replaces generic chart `Timeline` for non-loop rows. Generated private rows use path, rather than the imported-file glyph. Route previews/publishing retain Material `Route`. |
| Loop shape / route reverse / recenter | `arrow.triangle.2.circlepath`, `arrow.left.arrow.right`, `location.fill` | Retain `Cached`/`Sync`, `SwapHoriz` and `MyLocation` for their distinct roles. A navigation bearing arrow is not a route-library icon. |
| Imported route / import action | `square.and.arrow.down` in `CommunityRouteViews` | `FileDownload`; replaces `FileOpen` on actions and imported rows. Generated rows remain distinct. |
| Cheer invitation on Today and live recording | `hands.clap.fill` in `ActivityFlowView+LaunchControls` | Shared authored `Cheer` clapping-hands vector; replaces heart on Today and microphone in recording options. Existing selected recording checkmark remains. |
| Feed/group Cheer reaction and acknowledgement | `heart`/`heart.fill` in `SocialHomeView`; `heart.fill` in `GroupViews` | Retain unselected/selected hearts, acknowledgement heart and existing state/error tint. These differ intentionally from the invitation glyph. |
| Record/send a voice Cheer | `mic.circle.fill` / `waveform.circle.fill` in `LiveCheerView` | Retain microphone / stop controls and waveform metadata. They describe audio recording, rather than inviting supporters. |
| Goal modes | `list.bullet.clipboard`, `flame.fill`, flags and duration/distance semantics in `ActivityFlowView+GoalEditor` | Workout → `Assignment` clipboard (was `Checklist`); distance → `Straighten` ruler (was `Route`). Keep infinity/free, timer, flame/calories and flag/race. |
| Empty activity history | `figure.run.circle.fill` in `ActivityDetailView` | Runner replaces route-path glyph; activity history includes indoor and non-route activities. |
| Expand/collapse workout summary | Native chevron affordance | Material `ExpandMore` / `ExpandLess` replace font-dependent `⌄` / `⌃`; existing parent localized name is preserved. |
| Today activity rail | `figure.flexibility`, `camera.fill`, twin `figure.run` | Stretch uses `PlainstrideIcons.Stretch`, an original Android vector of the iOS side-lunge pose. Photo uses `PhotoCamera` until capture, and Run together pairs two Material runner silhouettes. Social Groups retains its people glyph. |
| Notification Center | `NotificationCenterIcon` | Shared 24 dp Material bell and red/white badge. Each tab owns its count cap and localized description. |

## Audit coverage (2026-11-28)

Source inspection covers every production `src/main` Kotlin file, Android resource XML and drawable/mipmap source in the phone and Wear modules. Searches include `Icons.*`, `Icon`/`Image`, `painterResource`, bitmap/Canvas vector drawing, notification and manifest icon assignments, and Unicode symbol/emoji characters. Imports are not themselves rendered usages. Test fixtures are outside this production inventory.

The following table inventories every Material glyph name referenced in production source, grouped by owning module; filled/outlined/auto-mirrored variants share a semantic name here. Existing platform variants remain unless changed above. Shared catalog references are described above.

| Module | Material glyph names |
| --- | --- |
| `app` | `AccountCircle`, `ArrowBack`, `AutoAwesome`, `CheckCircle`, `Close`, `CloudOff`, `EmojiEvents`, `Favorite`, `Group`, `Groups2`, `Lock`, `MailOutline`, `PeopleAlt`, `Person`, `PlayArrow` |
| `core/designsystem` | `Book`, `ExpandLess`, `ExpandMore`, `Groups`, `LocationOff`, `Map`, `Route` |
| `feature/activity` | `Add`, `ArrowBack`, `CameraAlt`, `CheckCircle`, `Close`, `Delete`, `DirectionsBike`, `DirectionsRun`, `DirectionsWalk`, `Download`, `Edit`, `Hiking`, `KeyboardArrowDown`, `KeyboardArrowUp`, `Lightbulb`, `PhotoLibrary`, `Pool`, `Route`, `Share`, `Smartphone` |
| `feature/assistant` | `AutoAwesome`, `CalendarMonth`, `HelpOutline`, `Lightbulb`, `NearMe`, `Send` |
| `feature/community` | `ArrowBack`, `Bookmark`, `BookmarkRemove`, `Cached`, `Check`, `ChevronLeft`, `ChevronRight`, `Close`, `Delete`, `DirectionsRun`, `FileDownload`, `FilterList`, `Map`, `MyLocation`, `Search`, `Straighten`, `Terrain`, `Tune`, `WifiOff` |
| `feature/onboarding` | `ArrowUpward`, `AutoAwesome`, `Bolt`, `CalendarToday`, `CheckCircle`, `DirectionsBike`, `DirectionsRun`, `DirectionsWalk`, `Favorite`, `Flag`, `MonitorWeight`, `RadioButtonUnchecked`, `Sync`, `TrendingUp` |
| `feature/progress` | `Add`, `Archive`, `CheckCircle`, `DirectionsRun`, `ExpandMore`, `Landscape`, `Schedule` |
| `feature/recording` | `ArrowDropDown`, `AutoAwesome`, `CameraAlt`, `Chat`, `Check`, `CheckCircle`, `Close`, `CloudOff`, `DirectionsRun`, `ExpandLess`, `ExpandMore`, `Info`, `KeyboardArrowRight`, `Map`, `MoreHoriz`, `MyLocation`, `Pause`, `PlayArrow`, `SkipNext`, `Stop` |
| `feature/safety` | `ArrowBack`, `Delete`, `FavoriteBorder`, `Groups`, `HealthAndSafety`, `Mic`, `Notifications`, `NotificationsActive`, `PersonAdd`, `Share`, `StopCircle` |
| `feature/settings` | `AccountCircle`, `ArrowBack`, `AutoAwesome`, `CheckCircle`, `ChevronRight`, `DeleteForever`, `DirectionsWalk`, `Edit`, `EmojiEvents`, `EventAvailable`, `ExitToApp`, `HelpOutline`, `Link`, `Map`, `MilitaryTech`, `Notifications`, `PhotoLibrary`, `Policy`, `QrCode`, `Refresh`, `Replay`, `Settings`, `TrackChanges` |
| `feature/social` | `Add`, `AddCircle`, `AddLocationAlt`, `ArrowBack`, `AutoAwesome`, `CalendarMonth`, `CameraAlt`, `ChatBubbleOutline`, `Check`, `CheckCircle`, `ChevronRight`, `Close`, `CloudOff`, `DirectionsRun`, `DirectionsWalk`, `Eco`, `Edit`, `EmojiEvents`, `Error`, `Event`, `EventAvailable`, `EventBusy`, `Favorite`, `FavoriteBorder`, `FileDownload`, `GraphicEq`, `GroupAdd`, `Groups`, `LocationOn`, `Map`, `MoreHoriz`, `MoreVert`, `Notifications`, `People`, `PersonAdd`, `PersonAddAlt`, `Photo`, `Place`, `PushPin`, `QrCode`, `QrCodeScanner`, `Remove`, `Repeat`, `Route`, `Search`, `Send`, `Settings`, `Share`, `ShowChart`, `TravelExplore`, `WarningAmber`, `WbSunny`, `Wifi` |
| `feature/today` | `AccessTime`, `Add`, `AllInclusive`, `Assignment`, `AutoAwesome`, `Battery2Bar`, `CalendarMonth`, `Check`, `CheckCircle`, `ChevronRight`, `Cloud`, `Delete`, `DirectionsBike`, `DirectionsRun`, `DirectionsWalk`, `Edit`, `ExpandLess`, `ExpandMore`, `Flag`, `Healing`, `Hiking`, `LocalFireDepartment`, `MoreVert`, `Notifications`, `PauseCircle`, `PhotoCamera`, `RemoveCircleOutline`, `Schedule`, `Straighten`, `SwapHoriz`, `Sync`, `Timer`, `Verified`, `VolumeOff`, `VolumeUp`, `Warning` |

Coverage by surface: root/auth/rewards/notifications; onboarding and sport/goal choices; Today, scheduled workouts, plans and adjustments; community route library/import/details and planner; recording, camera, post-save feedback and stretch editor/player; activity history/detail/editor/share; progress/gear; Social feed, connections/QR, groups/events/themes and route previews; safety/live Cheer; Me/settings; assistant/music; Wear exercise actions/notifications. Health and live-coach surfaces otherwise use text controls; playback-service notification artwork is covered below.

### Non-Material sources and retained exceptions

- **Custom vectors/Canvas:** the new clapping hands is authored directly as a tintable 24 dp Compose vector. Shared route maps draw the animated runner, start runner, checkered finish, direction chevrons, participant initials/rings, and numbered planner markers. Keep their distinct geometry and semantic route/safety colors; these mirror iOS map roles without copying artwork. GroupMarkIcon's paired-people circle and Groups community mark remain distinct. Chart and celebration Canvas drawing is data/decoration, rather than navigation glyphs.
- **Drawable assets:** audited all 12 phone app drawable/mipmap resources (fox launcher/adaptive/monochrome/splash and notification artwork), the shared assistant fox PNG, all 40 stretch illustration XML files plus the recording notification vector, and Wear's `ic_plainstride` vector. Stretch pose, mirroring and artwork fallbacks are instructional content and stay intact; fox assets are brand identity. Notification bell/recording marks and Wear branding follow Android status/launcher rendering requirements. Wear currently uses localized text-only exercise controls, so no missing phone icon is inserted into its round layout.
- **Unicode:** Today summary's text chevrons are replaced above. Keep arithmetic `−`, `×`, `≈`, `±`, temperature `°`, sender-to-recipient `→`, numeric/unit separators, and photo-order `↑`/`↓` in their existing contexts. Live Cheer delivery uses text `✓` and `❤️`; acknowledgement/response resources already include the localized heart in English, Spanish and Chinese, and are retained. No sport emoji or other static pictographic emoji appeared in production Kotlin/XML. Avatar initials, QR codes, downloaded/user photos, server text, and music artwork are content, not a static product icon catalog.
- **Platform equivalence:** Android `Share`, back arrows, overflow menus, imports/downloads, edit/delete, help/policy, QR/camera, microphone/media controls, notification, permission/offline/error, check/selection, calendar, weather, chart/reward, group/person and sport icons remain Material conventions. iOS equivalents are share-square, chevrons/ellipsis, pencil/trash, question/shield, QR/camera, mic/play/pause, bell, warning/Wi-Fi, checkmark/circle, calendar, cloud/sun, chart/medal, people and figure symbols. Run/walk/bike/hike/swim use corresponding figures. Shoes/treadmill/cadence keep the existing runner fallback where there is no close bundled Material shoe glyph. Assistant `NearMe` describes navigation capability; route controls use map/path instead.

## Verification and limits

- Build-only: from `android/`, `JAVA_HOME=/Library/Java/JavaVirtualMachines/openjdk-17.jdk/Contents/Home ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:compileDebugKotlin :wear:compileDebugKotlin --max-workers=2 --no-parallel`.
- Run `python3 scripts/check-design-system.py --base <commit-before-change>` and `git diff --check` before integration.
- Static review preserves labels/localization, accessible action names and selected state, existing 48 dp action targets, layout dimensions, tint, callbacks and analytics. The clapping-hands path can be inspected separately at 18/24 dp without treating that as screen verification.
- No tests, emulator runtime, phone/Wear installation, screen-reader navigation, light/dark theme rendering, narrow widths or large-font rendering were run for this audit. Compilation and a standalone vector preview do not establish runtime visual parity. Independent UX QA tracks its own exact revision and evidence under `docs/ux-qa.md`.

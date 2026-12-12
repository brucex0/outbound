# Design system

Read before changing iOS or Android UI. This is the entry point; [themes.md](themes.md) owns palette roles, appearance behavior, and theme verification. [activity-launch-live-ux.md](activity-launch-live-ux.md) owns launch/live controls.

## Implementation rules

- Reuse or extend shared components before creating feature-local styling.
- iOS: `ios/Outbound/Outbound/DesignSystem/OutboundDesignSystem.swift` owns `OutboundSpacing`, `OutboundRadius`, `OutboundPalette`, adaptive themes, cards, and primary buttons. Use semantic SwiftUI text styles. Read the reactive `outboundTheme` environment for theme-dependent rendering.
- Android: `android/core/designsystem/` owns shared Compose UI. Use `MaterialTheme.colorScheme`, `MaterialTheme.typography`, and `LocalPlainstrideThemeColors` for their intended roles. Keep palette definitions in `PlainstrideTheme.kt`.
- Do not introduce literal RGB/hex colors in feature UI. Semantic chart, route, sport, safety, or asset colors can be exceptions with a specific reason; never recolor destructive/warning meaning to match a theme.
- Avoid line separators and dividers in new or redesigned app surfaces; use spacing and hierarchy to group content.
- Prefer circular backgrounds for standalone icon-only buttons, with consistent visible size and at least 44 pt iOS / 48 dp Android touch targets. iOS uses `OutboundIconButtonStyle` to retain the shared palette and interaction states. Icons embedded in a shared search/input pill and native toolbar/menu controls follow their containing control or platform style. Text actions retain their documented surfaces. Apply this preference within the scope of each change.
- Buttons are content-sized by default, including primary actions. Use full width only for an explicit layout need; preserve accessible hit targets without stretching the filled visual.
- iOS bordered buttons use `.buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))` to match the shared primary button's control radius; avoid the smaller implicit system radius. Apply minimum touch-target height to the button, outside its label, so native padding does not inflate the visible control.
- Text/menu actions must accept taps throughout their allocated label row, including transparent spacers and padding. On iOS, apply `.outboundTapTarget()` **inside** a `Button`, `NavigationLink`, or `Menu` label after its layout modifiers; it supplies a rectangular hit shape and a minimum 44 × 44 pt target without making compact controls full width. For an existing full-row action, keep its expanding frame/spacer inside that label. Never put one hit shape around a container with several independent actions. Keep native menu items native. Android Material menu items/buttons already own their padded target; custom rows must put `clickable` on the whole row and provide at least 48 dp.
- Preserve platform conventions and readable foreground/background pairings. Android has no shared spacing scale today; reuse existing shared components and keep feature dimensions consistent rather than inventing token APIs.
- Localize display strings and accessibility labels. Today uses icon-only circular launch controls and sport selectors with localized accessibility labels and state. Standalone setup and manual goal options retain text-only pills.
- Show transient API feedback in a toast owned by the screen or sheet. Keep it clear of the triggering control and other actions. Preserve the page layout and tap targets while the toast is visible. Use inline feedback when the user needs a message to stay visible or take action.
- For contextual secondary actions beside a named item (such as Change plan and End plan), use compact neutral secondary buttons in a leading-aligned row below the item's name. Use a filled native or shared primary button for the main next step. Avoid text-link styling for product actions; use the documented neutral or action foreground/surface pair and semantic destructive color for destructive actions. Preserve at least 44 pt on iOS and 48 dp on Android touch targets. Let labels wrap and the row reflow naturally for large text, narrow screens, and longer translations. Use a full-width primary next step only when the layout explicitly needs it.

## Simple UI defaults and references

- Give actionable screens/states one clear primary action when a next step is needed. Keep secondary actions compact, reveal advanced options when needed, and use short contextual copy only when it helps a decision or recovery.
- Name the exact good existing screen/component in the tiny task brief before implementation (`docs/agent-workflow.md`). Reuse documented patterns: `OutboundGoalPresetButton` / `OutboundGoalPresetFlow` for wrapping goal choices; the shared button catalog below for primary/secondary actions; the Plan Details action row for compact contextual actions. Inspect the relevant current implementation rather than copying an entire screen blindly.
- For genuinely novel screens/flows, make a quick visual sketch or native preview before substantial implementation. Preserve accessibility, localization, state semantics, and analytics while simplifying presentation; Spanish-specific checks remain paused.

## Simple selectors

- One-shot iOS action menus receiving observable-store updates reuse `StableActionMenu` or `StableLaunchMenu` (`Core/Presentation/StableLaunchMenu.swift`), as in workout completion and Social Create/Add. Both retain the same lifecycle-aware native button. While visible, the installed native menu and ordering are frozen; updates stage only the latest value snapshot, installed after dismissal for the next opening. No visible-menu replacement or keep-open action path is supported. Callbacks stay current and deferred dispatch revalidates the stable leaf ID and enabled ancestry against the latest snapshot. Use directional IDs when action intent changes (for example music Play/Pause); selection marks may change without changing intent. Keep section/submenu identity and cached template images stable. Scope high-frequency observation below a toolbar when it only drives content or refresh work.
- Interactive multi-select uses `AnchoredMultiSelectPopup` (`Core/Presentation/AnchoredMultiSelectPopup.swift`), as in Health Import. Its stable anchor privately owns presentation state; typed option IDs keep existing rows identifiable while selection and parent/store refreshes update content. A toggle changes domain selection only, never presentation identity or the presentation binding. The native SwiftUI popover retains outside dismissal and compact adaptation, with content-sized rows and a scrolling fallback. Accessibility text uses a wider below-anchor placement to avoid squeezing long labels into a side column; ordinary text retains native placement. Do not model multi-select as a keep-open native action menu. Ordinary select-and-dismiss native menus remain appropriate.
- Short fixed choice lists default to contextual native menus or popovers. When a reliable control anchor is unavailable, use a compact native action/confirmation dialog or content-sized alert.
- Let the choices determine popup size. Retain accessible touch targets, wrapping labels, and native scrolling for large text or longer translations; do not add blank filler, fixed tall detents, or a navigation shell for a trivial selector.
- Reserve sheets and full pages for substantive browsable content, forms, maps, and multistep flows. Dismiss a selector before presenting its chosen destination; Cancel, Back, and outside dismissal leave the underlying selection unchanged.

## iOS control contrast

- Use `OutboundButtonStyle(.secondary)` for secondary product actions and `OutboundButtonStyle(.primary)` for filled primary actions. Use `OutboundButtonStyle(.choice(isSelected:))` for native choice controls instead of expressing selection with an accent tint.
- `OutboundButtonStyle(..., compact: true)` opts a dense card control into shared foreground/surface rendering with no extra native padding. Its label retains a minimum 44 × 44 pt target and grows with content; pressed/disabled opacity and selected traits remain explicit. Destructive roles and quiet actions keep their existing renderers. Use only where the label already defines the intended compact layout; the default native renderer is unchanged.
- Secondary controls use primary ink on an opaque neutral system surface; filled/selected controls use the theme `actionColor` / `actionForegroundColor` pair. By default, the style delegates to native buttons for activation, control size, border shape, pressed and disabled treatment. Secondary neutral fill uses the native prominent renderer so a translucent accent wash cannot expose an unreadable hero background. Destructive roles retain their native semantic styling and requested prominence.
- Custom filled controls use the same action pair. Informative badges, initials, and glyph surfaces use primary ink with an opaque neutral surface, including when placed on hero cards. Accent is still appropriate for decorative marks, progress, borders, navigation tint, and theme previews; do not put accent text on an accent wash or assume white is readable on every action fill.
- Keep existing layout, labels, actions, and selection cues; continue to use checkmarks/selected accessibility traits. This style-only correction reuses existing analytics events and does not add new product behavior or strings.

### Shared style catalog

| Button family | Use | Foreground / surface | Layout |
| --- | --- | --- | --- |
| `.primary` | Main next step | Theme action foreground / action fill | Native size/shape; `OutboundPrimaryButton` supplies compact or expanded layout when explicitly needed |
| `.secondary` | Supporting product action | Primary ink / opaque neutral surface | Native size/shape, content-sized by default |
| `.quiet` | Explicit text-only contextual action | Primary ink, or the containing hero card's foreground / clear | Compact semantic label, existing card alignment, minimum 44 pt target |
| `.choice(isSelected:)` | Single/multiple selection | Selected action pair; unselected neutral pair | Native shape/size; `OutboundGoalPresetButton` supplies capsule/checkmark/reflow/44 pt layout |

Destructive meaning is a native `Button` role, retained across these families. Toolbar items, menu contents, system links, and semantic state controls remain native. Today's explicit text-only card actions map to `.quiet`; this does not change their layout or navigation. Filled primary and pill layout wrappers consume `OutboundButtonKind`'s same surface/foreground resolver rather than defining competing styles.

`OutboundTextStyle` and `.outboundTextStyle(_:)` provide semantic Dynamic Type roles. Color is intentionally separate, so typography cannot overwrite a selected, hero, or destructive foreground. `outboundSurfaceForeground` supplies primary ink by default and the explicit hero foreground within companion cards; shared explanation prose and quiet actions consume that context.

| Text role | Semantic font | Use |
| --- | --- | --- |
| `.title` | Title 2, semibold | Page/content title below native navigation |
| `.sectionHeading` | Headline | Section title |
| `.body` | Body | Main reading content |
| `.supporting` | Subheadline | Supporting detail |
| `.caption` | Caption | Metadata and short context |
| `.metric` | Title 3, semibold, monospaced digits | Numeric summary |
| `.button` | Headline | Standard primary label |
| `.compactButton` | Subheadline, semibold | Compact action/choice label |

Use these roles for new shared/product text, retaining contextual emphasis where needed. Native navigation titles, native toolbar/menu labels, and intentionally specialized sport/recording metrics keep their platform or feature typography. Existing unrelated page text is not restyled in the contrast audit. Shared primary, choice and quiet labels plus representative touched launch/onboarding controls and plan/group supporting text adopt the catalog without changing their prior semantic sizes.

### Contrast audit coverage — 2026-11-26

- Source inventory covered native bordered/prominent styles and custom accent/action fills, accent washes, and selected foreground/background pairs throughout iOS Swift sources. Updated auth/onboarding and plan intake; Today/activity setup, goal/manual/photo sheets and launch controls; route planning and community route actions; plans/adjustments/completion and Progress; social/groups/connections; profile/avatar and companion/unread badges; live-session controls and saved-activity completion.
- Preserved explicit semantic effort, safety cheer, relay participation/sharing/challenge state tints, route/map start meaning, charts, decorative theme/hero gradients, root navigation tint, and diagnostic/fixture controls. The widget setup tutorial's fixed blue controls do not inherit gold tint. These exceptions are not a claim that every semantic palette has received a separate accessibility audit.
- Exact action-palette luminance calculations across all eight themes and both appearances give at least 5.07:1 for the black/white foreground selected by `actionForegroundColor`; white alone falls to 2.21:1. This checks opaque palette pairs only, not native rendering, materials, disabled opacity, or photography.
- Source review and the added-line design-system checker cover this change. Physical-device visual checks across themes/appearances, largest accessibility text and narrow widths, screen-reader behavior, and interaction/state flows remain unverified until checked on device. No simulator runtime or test suite is required or implied by this audit.

### iOS list hit-area audit — 2026-11-28

- Reviewed source inventories of navigation/profile links, tap gestures, row helpers and expanding action labels across Social/Groups, person pickers, notifications, Me/Progress/history, route and workout libraries, activity setup/music, import, onboarding and settings.
- Moved the external spacer into the profile label for Connections, People search/autocomplete and incoming-request cards. `SocialProfileLink` already applies `outboundTapTarget()` after its label layout; accept/decline/cancel and Review remain sibling actions.
- Added the shared rectangular target inside seven existing row labels: Cheer invitation picker, Strava import candidates, Apple Health import inbox entry, Me recent activities and private check-in, live Cheer settings, and onboarding event-date entry. Existing destinations, selection handlers, accessibility labels, localization and analytics are retained; no new event or personal-data property is needed for the larger hit area.
- Existing shared selection rows, notification actions, Cheers lists, scheduled workouts, music choices, Health import selections, route selectors and activity-history gestures already define their row hit shape. Card-backed links retain their filled label surface; native form/list links and toggles retain platform handling. Non-action metadata rows, compact standalone controls, and containers with independent avatar/profile or selection/actions are not converted into a single action.
- Source inspection and the design-system guardrail cover this audit. Physical-device taps through row whitespace, independent trailing actions, VoiceOver, narrow widths, large text, translations and light/dark themes remain runtime checks; no simulator or test suite was run.

## Android button contract and audit — 2026-11-28

- Keep native Material 3 `Button`/`FilledTonalButton`, `OutlinedButton`, `TextButton`, chips, segmented choices and icon buttons as the shared families. They own native shape, typography, pressed/disabled states and touch-target expansion. Do not replace them with feature-local renderers just to set padding. Preserve existing semantic/theme colors and destructive foregrounds.
- Standard actions retain native content padding. Compact bordered/filled product actions pair `PlainstrideButtonDefaults.CompactModifier` with `CompactContentPadding` (12 dp horizontal, 4 dp vertical). The modifier gives the visible surface a 36 dp minimum that grows with its content, while native Material reserves at least a 48 dp interactive layout target; visible insets and touch targets are separate requirements. Do not add `heightIn(min = 48.dp)` to these compact surfaces. Text-only full-row actions may retain their 48 dp row layout. Never remove the label's leading inset to align it with neighboring prose. Actions remain content-sized unless the containing form/card explicitly needs full width. Use wrapping labels and `FlowRow` for groups that must reflow.
- Source inventory covered 528 Material button/chip calls in 53 main-source Kotlin files: 66 filled, 82 outlined, 259 text, 104 icon, 15 chip and 2 segmented calls. Includes app/auth/rewards/reminders/debug harnesses; all phone features (onboarding, Today/plans/goal/route controls, activity/history/editor, recording/camera/stretch/feedback, route library/planner, Social/Groups, safety/Cheer, assistant/music, health, live coach, Progress/gear, Me/settings); shared design-system controls; and the two Wear actions. Search families: `Button`, `OutlinedButton`, `TextButton`, `FilledTonalButton`, icon-button variants, `SegmentedButton`, and chip variants. Reviewed explicit `contentPadding` overrides plus custom clickable/selectable/toggleable controls and small size constraints; this is source coverage, not device validation.
- Corrected Plan Details' zero leading inset for Adjust, Change plan, End plan and Race goal details; its action group keeps 8 dp between controls and reflows. Compact feedback and Progress choices, route-library actions and Group commitment choices share symmetric padding. Progress filters and commitment choices reflow rather than squeeze a fixed row. Removed the other zero-content-padding overrides (Group commitment choices and Social post author). Raised the explicit onboarding send, Social tab, route-library icon/action and Shoes targets to 48 dp.
- Intentional exceptions: native dialog/menu/toolbar controls and standard buttons retain Material defaults; dropdown menu items keep 16 dp horizontal/zero vertical content insets inside their 48 dp row. Social tabs use 2 dp insets to fit navigation labels, people previews use 3 dp horizontal insets around their 64 dp avatar/name content, and post-author/text-only contextual rows retain smaller insets without a surrounding border. Existing form/card submit actions may span their container. Assistant, safety and companion cards retain larger authored insets. Today popup menus use native rows and trailing selection checkmarks; sport/dock targets retain separate 48 dp circles, and floating assistant actions retain 48/56 dp surfaces. Recording Test Run speed/time controls retain compact 7–8 dp horizontal insets and native targets; camera/shutter/recording actions retain their specialized sizes and semantic colors. Wear uses native Wear Material round buttons and default size/padding, with no phone-style override.
- Labels, resources, selection/destructive meaning, callbacks and analytics are unchanged. No new product event or personal-data property is introduced for spacing/target changes. Source/diff and build checks do not establish Samsung rendering, light/dark theme contrast, narrow-screen/large-font/long-translation layout, TalkBack or runtime interactions; those checks remain outstanding until performed on device. No emulator runtime or test suite was requested.

### Compact Android controls follow-up — 2026-11-28

- The shared compact family now separates its 36 dp minimum surface from Material's 48 dp target. Applied to Plan Details actions, feedback choices, Group commitment counts, Progress filters, and planner distance/More/Use. Labels can wrap and grow; there is no fixed height or font reduction. Standard form submits, custom launch/recording controls, chips, toolbar/menu controls and the full-row route-library text actions retain their existing sizing.
- The planner header has an explicit 8 dp lower gap. Start search uses native Material 3 `SearchBarDefaults.InputField`, with a rounded filled container and no outlined box. Focus remains on the input itself; inline suggestions and the existing keyboard Search results picker retain their flow without expanding over the map. Query state, current location, localized labels and accepting-state guards remain intact.
- This is a sizing/presentation change using existing analytics callbacks; no new event or personal-data property is introduced. Source/diff checks do not establish device appearance, font scaling, translations, TalkBack, touch interaction or keyboard behavior. Those runtime checks remain outstanding; no emulator or test suite was requested.

## iOS popup stability audit — 2026-12-09

- Source inventory under `ios/Outbound/Outbound` covered 21 native SwiftUI `Menu` declarations (including the generic Progress wrapper), 4 popovers, 24 confirmation dialogs, 81 sheets, 18 full-screen covers, 18 alerts, 3 Photos pickers and 2 file importers. Existing UIKit-backed launch/action/voice menus were reviewed separately. Counts describe declarations, including DEBUG surfaces, rather than runtime instances. Search `Menu`, `.popover`, `.confirmationDialog`, `.sheet`, `.fullScreenCover`, `.alert`, `.photosPicker`, and `.fileImporter` for the reproducible inventory.
- The workout summary's indoor Edit actions now use `StableActionMenu`, preserving manual/camera/library eligibility, labels, native symbols, editing and draft behavior, and scan analytics. Its former raw menu lived in a view observing editor, scanner, auth and connectivity state. The bridge retains the native button and menu while unchanged action values are recomputed.
- The recording music menu and the three shoe selector entry points in `ActivityFlowView+LaunchControls.swift` / `ActivityFlowView+Sharing.swift` use the same bridge because their containing flow also receives recording/setup updates. Music preserves its disabled Skip action. Shoes preserve fixed order, native selection checks, section divider, latest shoe resolution, New Shoe destination and analytics. The shared item snapshot supports disabled actions and inline sections; default behavior of existing consumers remains unchanged.
- Remaining raw menu declarations: `ProgressView` filter wrapper; `TodayChangeSheet` goal/effort/reason (3); `StretchRoutineEditor` duration/actions (2); `NutritionBeta` entry actions; `Social/ActivityFeedView` post actions; `Domains/Social/SocialHomeView` post/comment/connection actions (3); `GroupViews` leave/member-management/Cheer actions (3); DEBUG auth persona and simulation-rate selectors (2). Draft selectors have local selection ownership and require no timer-driven menu changes. Social/Group/Nutrition actions still observe changing row/store data, so a concurrent feed refresh or row removal remains a source-level risk; no runtime stability claim is made for them. Their destructive roles, conditional permissions and picker semantics were preserved by leaving these implementations intact.
- Popovers retain stable state owners: launch route details/choices, planner waypoint identity and coordinated tooltip binding. Sheets/dialogs/alerts/covers retain explicit Bool/item presentation state and substantive destination content; native Photos/file importers retain their own presenters. The source audit found no equivalent timer-driven recreation requiring a mechanical replacement. An item being removed or an eligibility branch changing can legitimately remove its presentation owner; this audit does not guarantee every popup survives every navigation/data mutation.
- Bounded regression: `IndoorTotalsEditorUITests/testEditMenuSurvivesRefreshAndDispatchesEachDestination` mounts the real read-only menu, invalidates its parent every 250 ms, verifies dismissal/reopening and manual/camera/library dispatch, and retains screenshots. The DEBUG fixture has no account, persistence or scan-provider access. Device rendering, continuous frame stability, VoiceOver, large-text placement, real camera/library assets, music playback and the shoe entry paths require their own runtime evidence; source/build checks alone do not establish these.
- Presentation stabilization introduces no product action or analytics property. Existing selected-shoe, music and equipment-edit callbacks remain the action owners.

### Keep-open follow-up — 2026-12-12 (superseded)

- Re-audit of current iOS source before this fix found 17 raw `Menu` declarations, 6 explicit `.pickerStyle(.menu)`, 4 popovers, 25 confirmation dialogs, 84 sheets, 18 full-screen covers, 18 alerts, 3 Photos pickers and 2 file importers; no `.contextMenu` declarations. These are source declaration counts, including DEBUG, not runtime coverage.
- Apple Health Import was the only raw keep-open modifier and the only raw menu added since the previous audit. It now uses `StableActionMenu`; 16 ordinary raw menus remain. Their select-and-dismiss/one-shot semantics do not require this keep-open replacement. Data/eligibility changes can still remove Social/Group/Nutrition presentation owners; this audit makes no blanket stability guarantee.
- The first follow-up used a native keep-open action menu with visible-menu replacement. That approach did not isolate interactive selection from native menu lifecycle and is superseded by the presentation ownership change below. Its source/build checks did not establish visual stability.
- `HealthImportDuplicateUITests/testNarrowDuplicateReviewOverrideSkipAndReopen` now checks repeated toggles, two sports in one open popup, updated accessibility values, dismissal/reopening and retained choices alongside duplicate review. Assertions do not measure continuous frame stability or establish VoiceOver behavior; inspect the retained screenshots and observe the actual popup separately.

### Presentation ownership correction — 2026-12-12

- Health Import now separates the stable interactive popover from native one-shot action menus. The seven existing sport options retain order, semantic check-circle visuals, localized accessibility IDs/values, defaults, import-count/duplicate rules and analytics. Selection changes update the same typed rows; neither selection nor store refresh writes presentation state. Closing/reopening is an explicit user operation.
- The native action bridge stages changed values until dismissal and revalidates removed/disabled actions at deferred dispatch. Both wrappers use the same lifecycle-aware button; unused return-to-parent and keep-open machinery are removed. Music uses directional Play/Pause identities to reject a stale displayed intent. Inline sections, submenus, ordering and selection remain native. Unrelated raw one-shot SwiftUI selectors are outside this change; historical declaration inventories are source snapshots, not claims of app-wide runtime coverage.
- The former popup regex in the design checker is removed: presentation ownership is a component contract, not a textual modifier rule. Existing palette rules remain intact.
- Bounded regressions: `IndoorTotalsEditorUITests/testActionMenuFreezesSnapshotAndRejectsStaleActions` changes a DEBUG action snapshot while open, checks the frozen rows, removed/disabled dispatch rejection and latest snapshot/callback after reopening. The existing real editor refresh/destination test remains. `HealthImportDuplicateUITests` retains repeated toggles/defaults/duplicate checks, adds independent DEBUG parent invalidation and highest-Dynamic-Type last-row scrolling/toggling. These fixtures use synthetic data; their existence alone does not establish runtime stability, continuous frame rendering, VoiceOver, physical-device camera/music behavior or theme contrast. Report actual execution/evidence separately.
- This changes presentation ownership while preserving existing product actions and analytics callbacks; no new product event or personal-data property is introduced.

## Goal preset choices

- iOS route-distance and manual Distance, Time, and Calories editors use `OutboundGoalPresetButton` in `OutboundGoalPresetFlow`.
- Keep semantic subheadline text at its Dynamic Type size; wrap labels and reflow choices at narrow widths instead of shrinking text or fixing the pill height.
- Apply compact visible padding and capsule fill before the minimum 44 × 44 pt touch target. Do not combine the preset with native bordered-button padding.
- Unselected choices use primary text on a neutral system background. Selected choices use the theme action/foreground pair plus a checkmark and selected accessibility trait. Route-distance presets retain their draft-only shortcut semantics.
- Styling does not change goal values, conversions, draft/apply/cancel behavior, or existing analytics.

## Form keyboard dismissal

- Opt edited forms into `.scrollDismissesKeyboard(.interactively)` and `.outboundDismissKeyboardOnOutsideTap` together; clear every focus binding owned by that form in the callback.
- The outside-tap observer keeps native text-field, multiline-input and control touches intact and recognizes alongside scrolling/buttons. Apply it to the form's bounds, without a tap overlay that intercepts inputs or suggestions. Verify field taps, outside taps, swipe dismissal and nearby actions on each affected entry path.
- The scheduled activity composer uses this convention for Plan an activity and Edit activity. Other forms adopt it when their behavior is changed; this is not an app-wide retrofit. Keyboard dismissal does not introduce analytics events; existing input submission and route-selection events remain authoritative.

## UI review checklist

Use these as a risk-based selection aid under `docs/ux-qa.md`, not an exhaustive matrix for every small edit. Include selected results and material unperformed checks in the completion report. Every UI change still gets independent review and the automated design check.

- [ ] Shared components and tokens reused; new shared styles belong in the design system.
- [ ] Colors use the documented semantic roles; any checker suppression has a narrow, justified reason.
- [ ] Typography, spacing, corner radii, and hierarchy match neighboring screens.
- [ ] Short fixed choices use a contextual popup or compact native dialog sized by content; sheets/pages contain substantive content, with no blank selector canvas.
- [ ] Relevant appearance/theme pair checked; broaden to bright/dark themes and reactive changes when theme/shared-style risk applies.
- [ ] Where layout is affected, large text/font scaling and narrow width checked for clipping, wrapping, scrolling, and reachable actions.
- [ ] Controls have accessible names, sufficient touch targets, and readable contrast; meaning does not rely on color alone.
- [ ] Strings localized; long translations considered; loading, empty, error, and offline states reviewed where affected.
- [ ] Where action feedback changes, force a temporary failure on a narrow screen with larger text. Inspect the screenshot for readable feedback separate from controls, verify the action stays in place, and retry while the toast is visible.
- [ ] Relevant feature contract followed; changed screens visually inspected. Build success alone is not visual verification.
- [ ] Automated design check passes; exceptions and remaining verification limits reported.

## Automated guardrails

Run from the repository root against the commit before your changes:

```sh
python3 scripts/check-design-system.py --base main
```

The GitHub design-system workflow runs the same check on pull requests and pushes to main. It checks added Swift/Kotlin lines for literal RGB/hex color constructors outside the canonical palette files, and Android feature code for new Material color-scheme factories. Existing untouched violations are not baselined into a large cleanup task. Shared palette files still require manual review.

For an intentional semantic/asset color, put `// design-system-allow: <specific reason>` on the same line or immediately preceding line. Reviewers must verify the reason; do not use blanket file exemptions. The check rejects empty reasons.

These are focused text checks, not a Swift/Kotlin parser: multiline constructors and aliases can escape detection. They do not establish accessibility, layout quality, component reuse, localization, or visual parity. Those remain checklist responsibilities. Extend checks only where a reliable rule can distinguish violations from valid platform/semantic styling.

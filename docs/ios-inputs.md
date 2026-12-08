# iOS Input and Keyboard Behavior

Open this when adding or changing editable text, search, comments, or numeric forms.

## Policy

- Use native SwiftUI input, keyboard avoidance, and scroll dismissal. Leave `scrollDismissesKeyboard` at its automatic default unless a specific screen needs a different interaction.
- Own editable SwiftUI focus with `outboundInputFocus` (a wrapper over native `FocusState`), including fields without a custom Return action. Use deliberate navigation or completion: Search performs its existing search and clears focus; Next advances to the next editable field; Done clears focus without saving; Send uses the same guarded action as its icon.
- Keep Return as a newline in multiline fields and `TextEditor`. Their existing Send, Continue, Save, or Publish action ends editing when appropriate.
- Keep numeric and phone keyboards. These lack a Return key; provide native scrolling and existing persistent navigation/form actions for completion. Hardware-keyboard Return clears numeric-field focus without saving. Native alert inputs use their alert confirmation/cancel actions.
- Do not add a global keyboard Done toolbar, overlays above the keyboard, responder-chain dismissal, or ancestor tap gestures that compete with field/control taps.
- A non-scrolling sheet may dismiss from an otherwise empty background. The Today adjustment sheet uses a background-only tap target, not a gesture on its controls.
- Preserve validation, draft contents, autocomplete, loading guards, and domain action telemetry. Keyboard Done does not implicitly save or publish.
- Use semantic keyboard types, capitalization, content types, and autocorrection settings. Usernames, codes, and email addresses must not be autocorrected.

## Audited Surfaces

The current source audit covers all 78 native SwiftUI text-input declarations in 26 production files, including reusable helpers and native alerts. No production `SecureField`, `.searchable`, `UITextField`/`UITextView` constructors, or UIKit search-input constructors were found. UIKit type checks in the outside-tap observer are touch filtering, not additional editors.

| Surface | Behavior |
| --- | --- |
| Music, route library, Groups, people, meetup-place search | Search submits through the existing action and clears focus. Autocomplete remains active during typing. Meetup-place selection and existing connection navigation already clear focus. |
| Profile and onboarding identity | Next advances through related fields; the final text field uses Done. Profile email advances to phone. Multiline bio keeps newlines. Numeric fields use their existing scrollable forms. |
| Shoes | Brand/model advances to retirement distance; selecting a catalog match ends editing. Existing Add/Cancel actions complete the sheet. |
| Comments | Keyboard Send and the paper-plane icon share a nonempty-draft guard and the existing send/failure handling. Both clear focus. |
| Assistant and plan goal composer | Return keeps newlines; their existing send action clears focus. |
| Rewards | Go and the existing redeem button use the same guarded action and clear focus. |
| Group creation, themes, notices, settings | Next moves to the next related field; final single-line fields use Done. Multiline descriptions and notices keep newlines. Existing create/publish/save actions end editing. |
| Activity creation/editing, route publishing, calorie weight | Single-line titles use Done or Next as appropriate. Existing save/publish actions clear focus. Numeric fields keep number pads and native scrolling. |
| Feedback, memory correction, legacy intake, plan constraints/success text | Multiline editing and native scroll dismissal remain unchanged; existing screen actions complete editing. |
| Activity goal editor and weight/invite alerts | Existing goal Save/Cancel clears focus and closes the sheet. Native alerts own their input and confirmation/cancel lifecycle. |
| Map-first route Start search | Comparison and inline results use native interactive scroll dismissal. A deliberate downward drag on summary content or inactive sheet background also clears focus when short content cannot complete the native dismissal. Tapping inactive sheet background or summary content clears focus without changing the draft. A sole attached preview uses a direct vertical scroll surface rather than a paging container. Blank-map taps clear focus after annotation and route hit handling. Typed drafts survive dismissal. Focused summaries and inline results use measured content heights within their existing caps. Start uses the native search keyboard layout with autocorrection disabled. Its return action opens the existing place picker. |
| People connections search | The fixed field above the list uses native interactive dismissal and vertical bounce. A non-cancelling observer covers the full list bounds, including blank space below short/empty content, to clear focus on taps and deliberate downward drags. It is enabled only while search is focused and People is active; the field remains outside its bounds and the floating autocomplete panel is explicitly excluded using their shared local coordinate space. Leaving People or the outer Social tab explicitly clears focus while preserving the draft, including retained tabs. Row actions, Find people, pull-to-refresh, and Search retain their existing behavior. |
| Today adjustment note | Multiline Return; apply clears focus; tapping empty sheet background dismisses. |

Submission telemetry is defined in `docs/product-analytics.md`; it excludes input content and field identifiers.

## Focus Lifecycle and Draft Ownership

- `Core/Presentation/InputFocusLifecycle.swift` wraps native focus without changing Return, selection, keyboard type, autocorrection, or input contents. Each field clears only its own matching focus on disappearance. Apply `outboundInputBoundary(isActive:)` at retained app/feature tab roots and at the actual live content covered by a blocking presentation; departure broadcasts a composed signal, while return does not restore focus. Presentation content sits outside its source's local boundary, so intentional autofocus in a new editor remains available.
- `outboundEndInputEditing` supports explicit child-owned presentation actions such as the shared weather button and photo importer. It signals the containing editing boundaries instead of using the responder chain. Keep these actions at actual presentation entry points; opening autocomplete, an inline suggestion list, a date control or a same-editor menu is not deactivation.
- Retained Social Groups/Routes/People and outer app tabs keep their query/draft owners. Push/back removal clears focus. Profile initialization merges only untouched identity fields during its first request, then loads identity/training portions once after assignment; returning from Memory/QR does not reload saved data over an unsaved draft. Cancellation leaves incomplete portions eligible to load, without resetting already initialized drafts.
- Temporary coverage/navigation preserves state owned by that editor or its existing store. Explicit Save, Cancel, Discard and removal of an entire modal/editor retain their existing commit/discard semantics. Closing and opening a new local editor does not promise restoration of a discarded draft; no global or disk-based sensitive draft store is added.
- Native weight/invite alert inputs retain native alert lifecycle ownership. Existing explicit route selection, comment send, assistant send, goal Done/Cancel and form completion paths remain authoritative. Focus changes have no analytics event or content property; existing submission/domain events remain unchanged.

### Complete source coverage

Paths below are relative to `ios/Outbound/Outbound`. Counts include reusable declarations once, not each use.

| Files / declarations | Lifecycle decision |
| --- | --- |
| `Domains/Social/SocialHomeView.swift` (4), `Routes/CommunityRouteViews.swift` (1) | Shared field ownership plus retained app/Social tab boundaries. Social create/notification/blocking sheets cover actual content; route file import clears the retained search. People QR/scanner/search navigation and async invite-share end owned focus. Autocomplete keeps focus until its existing selection/navigation action. |
| `Domains/Social/GroupViews.swift` (11) | Creation, theme, notice and settings fields use shared disappearance handling. Archive confirmation covers the live settings form. Native removal handles other pushed/modal editor departures. |
| `Domains/Social/CreateActivityEventView.swift` (3), `Domains/Social/ActivityEventLocationPicker.swift` (1) | Map sheet covers the source composer, while its new search editor owns separate focus. Stable route picker already explicitly clears both composer focus bindings. Location autocomplete retains its existing focus/selection semantics. |
| `Social/ActivityFeedView.swift` (1) | Comment sheet owns its focus and existing Send action; native sheet removal ends focus. |
| `Features/Simplified/SimplifiedAppShell.swift` (7), `App/ProfileView.swift` (3) | Profile, shoe and assistant fields share lifecycle handling. Profile photo/assistant manual-workout coverage ends source editing. Weather/photo actions signal their containing owner. Profile initialization preserves drafts on deeper push-return. |
| `Features/Onboarding/SimplifiedOnboardingFlow.swift` (9), `App/OnboardingFlowView.swift` (2) | Existing onboarding/store drafts survive step changes; removed fields clear focus. Event-date sheet covers the plan editor. Reusable number and legacy multiline helpers now own focus. |
| `Features/Planning/FlexibleEventGoalFields.swift` (6), `Features/Planning/RunningBenchmarkEditor.swift` (2) | Reusable distance/time/endurance inputs own local focus and inherit parent retained-tab signals. Benchmark removal confirmation covers the form; existing Save/Cancel semantics stay intact. |
| `Routes/Planning/LoopPlannerHost.swift` (3) | Start/place/distance fields share focus ownership. Planner sheets cover source controls; nested search starts with its own focus. Inline suggestions and map-hit handling retain their existing rules. |
| `Activity/ActivityDetailView.swift` (4), `Activity/ManualWorkoutEntry.swift` (3), `Activity/CalorieWeightInputView.swift` (1) | Route-publish/activity/manual/weight editors own focus. Activity discard/camera/photo-preview and explicit Photos picker entry end the covered editor's focus while retaining drafts. |
| `Activity/IndoorEquipmentViews.swift` (4) | Existing metric focus and draft owner retained; photo-source coverage ends editing without applying or discarding values. |
| `Activity/Flow/ActivityFlowView+GoalEditor.swift` (1), `Activity/Flow/ActivityFlowView+SetupSheets.swift` (1) | Goal and music inputs share disappearance handling; existing selection/Done/Cancel/search actions remain authoritative. |
| `Activity/Flow/ActivityFlowView+Lifecycle.swift` (2), `Safety/LiveGroupLobbyView.swift` (1) | Native weight/group-invite alert fields remain native, without a competing SwiftUI focus owner. |
| `App/FeedbackReporter.swift` (1), `App/RewardsCenterView.swift` (2), `Features/Personalization/PersonalizationViews.swift` (1), `Features/Nutrition/NutritionBeta.swift` (3), `Features/Simplified/TodayChangeSheet.swift` (1) | Feedback/redeem/memory/nutrition/adjustment fields use shared ownership. Feedback annotation and adjustment catalog/reason/skip presentations cover the live editor. Other modal removal and existing Save/Cancel actions end editing. Multiline newlines are unchanged. |

Inventory command (also search aliases and UIKit constructors when adding a new input family):

```sh
rg -n '\b(TextField|SecureField|TextEditor)\s*\(|\.searchable\(|UITextField|UITextView|UISearchBar|UISearchController' ios/Outbound/Outbound --glob '*.swift'
```

## Verification

Build and install according to `docs/build-test-device.md`; run only the named bounded regressions selected for the change (never the full suite by default):

```sh
./scripts/build-install-bruce-main.sh --build-only
```

Manual device checks remain required after keyboard changes:

- Search using both the keyboard and icon; verify results and cleared focus, including empty queries and cached results.
- Advance through identity/profile fields; verify Next reaches the intended field and Done does not save.
- Scroll a short numeric form to dismiss; verify Save/Cancel stays reachable and values remain intact.
- Add newlines to feedback, bio, notes, and assistant messages; ensure no unintended send/save.
- Send a comment by keyboard and icon; verify empty drafts do not send and the existing failed-send recovery remains available.
- Check compact devices, a third-party keyboard, hardware keyboard, VoiceOver, and large text for obstructed controls or changed focus order.

The audit and compile check do not establish device animation, keyboard geometry, or accessibility behavior.

Focused People regression checks (isolated simulator fixtures): `OutboundUITests/testPeopleSearchKeyboardDismissalPreservesDraftAndActions` covers the center blank area below a single connection, downward drag, empty-state Find people, row navigation, autocomplete See all results and Search; `OutboundUITests/testPeopleSearchFocusEndsWhenLeavingRetainedTab` covers Groups, Routes and Feed departure with draft retention. `-OutboundPeopleShortListUITest` supplies one accepted connection and no requests/blocks only in DEBUG simulator fixtures.


Shared lifecycle regressions (isolated fixtures, exact class/method selectors):

- `OutboundUITests/testSharedInputFocusEndsAcrossRetainedGroupsAndRoutes`: genuine retained Groups and Routes search queries, feature-tab departure, return without stale focus, and screenshots. The direct Social fixture has no outer app dock; outer app-tab behavior is source-covered and remains a separate device check.
- `OutboundUITests/testSharedInputBlockingSheetPreservesSourceDraftAndNewEditorAutofocus`: People autocomplete stays visible with the keyboard, Add connection's new sheet intentionally autofocuses and accepts typing, and source draft returns without stale focus; captures both presentation and return.
- `GroupImprovementsUITests/testProfileDraftSurvivesQRCodePushAndReturnWithoutRestoringFocus`: local fixture returns successful identity/training responses; unsaved profile text survives a real QR push/back without saving or restoring focus.
- `GroupImprovementsUITests/testProfileInitialRefreshPreservesAlreadyTypedIdentityDraft`: holds the initial identity HTTP response until the user types, then checks that server completion retains the local edit.
- Reuse `GroupImprovementsUITests/testScheduledActivityCreateAndEditKeyboardDismissal` for native in-field taps, background dismissal, interactive scroll and composer draft retention, plus the existing People regressions above.

Source inventory and parsing do not establish runtime passage. Record actual selected execution, screenshots, device installation and independent review separately in the task report. Third-party/hardware keyboards, VoiceOver, outer dock switching while editing, every system picker and every editor are not implied by representative fixture results.

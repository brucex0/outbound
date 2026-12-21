# Localization

## Current work policy

Spanish-specific translation, localization and validation are paused at Bruce's request until he explicitly re-enables them. Keep existing Spanish assets and product support unchanged. Default regression commands exclude Spanish-specific UI methods and unit datasets; launch validation covers English and Simplified Chinese in light and dark appearance. Earlier Spanish evidence is historical and must not be described as a new check.

Open this when adding or reviewing languages, user-facing copy, locale-aware formatting, translated backend content, speech, or App Intents.

## Scope

Plainstride will initially support:

- English (`en`) as the development and fallback language.
- Simplified Chinese (`zh-Hans`).
- Spanish (`es`) without a region-specific variant.

Traditional Chinese is a separate future localization (`zh-Hant`), not an automated conversion of Simplified Chinese. The first release should follow the system or iOS per-app language setting; it does not need a custom in-app language picker.

Localization covers every user-facing surface, including accessibility, system permission prompts, Live Activities, share text, generated plans, assistant and guide responses, speech recognition, and spoken guidance. User-authored content such as activity titles, biographies, and messages must remain unchanged.

## Implemented Foundation

- The Xcode project declares English, Spanish, and Simplified Chinese regions.
- `Localizable.xcstrings` contains the extracted SwiftUI and App Intent surface with Spanish and Simplified Chinese translations. Product, health, safety, guidance, and running terminology received an explicit review after machine seeding.
- `InfoPlist.xcstrings` localizes every privacy usage description.
- The Live Activity extension owns a target-specific catalog for its compact metric labels; activity names and status values are localized before entering ActivityKit state.
- `AppLanguage` provides canonical API (`en`, `es`, `zh-Hans`) and speech (`en_US`, `es_ES`, `zh_CN`) locale mappings based on the active iOS app language.
- User-facing coaching language uses **companion**, never **guide** or **guidance**. Simplified Chinese uses `跑步伙伴`; Spanish uses `compañero` and the informal `tú` voice. **Route Guidance** is the narrow product-name exception for deterministic polyline following; it must not be used to imply guaranteed turn-by-turn navigation. Internal legacy type and payload names may still retain `Guide` where renaming would be an unrelated migration.
- Every API request sends `Accept-Language` and `X-Plainstride-Locale`. Backend middleware normalizes unsupported or regional variants to one supported locale.
- Assistant and companion AI prompts require the requested language. Their responses identify the locale used, and deterministic companion and cycle-aware fallbacks are available in all three languages.
- Training-plan and personalization caches are tagged with their generation locale and ignored after an app-language change.
- Curated standalone workouts resolve original editorial prose through `CuratedWorkouts.xcstrings` when loading both cached and fresh catalog responses. Simplified Chinese covers every current workout title, description, step, effort, instruction, cue, fallback, and safety condition; Spanish editorial translations remain pending. Cache entries retain the original response, and identifiers, numeric goals, triggers, and catalog versions remain unchanged.
- Standard backend plan phases, workout titles/efforts, and duration-prefixed suggestion titles resolve at the iOS presentation boundary. Unknown generated prose passes through; user-entered activity and group names remain unchanged. Inbox notifications use localized sentence templates, including already-stored notifications. Current joined-activity and weekly-focus envelopes are parsed only to preserve the original event/group name until the API exposes structured title fields.
- Assistant capabilities, suggestions, welcome/context, and offline replies use catalog resources. The old English welcome is refreshed on opening the assistant without discarding the saved conversation.
- Built-in training-plan templates persist semantic `training_plan.title.*` keys. The iOS client resolves those keys through `Localizable.xcstrings`; plan analytics and selection continue to use the stable template ID, never a localized title.
- Group UI, formatted progress, preset Cheers, transient results, accessibility labels, and semantic in-app notification copy use `group.*` String Catalog/resource entries in English, Spanish, and Simplified Chinese. Generated default Group names are resolved server-side in the creator's canonical locale and then stored as shared user-visible content.
- Custom decimal formatting follows the active locale while metric/imperial selection remains independent.
- On first launch, distance and temperature preferences derive from the device measurement system. They remain independently selectable so mixed systems such as miles with Celsius are supported, persist locally and to the authenticated account, and restore on another device. Weather always shows an explicit `°C` or `°F` suffix.
- On-device and server-generated live coaching receive the selected distance system and express progress and pace in the same kilometers/per-kilometer or miles/per-mile units shown on screen.
- Speech recognition, reviewed server-generated coaching packs, command hints, and deterministic activity parsing support English, Spanish, and Mandarin. Pack entries are keyed by canonical locale and product voice profile. Settings presents stable human product names and female/male groupings; provider identifiers remain private to the backend adapter.

The catalogs are product-authored translations and still require native-speaker release review, as described below. User-authored content remains unchanged.

## Resource Strategy

Use Xcode String Catalogs as the source of truth:

- `Localizable.xcstrings` for app and Live Activity interface copy.
- `InfoPlist.xcstrings` for privacy usage descriptions and other localized bundle values.
- App Intents localization resources where required by the intents metadata tooling.

SwiftUI literals such as `Text("Start Run")` can participate in automatic extraction. Plain `String` properties do not become localized merely because they are later passed to `Text`; domain display properties and helper-produced copy must use `String(localized:)` or expose a `LocalizedStringResource`.

Prefer stable semantic keys for strings with domain meaning, for example:

```swift
static let easyRunTitle = LocalizedStringResource("workout.easy_run.title")
```

English prose may remain an extraction key for small, view-local labels where it improves readability. Add translator comments for ambiguous terms, fitness vocabulary, interpolation variables, and space-constrained controls.

## Domain And Persistence Rules

Persist stable semantic values, never localized presentation:

- Store `.easy`, `.imperial`, `long_run`, and similar identifiers.
- Localize enum titles, workout labels, weekdays, effort levels, recognition names, and status text at render time.
- Do not translate user-entered activity titles, profile fields, messages, contact names, or imported provider content.
- Record the locale of cached generated prose. Refresh or regenerate that prose when the active language changes rather than presenting stale English inside a localized screen.
- Existing persisted English display strings may be reset, reseeded, or migrated to semantic identifiers because the product is pre-public release.

The training-plan template schema uses `titleKey`, not an English `title`. After pulling a schema change that affects these keys, rebuild the pre-release backend database with `cd backend && npm run db:rebuild`; this resets and reseeds the built-in catalog with the current semantic identifiers.

## Interpolation And Plurals

Whole sentences belong in the catalog. Do not concatenate translated fragments or assume English word order.

Replace manual constructions such as `"\(count) runners"` and singular/plural ternaries with catalog plural variations. Exercise at least zero, one, two, and large-number cases. Chinese generally uses one grammatical form while English and Spanish require plural handling, but all locales should use the same semantic entry.

Interpolated values must be named or documented well enough for translators to understand whether they represent a person, distance, duration, count, workout, or date. Accessibility labels need their own complete localized sentences when the visible fragments would not produce natural spoken output.

## Locale-Aware Formatting

Language, locale, and measurement preference are related but independent:

- A Chinese-language user can select miles.
- A Spanish-language user can select kilometers.
- Dates, relative dates, decimal separators, and unit placement follow the active locale.
- Sport-standard clock durations such as `42:18` may remain language-neutral.
- Unit selection continues to follow `MeasurementUnitSystem`.

Prefer Foundation format styles and `Measurement` formatting. Audit custom formatting in `Core/SessionFormatting.swift` and API display adapters for hard-coded words, decimal formats, `km`, `/km`, and English unit placement. Keep internal calculations in canonical meters and seconds.

## Backend And Generated Content

All endpoints capable of returning user-facing prose must receive a canonical locale (`en`, `es`, or `zh-Hans`). Use one consistent transport, preferably `Accept-Language` plus an explicit locale field in AI prompt context where needed.

The preferred contract boundary is:

- Backend returns semantic workout structure, identifiers, quantities, and state.
- Client localizes standard titles, workout steps, weekdays, effort levels, and status labels.
- Backend or AI generates truly dynamic explanations, assistant replies, and guide messages in the requested locale.
- Responses containing generated prose include the locale used so caching and offline behavior are deterministic.

Prompts must require the requested language while preserving proper names, numeric values, and safety meaning. The English rule-based/offline fallbacks need equivalent catalog-backed or locale-specific content so loss of network does not silently switch the experience to English.

## Speech And App Intents

Visual localization does not automatically localize voice behavior.

- Select speech-recognition locales compatible with the active app language and available on-device assets.
- Add Spanish and Mandarin vocabulary and parsing paths for deterministic activity commands, including distance and duration units.
- Route audible companion announcements through the server-generated audio player. Settings lists only server-approved Plainstride voice profiles compatible with the current locale; previews come from the reviewed pack. When language changes, refresh the catalog and pack for the new canonical locale. Missing, invalid, stale, or untranslated audio is silent or uses a reviewed same-locale fallback—never Apple speech or an English-only fallback.
- Localize App Intent titles, parameter labels, dialogs, shortcuts phrases, and invocation examples.
- Keep spoken measurement units consistent with the user's measurement preference.
- Treat the server preference snapshot as the cross-device source of truth after sign-in; local persistence keeps settings responsive and provides the initial snapshot only when the account has none.

Unsupported recognition or synthesis must degrade visibly and safely; it must not reinterpret a command using English-only assumptions.

## Implementation Sequence

### 1. Foundation And Core Journey

- Add `es` and `zh-Hans` to the Xcode project and create the string catalogs.
- Localize bundle permission descriptions.
- Cover authentication, simplified onboarding, Today, activity setup, live activity controls, finish/save, primary Me settings, errors, and accessibility labels.
- Convert model/helper strings encountered by these paths to localized resources.
- Add translator comments and fix layouts exposed by pseudolocalization.

### 2. Domain Correctness

- Convert all enum and fixture display properties to semantic localization keys.
- Replace manual plurals and sentence concatenation.
- Make date, number, measurement, pace, elevation, and temperature presentation locale-aware.
- Cover Together, Progress, activity detail/history, recognition, health, safety, gear, music, feedback, share copy, Live Activities, and notifications if introduced.
- Localize offline plan-library content or replace its prose with semantic content identifiers.
- Audit persistence and cached payloads for localized strings used as durable data.

### 3. Dynamic And Spoken Content

- Propagate locale through planning, personalization, assistant, weather, recognition, and guidance requests.
- Return and cache generated-content locale metadata.
- Add Spanish and Simplified Chinese prompt behavior and deterministic fallbacks.
- Localize activity-command parsing, speech recognition, speech synthesis, and App Intents.
- Validate language switching with existing local data and offline caches.

## Translation Workflow

### Android system language selection

- The phone app declares `en`, `es`, and `zh-Hans` in `android/app/src/main/res/xml/locales_config.xml`, referenced by the application manifest.
- On Android 13+, select Plainstride under system Settings → App languages (the exact path varies by device). System default follows the device language; an explicit selection applies only to this app.
- Android 8–12 continues to follow the device language. There is no custom in-app language picker.
- Chinese resources currently use `values-zh-rCN`; the system picker advertises Simplified Chinese using the canonical `zh-Hans` language tag.
- Language selection is system-owned and does not emit a custom picker analytics event. Existing feature analytics remain unchanged.
- After installing a rebuilt APK, verify list visibility, all three language choices, System default, persistence after relaunch, and backend/generated-content and coaching language. Build verification alone does not establish runtime localization correctness.
- `./scripts/run-android-per-app-language-ui-tests.sh` is the focused device check: it builds and installs the debug APK, then runs `PerAppLanguageUiTest`, which drives the real Settings App language screen for English, Spanish, Simplified Chinese, explicit English, and System default, then asserts the localized sign-in copy after each change and relaunch. Screenshots and a scenario log land in `android/app/build/outputs/per-app-language-ui`; set `ANDROID_SERIAL` to pick the device. Assertions read the signed-out sign-in surface, so the app must be signed out; the script never clears app data and restores System default when it exits.

### Shared Android generation

- `ios/Outbound/Outbound/Localizable.xcstrings` remains the canonical translation catalog.
- Android module ownership is declared in `shared-resources/localization/android-modules.json`; semantic catalog prefixes route generated resources to the app, feature, core, and Wear modules.
- Curated live phase prose uses the existing `CuratedWorkouts.xcstrings` editorial table. The `curated.phase` generator mapping derives only effort-feel, instruction, cue and fallback vocabulary from current catalog segments and emits exact-key lookup arrays for Today. All 184 current phase strings have Spanish and Simplified Chinese translations; the remaining editorial catalog fields do not have complete Spanish coverage. Generation rejects a new phase key without both translations. `StructuredWorkoutText` applies this presentation lookup to standalone catalogs and planned effective workouts on read, including fresh and cached responses, before launch serialization. Canonical cache payloads, identities, trigger ranges, targets and catalog versions stay unchanged; arbitrary prose is not translated by substring or prefix.
- Run `shared-resources/scripts/generate-android-strings` after catalog edits. Never edit generated `shared_strings.xml` or dedicated generated XML files by hand. Module-local `strings.xml` and other native XML files own Android-only copy, platform-specific placeholders and locale fallback. Do not declare the same resource in both files for a module and locale.
- Run `shared-resources/scripts/validate-resources` for the single drift check. It rejects stale outputs, missing or unreviewed translations, and placeholder mismatches.
- CI runs the same command whenever shared sources or generated outputs change. A new key under a routed prefix must include `[android:<module>]` in its catalog comment, or `[platform:ios]` when the catalog entry is iOS-only. If Android has separate native copy, annotate the catalog entry with `[platform:ios] [android-native:<module>]`; the latter is a documentation marker, not a generation directive.
- Every file added under `shared-resources/icons/source` must be registered in `shared-resources/icons/platform-icons.json`; CI rejects orphaned artwork.
- To migrate one native Android string or plural, run `shared-resources/scripts/generate-android-strings --module=<module> --adopt-existing=<resource_name>`. The command validates the catalog translations and generates the shared outputs before removing that resource from the module's native `values*/strings.xml` files. Existing catalog translations supply any locales missing from the native files. Review the catalog and XML diff, then run `shared-resources/scripts/validate-resources`. The bare `--adopt-existing` flag imports the configured output files for legacy migrations. During normal development, edit the authoritative catalog directly.

- English source copy should be product-reviewed before translation to avoid repeatedly translating unstable text.
- Translate from the product meaning and full UI context; never use word-by-word Google Translate output. Write natural Simplified Chinese and Spanish copy directly, preserving Plainstride's running terminology, privacy meaning, and conversational tone.
- Export catalogs through Xcode/XLIFF or provide `.xcstrings` directly to translators.
- Use human review by native speakers familiar with running vocabulary. Machine translation can seed drafts but is not sufficient for permission prompts, health/safety content, onboarding, or guide tone.
- Keep terminology consistent for run, workout, pace, split, effort, readiness, recovery, calibration, live sharing, and training-plan concepts.
- Review translations in the rendered app, not only in a string table.

## Post-Activity Stretch Coverage

The optional flow includes reviewed English, Spanish, and Simplified Chinese saved-state, control, movement, safety, disclaimer, completion, and spoken-instruction toggle copy. Its preparation and transition labels and spoken release cue are localized; movement narration uses the matching system speech locale.

## Verification

For each supported language:

- Build the app and Live Activity extension.
- Run Xcode pseudolocalization and inspect truncation, wrapping, navigation bars, sheets, compact controls, Dynamic Island, and accessibility output.
- Exercise onboarding through a saved activity, including permission dialogs and offline behavior.
- Check zero/one/two/large counts and interpolated sentences.
- Check metric and imperial preferences independently of language.
- Switch language with existing activities, plan caches, recognition, and profile data.
- Confirm backend responses and offline fallbacks use the requested locale.
- Validate Mandarin and Spanish command recognition and spoken guidance on a device.

## Completion Criteria

- No known system-owned screen or permission prompt falls back to English in `es` or `zh-Hans`.
- No supported primary journey contains mixed-language app-authored content.
- User-authored and imported proper-name content is preserved verbatim.
- Counts and measurements are grammatically and numerically correct.
- Cached generated prose is labeled by locale and cannot silently leak across language changes.
- Voice commands, guidance speech, App Intents, accessibility labels, and Live Activities have an explicit supported-language behavior.
- Native-speaker review is complete for both translations before release.

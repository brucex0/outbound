# Dog Companion Activities

Open this when designing or implementing the `With dog` activity context across setup, recording, saved activities, progress, coaching, or Social.

Status: the base context is implemented across backend, iOS, and Android. Dog settings, the outing reminder, and the post-save recap are iOS features.

## Implementation Notes

- Contracts represent the context as the optional typed value `companionType: null | "dog"` (Prisma `Activity.companionType` with a nullable-column migration, no backfill; Swift `ActivityCompanionType`; Kotlin `@Serializable ActivityCompanionType`). Missing data decodes as `null` everywhere; unknown read values are dropped safely and never re-sent.
- The activity create/update validator accepts only `"dog"` or `null`. Uploads that omit the field do not erase a stored value during conflict resolution; an explicit `null` clears it.
- iOS threads the value through `RecordView` prepared/active state, `ActiveSessionJournal` recovery, every `SavedActivity` reconstruction path, uploads, sync snapshots, and phone/watch handoff via `PlainstrideWorkoutIdentity`. Android threads it through the Today launch configuration, `RecordingService` intents, `RecordingSnapshot` (serialized into the active-session journal), `SavedActivity`/Room, upload requests, and remote restore.
- Freestyle saves gain localized Dog run/walk/hike/ride titles; planned and curated workout titles are untouched, and the canonical activity type never changes.
- Analytics add the bounded `dog_companion_enabled` boolean to `activity_started` and `activity_saved`, reuse `activity_configuration_changed` with `companion: on/off`, and emit `feature_exposed` with `feature=dog_companion` on first setup use. No pet identity, pet metrics, or free text is ever recorded.
- The Android Room schema bumps to version 4; pre-release destructive migration resets local activity data per the data policy.

## iOS Dog Settings

- Today’s existing More button shows “Tap for more options” on its first eligible display. It uses the shared Today callout, waits behind the sport tip, and retires when the user opens More. The callout leaves the existing control in the same position and opening More still takes one tap.
- Me → Settings → Dog settings edits one current dog’s optional name and private photo, plus one opt-in Walk or Run reminder. The first manual enable of With dog opens the same form from Today’s Activity options or the standalone launch dock. When the last saved dog is removed, the next manual With dog tap opens the add form even if With dog is already selected. Back or Cancel keeps With dog enabled for this outing without saving settings. The device remembers first use for each account once the form appears or the user manually enables With dog with a locally available profile or configured reminder. Replacement setup is remembered separately once its form appears, so users can keep going on unnamed outings. Reminder notification links and recovered sessions do not prompt. The eligible Activity options toggle shows “With [name]” when configured. Profile changes sync to the signed-in account. The recorded activity snapshots the dog's stable identity and name at Save when With dog is on. Earlier snapshots and workout titles retain their own values.
- Dog settings uses the native Photos picker to add or change a photo, with a preview and a Remove photo action. A photo requires a name, and users can save a named dog without a photo. Save commits the draft together. Back or Cancel discards draft changes. The first successful local profile creation shows the saved name, selected photo when present, and the path to Dog settings. A single OK returns to the launching screen. Existing, renamed and archived profiles count as prior account history. Merely opening the editor or saving without a profile never shows the summary.
- The trash button beside a saved dog's name opens Delete dog confirmation. Saving with the saved dog’s name cleared opens the same confirmation. Confirming archives the profile, removes its photo, and turns off the dog outing reminder. Past outings retain their dog name snapshots, and adding another dog skips the first-profile summary.
- The optional 1–40 Unicode-scalar name is trimmed, with line breaks, control characters and bidi control characters rejected. The activity carries dog snapshots alongside `companionType: "dog"`. Existing visibility governs names on authorized Social activity details and feed cards. The activity share image also includes them. An older activity without a snapshot displays “With dog.”
- Profile saves and archives are queued locally under the account and retried when online. Named activities remain local and pending while referenced profiles have not reached the API. The activity outbox uploads required profile names before linking them. Photo edits stay pending independently. iOS stages metadata-free JPEGs with a maximum 512-pixel edge and 256 KiB in account-scoped files, keeps references in the profile outbox, and caches confirmed previews by account, dog and revision. An older API that lacks the dog profile endpoints also leaves these writes pending. The reminder and its authorization remain device-local.
- The reminder uses the device’s local days and time. When the last eight weeks include at least three recorded dog walks or runs of the same sport on the same weekday and within the same clock hour, Dog settings can suggest that slot. Accepting a suggestion fills the editable choices. It does not enable notifications until Save and system authorization.
- The device queues 28 days of individual local reminders, refilling them on launch, foreground, settings changes and relevant local activity changes. The queue skips days already covered by a saved dog outing of the configured sport and removes obsolete pending and delivered notifications when settings or accounts change. This window supports suppressing one occurrence while keeping later dates. On successful notification tap, Today prepares the chosen sport with With dog selected and leaves Start to the user.
- The post-save recap uses recorded With dog walks and runs in the account-local Monday week from the activity repository. It excludes imported/manual activities, hiking and cycling. It counts each underlying recording once across local and synced copies. Named recaps count the same dog IDs, so a rename retains earlier eligible outings while an unnamed outing makes no historical identity claim. Current reminder and recap results depend on activity history available on the phone.

## Product Decision

`With dog` is an optional activity context, not a sport or workout mode.

- It is available for Run, Walk, Hike, and Bike, including eligible planned and curated workouts.
- The canonical sport remains running, walking, hiking, or cycling.
- Free, Distance, Time, Calories, structured phases, routes, indoor/outdoor, gear, Live Track, and Voice Guide continue to work normally.
- A dog activity counts toward the same sport totals, goals, plan completion, progress trends, and race models as the workout actually performed.
- The context records that the person brought a dog. It does not measure the dog or assert that the activity was suitable for the dog.

The user-facing label is `With dog`, presented as text only — no icon. Internal contracts should use an optional typed companion value such as `dog`, rather than creating `dogWalk`, `dogRun`, or other parallel activity types.

## Why This Shape

- People may walk, run, hike, or bike with a dog.
- A separate Dog Walk sport would fragment history, progress, goals, and planning.
- One independent context keeps the launch flow fast and lets every existing sport retain its correct metrics and behavior.
- The feature supports a frequent non-running habit without shifting Plainstride into pet-health tracking.

## UX Flow

### Setup

- Add one text-only `With dog` control to the existing horizontally scrolling settings row beside Music, Live Track, Shoes, Indoor/Outdoor, and Voice Guide.
- Use the same selected and unselected treatment as the other independent settings controls, with a minimum 44-point iOS or 48-dp Android target.
- Keep the launch toggle in Activity options. An optional iOS Dog settings destination handles persistent preferences without a required profile.
- Preserve the selection when switching among Run, Walk, Hike, Bike, Planned, Curated, and goal modes as long as the resolved sport remains eligible.
- Swimming and future incompatible sports do not expose the control. If an already selected setup resolves to an incompatible sport, clear the context and explain the change with a temporary toast.
- Preserve the selection through countdown cancellation and retained setup restoration. Reset it after Save or Discard so the next activity is not tagged accidentally.
- Planned and curated sessions expose the control only after their resolved sport is known.

### Countdown and live activity

- Reuse the existing countdown, recording state machine, camera/map surfaces, and controls.
- Show a compact text marker with the activity label where session context is already summarized; do not add a new card or compete with the primary workout metric.
- Keep sport-specific metrics unchanged. All distance, pace, steps, elevation, heart rate, calories, and workout targets describe the person.
- Do not automatically change auto-pause, goals, structured phases, plan completion, target alerts, or Voice Guide cadence.
- Persist the context in interrupted-session recovery and phone/watch handoff so it cannot disappear after relaunch or recording-device changes.
- The app may use warm, non-medical companion language, but must not infer dog distance, pace, exertion, fitness, temperature tolerance, hydration needs, or health.

### Finish, history, and sharing

- Reuse the existing reflection, photo, Save Activity, and discard flows.
- Default titles for freestyle activities may use localized sport-specific forms such as `Dog walk`, `Dog run`, `Dog hike`, or `Dog ride`; planned and curated activities retain their workout title. The underlying sport remains unchanged and the title remains editable where currently supported.
- Show a small text marker in recent activity cards, history, activity detail, and share-safe Social activity surfaces.
- Include the context in activity sync and cross-device restoration.
- Treat `dog` and the optional saved name as activity metadata governed by existing visibility. Keep additional pet details out of the activity contract.
- Imported and manually entered activities are not tagged in V1 unless a later activity editor explicitly adds support.

## Training, Progress, and Coaching Rules

- A dog run is still a run, a dog walk is still a walk, and so on.
- Apply existing plan-completion rules using the recorded sport, goal, duration, distance, and workout structure. The dog context neither guarantees nor prevents completion.
- Include the activity in the normal sport totals and progress trends. Do not create separate dog mileage, streaks, leaderboards, or recognition in V1.
- Running pace history, race predictions, calorie estimates, and readiness inputs continue to use the athlete's recorded data under existing eligibility and quality rules.
- Do not send pet identity or pet-health facts to the live coach. If the `dog` context is provided to coaching, constrain it to tone only and prohibit veterinary, safety, or performance claims about the dog.
- A future `Relaxed outing` choice may deliberately change coaching and pause behavior, but `With dog` alone must not do so.

## Data Contract

Use one optional typed value through every layer:

```text
companionType: null | "dog"
```

- `null` means no companion context.
- Do not encode the feature into `ActivityType`, a title, or an unstructured notes field.
- Persist the value in the prepared session, active-session journal, saved local activity, sync snapshot, canonical backend activity, Android database/model, and share-safe activity DTOs.
- Older records decode a missing value as `null`. No historical backfill is needed.
- Reject unknown write values at API boundaries while allowing additive read handling appropriate to each client.

### Dog profiles and historical names

- Prisma `Dog` belongs to an account. `ActivityDog` links an activity to any number of owned dogs and stores each outing's name snapshot. Apply the additive migration before deploying the API. Existing generic `With dog` activities require no backfill.
- Authenticated `GET /v1/dogs` returns active `{ dogs: [{ id, name, photoRevision? }], hasCreatedDog }`. The history flag includes archived dogs. `PUT /v1/dogs/:id` saves or renames an owned app-generated UUID using `{ name?, photoBase64? }` and returns `{ id, name, photoRevision? }`. `name` is required to create or rename a dog. Photo-only writes for existing dogs omit it so another device’s rename is preserved. Omitted `photoBase64` preserves the photo, `null` removes it, and a base64 JPEG replaces it. An older name-only server may omit the history flag and photo revision. iOS retains an unconfirmed replacement in its local outbox.
- Owner-only `GET /v1/dogs/:id/photo` returns `image/jpeg` with an ETag matching the revision, or `404` for missing, inaccessible or archived photos. `DELETE /v1/dogs/:id` archives the dog and retains activity history. Photos stay in `DogPhoto`, outside activity or Social snapshots. Apply `backend/prisma/migrations/20261216090000_dog_photos/migration.sql` before enabling photo sync. Existing rows need no backfill.
- Activity writes and permitted reads use `dogs: [{ id, name }]`. The API validates ownership and retains previously stored names for unchanged IDs. An earlier offline activity may link an archived owned dog. A missing field on writes preserves the existing links. iOS preserves a local snapshot when an older read omits the field.
- Run the narrowly scoped contract check after generating Prisma and compiling the backend.

```sh
cd backend
npm run db:generate
npm run build
node scripts/test-activity-dogs.mjs
```

## Analytics and Privacy

- Reuse the typed activity funnel instead of creating a parallel dog-activity funnel.
- Add the bounded boolean property `dog_companion_enabled` to `activity_started` and `activity_saved`.
- Record configuration changes through `activity_configuration_changed` using bounded values for the companion control.
- Record the first eligible display through `feature_exposed` with `feature=dog_companion`.
- Never send dog names, photos, free text, routes, coordinates, exact targets, or other pet-identifying details to analytics.
- The context must not alter location-sharing or Social visibility. Existing user-controlled privacy rules remain authoritative.

## Localization and Accessibility

- Localize visible strings using the platform string catalogs. New iOS dog settings localizations cover English and Simplified Chinese while Spanish work is paused.
- Recommended labels are `With dog`, `Con perro`, and `遛狗`; translators should preserve the friendly activity context rather than use clinical pet terminology.
- The control exposes a localized label and selected state to VoiceOver and TalkBack without relying on color.
- Announce automatic clearing when the user moves to an incompatible sport.
- Companion markers are text-only and carry an accessible label wherever the surrounding text does not already communicate the context.

## Deferred Scope

- Full dog profiles, breeds, ages, and multiple-dog selection.
- Pet-health, veterinary, nutrition, hydration, heat, or safe-pace guidance.
- Dog-specific GPS, sensors, wearables, distance, calories, fitness scores, or training plans.
- Potty, medication, feeding, or care logs.
- Dog-friendly route claims, businesses, parks, or local-rule databases.
- Dog-only goals, progress dashboards, recognition, Social groups, or leaderboards.
- Automatic relaxed-outing, coaching, or auto-pause behavior.

## Acceptance Criteria

- Run, Walk, Hike, and Bike can independently enable `With dog` without changing sport or goal selection.
- Planned and curated workouts support the context when their resolved sport is eligible.
- Switching among eligible sports and goals retains the context; an incompatible sport clears it with temporary feedback.
- Countdown cancellation and interrupted-session recovery preserve the context, while Save and Discard reset the next setup to off.
- Live metrics, auto-pause, structured workout behavior, and plan completion remain driven by the original sport and workout.
- Saved local, synced backend, restored cross-device, and Android/iOS representations agree on `null | dog`.
- History, detail, and permitted Social surfaces show a localized, accessible companion treatment without creating a new activity category.
- Progress, goals, race predictions, and calorie calculations continue to classify the activity by its canonical sport.
- Analytics use only the allowlisted boolean/bounded values and contain no pet identity or location data.
- English, Spanish, and Simplified Chinese UI, large text, VoiceOver/TalkBack, dark mode, and supported themes remain usable.

# Guidance Plans

Open this when designing or building personalized plans, plan recommendations, adaptive guidance, or the backend/client architecture for progression features.

## Product Goal

Make Outbound useful before, during, and after activity by helping the user know:

- what they are working toward
- what this week should look like
- what to do today

The system should feel like a guide relationship, not a rigid training spreadsheet.

First-launch onboarding, reusable plan setup, durable skip behavior, and no-plan entry points are defined in `docs/new-user-onboarding.md`.

## Core Product Shape

Use three user-facing layers:

- `focus`: what the user wants, such as `Run a 10K`, `Get back into rhythm`, or `Build endurance`
- `plan`: the multi-week structure that turns the focus into a realistic progression
- `today`: the single best next action based on the plan, readiness, and recent behavior

This structure works for race preparation and for non-race use cases.

## Product Principles

- Start from a realistic baseline, not an aspirational fantasy.
- Short logged sessions can count, but the Today recommendation should be a meaningful activity. Standalone suggestions should generally be 20+ minutes and never under 15 minutes except for warmup, cooldown, mobility, or rehab-style add-ons.
- Missed days should trigger re-entry, not failure language.
- Today should always surface a clear next step.
- An active-plan day without a required workout is a rest day. `today` must be null and Today must not borrow the next scheduled workout; keep that workout in the dated plan schedule/upcoming list. Completed-today optional recovery and explicit skip/illness guidance remain separate states.
- On iOS, selecting Planned on a known scheduled rest day keeps the planned-workout card structure: its “Today’s workout” header shows the wrapping rest message, and its usual Plan action remains available. Workout details, duration, phases, warm-up, Change, and collapse controls are hidden; activity launch remains blocked and returns to Today if rest is detected during preflight.
- A plan should adapt to real behavior, not only to a setup survey.
- AI should personalize and explain, but core progression rules should stay deterministic.
- The system must support sports beyond running.

## Workout Step Effort Contract

- Generated and saved workout-step `target.rpe` uses an integer array of inclusive effort bounds. Fixed effort is `[value, value]`; existing range arrays retain their values and order.
- `services/planning/stepTargets.ts` normalizes finite saved scalar RPE at the shared planning-state response boundary. This covers creation, refresh, Today, upcoming and retained history, plus completion/edit/plan-change responses that embed that state. Other target keys, pace, missing/null targets and existing arrays are preserved.
- New walk, bike, strength and recovery/adaptation prescriptions use arrays. Generated-step persistence also normalizes scalar input defensively. Existing database rows require no migration, reset or plan regeneration; they become readable when fetched from the updated backend.
- Creation success/failure continues through existing plan analytics. Normalization emits no runner values, plan content or additional analytics payload.

## User Inputs

The recommendation engine should combine explicit inputs and observed behavior.

Explicit inputs:

- one primary outcome-oriented objective
- up to two supporting objectives
- event distance and event date when relevant
- one primary activity and optional supporting activities
- preferred days per week
- available time per day or week
- experience level
- confidence and motivation mode
- injury caution or recovery constraints

Do not present consistency as a user objective. Consistency is a planning and adherence strategy used in service of an outcome such as endurance, speed, strength, event preparation, weight change, or health and energy. Treat starting out and returning after a break as baseline context.

One session per week is a valid commitment. The plan should preserve that commitment and may add only clearly optional recovery or mobility work.

Observed inputs:

- recent activity count, time, distance, and frequency
- long-session pattern
- pace or speed profile when relevant
- adherence to prior suggestions
- readiness check-ins
- skipped-day patterns after hard sessions
- gaps in activity and comeback behavior

Plan setup uses the observed inputs dynamically rather than asking every runner the same baseline questions. An established baseline requires six supported activities across three of the last four weeks and an activity in the last 14 days. This deliberately avoids a universal stale-after duration: coverage, recency, and the consequence of the field determine whether the builder infers, confirms, or asks.

For an established baseline, intake derives a single visible setup from synced activities: modalities ranked by frequency, four-week sessions per week, median comfortable duration, an upper-typical duration cap, and the most frequent local weekdays. The runner accepts that bundle once or enters the manual activity, baseline, and schedule controls. Current injury, illness, travel, and schedule changes remain explicit because prior behavior cannot prove that they are still safe or available.

Initial plan generation combines that confirmed goal setup with the backend athlete state computed from recent activities: 7-day and 28-day minutes and distance, longest recent session, active-week consistency, modality breakdown, fatigue risk, prior-plan adherence when available, and learned easy running pace only for duration/distance/calorie estimation. Optional explicit maximal-running benchmarks supply separate estimated main-phase training paces; see `running-benchmarks.md`. Event date controls the initial horizon and base/build/sharpen/taper phase, distance scales long-session progression, and an explicit target time supplies desired event-pace context, which never substitutes for current fitness. Birth date, sex assigned at birth, and weight are versioned planning inputs; weight is also used for calorie targets. The intake AI receives only privacy-filtered aggregates and question state, not raw activity rows, body measurements, free-text constraints, or social data.

Birth date, sex assigned at birth, and weight are required private inputs for personalized plan creation. Weight enables calorie calculations. Height is optional until a validated planning or energy policy needs it. Connected health data may autofill these values, but runners can always enter and correct them manually.

Future inputs:

- HealthKit and wearable recovery signals
- weather
- route or terrain preferences
- social commitments such as club runs

## Personalization Model

Do not let AI invent the full plan from scratch.

Detailed adaptive-engine design lives in `docs/adaptive-planning-engine.md`. Replanning should be event-triggered: user actions and imports create durable `PlanningEvent` rows, then the planning processor reassesses user state and creates a new plan version only when the next 7-14 days materially need to change.

Recommended layering:

1. A structured plan template library defines the allowed progression patterns.
2. A personalization engine selects the right template and tunes its parameters.
3. An adaptation engine adjusts the week and the next workout using recent behavior.
4. AI explains the choice and rewrites the result in guide voice.

This keeps the system trustworthy while still feeling personalized.

## Why Backend Should Own Plans

Recommendation:
- make the backend the source of truth for plan definitions, active plan state, and adaptation logic

Why:

- recommendation logic can improve without an app release
- bugs in progression logic can be fixed centrally
- plans can sync across devices
- analytics and experimentation become possible
- AI orchestration is easier and safer on the server
- a multi-sport system is easier to evolve centrally than in per-client logic

The client should still cache plan data locally for fast rendering and offline access.

## Backend Versus Client Responsibilities

Backend should own:

- template library
- personalization rules
- progression and safety guardrails
- active plan state
- weekly and daily recomputation
- adherence tracking
- AI prompt orchestration
- explanation and guide copy generation
- experiments, versioning, and observability

Client should own:

- plan and Today UI
- local cache
- offline rendering of the last-known plan
- local completion capture before upload
- lightweight fallback suggestions if the network is unavailable
- readiness input and feedback collection

## Multi-Sport Domain Model

Avoid running-specific product primitives such as `5kPlan` or `longRun` at the top level.

Use generic concepts:

- `Goal`
- `Sport`
- `PlanTemplate`
- `ActivePlan`
- `PlanWeek`
- `PlannedSession`
- `CompletedSession`
- `PlanAdaptation`
- `ReadinessCheckIn`
- `GuideRecommendation`

An active plan has one primary objective. Supporting objectives and activities tune the same plan; they do not create parallel active plans with competing schedules. Plan stimulus first, then translate each session through a modality adapter. Never silently translate an unsupported modality into running.

Recommended high-level definitions:

- `Goal`: the user's outcome, such as event preparation, endurance, speed, strength, weight change, or health and energy
- `Sport`: run, walk, ride, strength, mobility, mixed, and future types
- `PlanTemplate`: the versioned progression blueprint
- `ActivePlan`: one user's personalized plan instance
- `PlanWeek`: a generated week with targets and session slots
- `PlannedSession`: one suggested workout or recovery action
- `CompletedSession`: the normalized record of what actually happened
- `PlanAdaptation`: a record of what changed and why
- `ReadinessCheckIn`: user-reported daily state
- `GuideRecommendation`: the Today card content and rationale

## Plan Template Design

Templates should be structured and versioned.

Each template should define:

- supported sports
- supported goal types
- baseline duration in weeks
- recommended sessions per week range
- progression pattern
- recovery week cadence
- workout type mix
- parameter bounds
- eligibility rules

Example template families:

- `run_5k_beginner`
- `run_10k_improver`
- `run_half_beginner`
- `run_comeback`
- `walk_consistency`
- `walk_to_run`
- `ride_endurance`
- `strength_consistency`
- `hybrid_endurance_strength`

Current iOS/backend MVP note:

- the app now ships a local plan library with structured `weeks -> workouts -> steps`
- the current catalog still contains consistency and comeback families alongside 5K, 10K, 10 mile, half marathon, marathon, and base-building plans; the plan-setup redesign in `docs/new-user-onboarding.md` removes consistency from user-facing objectives and treats comeback as starting context
- Outbound-authored plans are benchmarked against established road-running structure rather than copied from copyrighted public plans: mostly easy running, one controlled quality day, progressive long runs, cutback weeks, and event-specific tapers
- MIT open-source imports remain as compatibility/fallback content, but high-volume imported half-marathon plans should not lead normal recommendations
- retained imported plain-text plans are normalized into Outbound workout kinds and step lists, and rest days are represented as rest placeholders rather than 30-minute scheduled workouts
- the backend now applies a curation layer in `backend/src/data/curatedTrainingPlanTemplates.ts` over the raw exported catalog before seeding and fallback; deployed backends load the active catalog from Prisma `TrainingPlanTemplate`, `TrainingPlanWeek`, `TrainingPlanWorkout`, and `TrainingPlanWorkoutStep` tables. A stored workout may omit `guideCue`; catalog reads use its `purpose` as the guide cue in that case so the client contract remains non-null.
- the backend is now the source of truth for recommendation candidates, active-plan state, current-week progress, and Today adaptation
- adaptive plan weeks follow the account-local Monday–Sunday calendar. The first week is partial when the plan starts midweek; new generation omits pre-start dates without concentrating the full weekly dose. Existing scheduled dates and completed identities remain intact. See `account-calendar.md` for the timezone and calendar context contract; every required generated workout counts, optional support is extra, and `isKeyWorkout` identifies the most important training stimulus
- `GET /v1/planning/state` returns the complete current plan-version workout window in `workouts` alongside the bounded future-only `upcoming` list, allowing clients to retain completed-session progress and group the generated 14-day window into two plan weeks
- `today` and Today suggestions include only a required workout on the account-local current date. On an active-plan rest day the suggestion returns a `scheduled_rest_day` reason with no primary workout; clients retain future sessions in Plan Details and do not offer them as today's Planned launch.
- Active Plan Details on iOS and Android leads with the plan/race-goal line and compact management actions, then the full issued rolling schedule grouped into account-local Monday plan weeks. Rows use a date tile, larger workout title, brief target/duration/effort and icon-only status; there are no aggregate progress stats or bar. A matched same-day adaptation supplies the row and detail prescription while preserving the issued workout's identity/status. Tapping a row opens a full-width workout page over the retained parent; Back returns to the same schedule position. The page shows available summary/guidance, available exact phase timing, current-fitness pace ranges and a plain 1–10 effort explanation. Optional same-day mobility appears in a separate detail card with its own prescription/status, or as a standalone row when its date has no primary workout. Undated issued workouts remain visible in a separate group. Android localizes exact built-in catalogue/adaptor phase labels and instructions, including numbered and distance recipes; unknown or user-authored prose passes through unchanged. Broad training context and benchmark management remain below the schedule; missing focus prose and notes are not invented.
- In active Plan Details, only the dated week containing the current account-local date is initially expanded; other dated weeks start collapsed. Each dated week header toggles its rows accessibly, while workouts within expanded weeks remain independently actionable. Undated issued workouts remain shown in their separate group. The benchmark summary uses a compact title/action row, source/date, and a short explanation distinguishing estimated current-fitness paces from goal pace or effort fallback; its editor retains the existing behavior.
- Each dated Plan Details week also shows a completed time/distance row while collapsed or expanded. It sums actual moving time and distance from locally available activities linked to that week's completed issued workouts (including optional sessions), deduplicates activity identities, and respects distance-unit preferences. These totals do not change prescription-based progress. No completed workouts shows zero; missing associated activity metrics shows “Completed totals unavailable” rather than prescribed or partial totals. Existing account history synchronization populates the activity repository; deleted or uncached history can leave totals unavailable. This static summary reuses existing Plan Details/week-disclosure analytics without sending exact activity metrics.
- Race Plan Details shows compact current/upcoming phase rows below the schedule. On iOS, each phase shows its roadmap start/end as a localized account-calendar date range, independent of issued workouts; a single-day phase shows one date, and invalid boundaries show Dates unavailable. These are broad phase boundaries rather than issued schedule coverage. Android retains issued-workout date coverage. Past phases are omitted on both clients. The separate race-goal disclosure retains saved-goal details and editing.
- iOS and Android Plan Details expose Change plan and End plan as visible text actions, including while the week snapshot is loading. End plan requires confirmation; cancelling preserves the plan. Confirming retains the existing clear-plan operation and analytics; saved activities remain available.
- Android Today opens the shared Plan Details presentation from the planned card title and explicit Details/Plan actions. Active plans retain the measured sheet with trailing Done, a large page title, compact management actions and rounded schedule/context sections. Opening a workout uses a full-screen page over that sheet, with toolbar/system Back returning to its retained scroll position and Done closing Details. Ending a plan reports transient results and refreshes only after the server mutation succeeds.
- Android, without an active plan, can show a cached/available same-day daily recommendation in the same layout with its actual duration, effort, purpose and complete wrapping workout phases. Change workout remains available, and Set up a training plan is an explicit separate action. Missing multiweek/race data and End plan are omitted. Explicit card detail actions still open Details; selecting Planned in the launch dock instead opens plan setup when a fresh snapshot confirms no active plan, or selects today's planned workout when an active plan exists. If the selector is tapped while plan state is unresolved, it refreshes without opening Details or changing the selected activity. Details opened from a card retain their syncing/Retry/Done resolution flow. Ending a known active plan only dismisses Details. On iOS, Today does not surface the plan-independent daily recommendation when there is no active plan; selecting Planned opens plan setup. The no-plan entry-point behavior is documented in `new-user-onboarding.md`.
- Android caches the current planning contract, including complete `workouts`, under `planning.state.v2`; older snapshots are not migrated. Ending a plan serializes with refresh and clears only matching plan/suggestion caches across locales, preserving unrelated freestyle suggestions. No Room schema or account-data reset is needed. Rebuild with `cd android && ./gradlew :app:assembleDebug`.
- The shared Plan Details sheet keeps its measured height stable while scrolling by measuring only the scroll viewport against the sheet offset and bottom insets. Preserve the fixed outer sheet height and normal sheet drag dismissal when changing this layout; avoid feeding the animated sheet position back into its own height measurement.
- Today’s Change workout uses **Apply** to save today’s selection and refresh canonical state without starting recording. iOS uses a compact sheet with an anchored Current → New comparison, one reason menu, inline Easier/Shorter/Rest choices (one menu when space or text size requires it), a small duration field and at most three useful presets. Apply stays in a trailing pinned action row and is disabled until the selection is valid; Cancel stays in the toolbar. Large text and keyboard editing allow the comparison to scroll so inputs and actions remain reachable, with Done beside Apply while editing. Sheet height follows measured content with a large detent available; catalog phase details expand within the editor. The comparison preserves title, exact whole-session duration/distance and effort: Less time accepts 5–360 whole minutes strictly shorter than the current session; Low energy offers adjustable Make easier, Make shorter and Rest today; soreness defaults to rest. Targeted replacements explain that intervals and other targets are removed; already-easy sessions avoid that extra explanation. Choose another workout uses the existing server catalog for the same sport, then shows its exact timed phases or its distance goal and clearly labeled time estimate. Timed catalog totals include all phases (for example, the beginner run/walk is 28 min 30 sec). Distance estimates use 7 min/km, with distance remaining the execution goal. If an existing calibration or local customization currently leads Today, its title/duration remains the current preview and adjustable time is conservatively bounded by both that displayed session and the canonical recommendation. Apply makes the saved selection take priority over calibration without completing it. Cancel has no mutation. Android retains its existing reason-specific choices.
- `POST /v1/personalization/adjustments/apply` requires displayed suggestion/workout IDs, valid UTC date, choice, bounded whole minutes and a UUID idempotency key. Explicit `action=easy|shorter|rest|catalog` supports iOS choices; omitted actions use the existing reason defaults. Catalog Apply sends only ID and version, which the server validates and resolves authoritatively. The server rechecks the current suggestion, exact duration, date, latest plan version and safety, then atomically replaces the exact planned workout’s blocks/targets or persists a day-bound standalone override. Catalog structure and version are stored in the canonical override and planned prescription; iOS reuses catalog localization to rebuild the same steps, cues, targets and guide reference after fetch/cache/relaunch. Planned sessions retain their planned-workout reference for completion attribution; the live-coach compiler resolves the stored catalog identity into its authoritative guide. Rest marks the same-day planned workout skipped. A one-off shorter choice does not alter the weekly short-session preference. No schema reset/migration is required.
- Apply is separate from readiness evidence and unsolicited plan proposals, which retain their own informed confirmation. Optional existing notes stay private adjustment context and never go to AI; the iOS change flow has no free-text interpretation. Duplicate taps are blocked and ambiguous retries retain the request key. Offline/save failures show temporary feedback and never queue the change. New readiness, safety guidance, plan replacement, day rollover or the latest activity invalidate the daily override; rest survives a rolling-window refill within the same plan. Deploy these backend action/catalog extensions before distributing the new iOS flow; this implementation does not deploy or release either component. Build with `cd backend && npm run build` and the iOS build-only command in `docs/build-test-device.md`.
- generated workout schedule timestamps represent logical training dates; clients preserve the UTC year/month/day components when presenting or scheduling them so timezone conversion cannot shift a workout to the preceding local weekday
- iOS public browsing uses the server catalog contract below; `/planning/recommendations` remains the separate personalized shortlist. No bundled recipe or local recommendation-tuning fallback remains.
- Catalog version 4 removes the pace target from Recovery 20 to match its existing ignore-pace instructions and make the reviewed RPE 1–3 timed recipe eligible for explicit recovery changes. Other catalog recipes are unchanged. A cached earlier version must refresh before Apply.
- iOS fetches the plan-independent guided workout catalog from authenticated `GET /v1/planning/standalone-workouts` and caches the last good response for offline use. The server-owned `backend/src/data/standaloneWorkouts.json` catalog defines workout copy, targets, timed steps, source references, prerequisites, safety notes, and structured distance- or time-triggered guide instructions; the app no longer bundles standalone workout definitions. Source material is used as a design reference, while all guide copy is original Plainstride editorial content.
- iOS curated-workout catalog decoding and localization run off-main; unchanged responses do not republish rows. Each opening refreshes the server catalog with last-good offline fallback. The Curated button opens one retained UIKit hosting controller through `StandaloneWorkoutPresenter`, so activity refreshes cannot recreate the open picker. The picker owns loading, navigation and scrolling; selection returns to the activity coordinator. Theme, appearance, locale and text-size changes propagate without replacing its root view. Cards use eager layout without scroll-restoration commands. Today replacement keeps its recovery filtering and Apply flow; existing open/selection analytics are unchanged.
- Starting a standalone workout sends only its catalog ID/version plus the compact client workout summary. The backend resolves the authoritative guide instructions into the existing Gemini start plan, and iOS executes the cached triggers through the same live-coach phrase selection, planned-audio cache, streaming TTS, fallback, cooldown, route-priority, and analytics pipeline used by reactive coaching.
- The top guide pick should stay personalized and short, but the More Plans picker should show the broader public plan catalog so users can browse credible presets beyond the current recommendation shortlist.
- Android More Plans and recommendation Plan Details use full-screen scrolling navigation pages with a trailing Done action and a collapsed title while scrolling. Details keep More plans and Use this plan in a bottom inset; the actions wrap on narrow/large-text layouts, the stat grid becomes one column above 1.3× font scale, and preview weekdays move above workout summaries for narrow or large-text layouts. Existing active-plan details retain their sheet presentation and management operations. The local-only picker fixture is documented in `android-build.md`.

## Personalization Parameters

Templates should be tuned with structured parameters rather than free-form AI output.

Recommended parameters:

- total plan length
- sessions per week
- target weekly minutes
- target weekly distance when relevant
- long-session starting point and progression
- pace or effort bands when relevant
- workout intensity mix
- recovery emphasis
- optional versus required sessions
- hard day spacing

Important rule:
- do not auto-prescribe load that materially exceeds the user's demonstrated recent baseline unless they explicitly choose a stretch goal

## Today Recommendation Model

Even with a multi-week plan, the most important output is today's best next action.

The recommendation engine should consider:

- today's planned session
- readiness state
- recent completed sessions
- missed sessions
- recovery spacing
- available time
- focus urgency, such as event countdown

Potential outcomes:

- do the planned session as written
- shorten it
- swap it with a lighter alternative
- move intensity later in the week
- recommend recovery, mobility, or rest
- suggest a catch-up only when it is safe and helpful

The guide voice should explain the recommendation in human language.

## Activity Suggestion Model

The Home `Now` activity suggestion should come from the backend planning engine.

Endpoint:

- `GET /v1/planning/activity-suggestion`

Backend responsibility:

- use the active plan if one exists
- use synced activity history when no active plan exists
- consider today, the last 7 days, and the last 28 days
- select from reviewed guide-used workout archetypes
- return clear, concrete session details rather than vague labels

Client responsibility:

- render the backend response
- cache the latest valid response for offline display
- avoid creating a competing local suggestion engine
- fall back to freestyle start or cached plan content when offline and no valid suggestion cache exists

Plan coordination rules:

- If an active plan has a workout today, the suggestion card should show that workout first.
- Reading today's suggestion keeps the active uncompleted planned prescription primary (`todayPlannedWorkout`); the read does not itself replace the slot. Explicit Change workout Apply owns the user's one-day change; separate documented plan-version generation may update future prescriptions on refill, policy or goal events. Logging another activity today does not complete or replace that slot; observed-baseline advice also does not silently replace it.
- Load/readiness concerns preserve the prescription and show visible recovery advice plus Change workout, including collapsed cards. `recovery_advised` means conservative choices are required; `recovery_change_recommended` additionally means the current prescription still needs a gentler choice. Advice is not an approved replacement. `adjustedFromPlan` represents an applied choice.
- If the user completed today's planned workout, the card should usually recommend rest or optional recovery, not a second workout.
- If no active plan exists, Android's card can show a standalone adaptive suggestion. iOS Today currently does not surface that suggestion; its Planned entry point opens plan setup instead.
- Pain or illness retains binding rest guidance. Load/readiness concerns recommend recovery without presenting the planned hard session as safe: explicit Apply accepts rest or a short very easy recovery recipe, never a harder/longer session. With no active plan, existing conservative suggestion behavior remains.
- Optional recovery for an active plan follows a required slot with canonical status `completed`, before falling through to the next scheduled session. This does not change the existing linked-completion quality/status contract.

The card should answer four questions:

- what exactly am I doing?
- how hard should it feel?
- why is this the right next action?
- how does it relate to my plan, if I have one?

Good suggestion examples:

```text
30 min easy run
Conversational effort
5 min easy warmup + 20 min relaxed run + 5 min easy cooldown
Why this: You have not trained today and your recent week supports easy aerobic work.
```

```text
25 min walk-run return
Gentle effort
5 min walk + 6 x 1 min jog / 2 min walk + easy finish
Why this: You are returning after a gap, so this builds rhythm without pretending it is a normal training week.
```

```text
30 min easy run + strides
Easy with relaxed speed
20 min easy + 4 x 20 sec relaxed strides + cooldown
Why this: You have recent consistency and readiness is good, so a small neuromuscular touch is useful.
```

Avoid vague suggestion names:

- `Tiny reset`
- `Fresh vibe`
- `Confidence lap`
- `Repeat yesterday's vibe`

These can work as guide flavor inside explanatory copy, but they should not be the session title.

Canonical archetypes for V1:

- easy run
- easy ride
- recovery run
- recovery spin
- walk-run return
- easy run with strides
- progression run
- fartlek
- threshold intervals
- hill repeats
- long easy run, usually plan-driven
- mobility add-on, never the main standalone suggestion

## Adaptation Rules

Adaptation should happen at two levels:

- daily adaptation for today's best next step
- weekly adaptation for the shape of the upcoming week

Daily adaptation examples:

- low readiness turns `40 min easy` into `20 min easy`
- missed yesterday moves a workout instead of stacking intensity
- a hard session yesterday makes today recovery-first

Weekly adaptation examples:

- poor adherence lowers next week's volume or number of required sessions
- stable adherence increases load gradually within safe bounds
- repeated low readiness adds a lighter week
- steady over-performance can unlock a higher-volume branch

## AI Role

Use AI for:

- mapping survey answers and messy history into structured plan inputs
- producing candidate-plan explanations
- rewriting plan summaries in guide voice
- generating weekly and daily rationale
- suggesting alternatives when the user deviates from plan

Do not rely on AI alone for:

- progression ceilings
- injury-risk safeguards
- event countdown structure
- recovery spacing
- hard constraints by sport

Recommended system pattern:
- rules engine for plan correctness
- AI layer for personalization, summarization, and communication

## API Shape

The client should not need to recreate plan logic locally.

Current backend namespace:

- `/v1/planning`

Current and target endpoints:

- `GET /v1/planning/state`
- `GET /v1/planning/today`
- `GET /v1/planning/activity-suggestion`
- `GET /v1/planning/goals`
- `POST /v1/planning/goals`
- `DELETE /v1/planning/plan`
- `POST /v1/planning/readiness`
- `POST /v1/planning/workouts/:id/complete`
- `POST /v1/planning/workouts/:id/skip`
- `POST /v1/planning/plan/rebuild`
- `GET /v1/planning/adjustments`

Suggested responsibilities:

- `GET /v1/planning/state`: return the app-shaped training plan state for the current authenticated user, including active plan, current week, Today workout, upcoming workouts, athlete state, and latest adjustment
- `GET /v1/planning/today`: return today's planned workout and plan adjustment context
- `GET /v1/planning/activity-suggestion`: return the single Home `Now` activity suggestion, plan relationship, real workout steps, alternatives, and cache metadata
- `GET /v1/planning/goals`: return current goal and active plan summary
- `POST /v1/planning/goals`: create or replace the user's training goal and generated active plan
- `DELETE /v1/planning/plan`: clear the active plan and return fresh recommendation state
- `POST /v1/planning/readiness`: record readiness and trigger same-day reassessment
- `POST /v1/planning/workouts/:id/complete`: link a completed activity to a planned workout and trigger adaptation
- `POST /v1/planning/workouts/:id/skip`: mark a planned workout skipped and replan without cramming missed work
- `POST /v1/planning/plan/rebuild`: force a near-term replan when preferences, schedule, or manual user action requires it
- `GET /v1/planning/adjustments`: return recent plan adjustment events and explanations

Current implementation notes:

- Adaptive planning routes live in `backend/src/routes/planning.ts` and are mounted under `/v1/planning`.
- Planning orchestration lives in `backend/src/services/planning/planningService.ts`.
- Durable planning events, athlete-state calculation, adaptation, scoring, and modality adapters live under `backend/src/services/planning/`.
- Synced `Activity` rows are assumed to be available to the backend before activity suggestions are generated.
- iOS should cache the last active plan/week/today/activity-suggestion response for offline rendering.
- The old local `DailyMotivationEngine.makeSuggestions` behavior should become an offline fallback only, then be replaced by cached backend responses plus conservative freestyle fallback.

## Suggested Response Shapes

Keep responses structured and typed.

`Plan recommendation` should include:

- candidate id
- focus summary
- sport set
- duration in weeks
- sessions per week
- rough week shape
- why this fits
- tradeoffs

`Active plan summary` should include:

- active plan id
- focus
- current phase
- start and target dates
- sports involved
- plan status
- current week progress
- next key session

`Today` should include:

- recommendation type
- title
- duration or effort target
- sport
- structured workout payload when relevant
- guide explanation
- fallback easier option
- confidence or rationale metadata for internal use

`Activity suggestion` should include:

- status: `suggested`, `restRecommended`, or `noSuggestion`
- source: `plan`, `adaptive`, or `recovery`
- relationship to plan: `todayPlannedWorkout`, `adjustedFromPlan`, `planFallback`, `noPlanSuggestion`, `optionalRecovery`, or `rest`
- concrete title such as `30 min easy run`, not mood copy
- modality and training stimulus
- duration, effort label, intensity model, and optional intensity target
- why this is recommended
- structured steps that the start screen and live guide can use
- alternatives only when they are safe and clearly different
- cache metadata: generated time, valid date, expiry, plan version, and latest activity watermark
- decision metadata for observability and debugging

## Session Modeling

Planned and completed sessions should share common normalized fields.

Recommended fields:

- sport
- session category
- planned duration
- planned distance when relevant
- effort target or pace band when relevant
- structured steps when relevant
- optionality
- completion status
- completion deltas

Session categories should be cross-sport friendly:

- easy
- long
- interval
- tempo
- recovery
- walk
- strength
- mobility
- rest

## Data and Storage Guidance

Keep template definitions versioned and reviewable.

Recommended storage split:

- template catalog in versioned backend config or database
- active plans and generated weeks in database
- adaptations and user feedback in database
- guide explanation text stored with generation metadata when useful for debugging

Version important objects:

- template version
- personalization algorithm version
- adaptation engine version
- AI prompt or strategy version

This makes retrospective analysis and migrations much easier.

## Observability

Plan quality should be measured, not guessed.

Track:

- recommendation acceptance rate
- plan completion rate
- week-over-week adherence
- plan abandonment rate
- frequency of plan adaptations
- how often easier alternatives are chosen
- retention impact by plan type

Useful breakdowns:

- by sport
- by goal type
- by onboarding recommendation path
- by low-readiness versus high-readiness users

## UX Flow Recommendation

Recommended product flow:

1. User chooses a focus.
2. User answers a short setup survey.
3. Backend recommends 1-3 plan options.
4. Guide explains the best-fit option in human language.
5. User accepts or tunes difficulty.
6. Today starts reflecting the active plan immediately.
7. Daily and weekly check-ins adapt the plan over time.

Avoid:

- forcing users into a dense calendar first
- showing failure-heavy copy for missed days
- making users manually rebuild the week after every miss

## V1 Scope

Ship first:

- backend-owned plan templates
- one active plan at a time
- running and walking only
- focus types for consistency, comeback, 5K, 10K, 10 mile, and half marathon
- deterministic personalization from survey plus recent history
- daily Today recommendation from active plan plus readiness
- weekly plan view with simple adaptation
- AI explanation and guide voice, not full free-form planning

Defer:

- full multi-sport hybrid plans
- advanced pace targeting
- strength block periodization
- shared guide plans between users
- heavy calendar editing
- complex wearables-first recovery models

## Current Implementation Status

Implemented now:

- predefined running templates for consistency, comeback, 5K, 10K, 10 mile, and half marathon
- backend planning routes under `/v1/planning`
- one active plan at a time
- backend event queue, athlete-state calculation, adaptation, scoring, and modality adapter foundations
- weekly plan-progress summary on Today
- iOS cache for active plan/week/today state

Still deferred:

- backend-owned `GET /v1/planning/activity-suggestion`
- full replacement of local generic suggestion logic with backend-rendered suggestions
- non-running plan templates exposed in product UI
- richer weekly adaptation and rescheduling
- AI-generated explanations backed by plan-specific server context

## Phase Plan

### Phase 1: Structured Plan Foundation

Goal:
- prove that users want Outbound to tell them what to do today and this week

Build:

- backend plan template catalog
- onboarding survey additions
- recommendation endpoint
- active plan creation
- current week generation
- Today recommendation endpoint
- client plan summary and week UI

Success signals:

- users accept plans
- daily recommendation taps increase
- plan users return more often than non-plan users

### Phase 2: Adaptive Weekly Guidance

Goal:
- make plans feel responsive rather than static

Build:

- readiness-driven daily adjustments
- adherence-based weekly adaptation
- adaptation history and reasoning
- weekly review summary
- better explanation copy

Success signals:

- fewer abandoned plans
- better completion of weekly sessions
- more recovery-option acceptance without churn

### Phase 3: Expand Beyond Running

Goal:
- evolve from race-plan support into a broader guidance platform

Build:

- walking-first and return-to-movement plans
- cycling templates
- strength and mobility session support
- mixed-sport goal definitions

Success signals:

- meaningful adoption outside pure running plans
- similar adherence quality across sports

### Phase 4: Deeper Intelligence

Goal:
- make the system feel increasingly personal without losing trust

Build:

- richer historical modeling
- better performance estimation
- HealthKit and wearable-informed adaptation
- smarter alternative workout generation
- more autonomous re-planning with strong guardrails

## Implementation Notes For Outbound

Near-term fit with current product:

- Today remains the primary surface for plan output
- the existing focus language from `docs/goals-progress.md` should remain the user-facing framing
- readiness input from `docs/motivation-ux.md` should feed daily adaptation
- the assistant from `docs/assistant.md` can explain plans, answer `why this today?`, and help the user change focus

Recommended first visible surfaces:

- focus setup card on Today
- plan recommendation card stack
- active focus and week-progress card
- today's planned session card
- post-activity reflection that references plan progress

## Open Questions

- Should V1 allow one active plan only, or one primary plan plus optional side routines such as mobility?
- How much plan editing should users get before backend adaptation becomes the main mechanism?
- Should the first non-running expansion be walking, strength, or a simple mixed consistency plan?
- Should guide personas only rewrite explanations, or should they slightly alter recommendation framing too?

## Saved race goals

Both clients show saved race distance, logical event date, finish/performance/target-time intent, countdown, current phase, broad phase dates, and the separate detailed-session horizon in Plan Details. Edit goal opens a prefilled editor for that goal, without identity onboarding. The editor also supports weekly frequency, maximum total time, explicit short-session consent, and optional mobility. Saving uses `PATCH /v1/planning/goals/:id`, retains goal/plan identity and completed history, and updates future prescriptions atomically. Standard product copy and adaptation explanations are localized in English, Spanish, and Simplified Chinese; analytics excludes goal values and text.

The policy, automatic activation, refill, and concurrency contract lives in the Race-plan policy section of `docs/adaptive-planning-engine.md`. Required-session counts and time exclude optional support; the schedule keeps support visible with an Optional label.

## Running source progression and constraint notices

Running catalogue activation uses an explicitly supplied race date only; nominal source weeks do not invent a deadline. Plan Details distinguishes source-week progress from conditional calendar estimates and shows when the current schedule/recipe needs review. Existing Change plan actions open the picker and plan builder to create a replacement plan with the desired schedule/explicit shorter-session allowance, or select another programme. They do not edit current catalogue progress in place; a later date is never presented as a safety guarantee. New schedule/programme validation preserves failed drafts and requires an explicit shorter-session allowance rather than silently changing frequency or caps. See `running-planning-implementation.md` for the owning policies/evidence and `performed-workout-sync.md` for durable completed-prescription attribution. Generic page vocabulary localization remains under Bruce’s separate deferred page scope.

Existing running plans remain readable when aging evidence makes their current schedule unsupported. They retain issued workouts and show schedule review through the existing replacement-plan guidance; they do not silently change frequency, caps, shorter-session consent or source progression. New or explicitly submitted goals still undergo strict admission. `running-planning-implementation.md` owns the bounded review-marker/read-projection contract and evidence.


## Cached public plan browsing

- Both public pickers consume authenticated `/planning/catalog`; see Server-owned public catalog below. There is no Android bundle/exporter or client tuning. Both use the server order and filter only the canonical active template.
- iOS stores a versioned account/locale snapshot off-main; Android uses the existing account cache under `planning.public_catalog.v1`, canonicalizing regional app locales to `en`, `es`, or `zh-Hans` and sending the same locale in its request header. Both refresh on each opening. First uncached offline opening shows loading/failure with Retry; cached results remain browsable through refresh failure. Successful empty results replace the last-good snapshot. Account/language changes clear visible data and obsolete responses cannot publish.
- iOS selection waits for canonical server acceptance and durable checkpoint before changing the active plan or dismissing the picker/detail. Duplicate submissions and dismiss-while-saving are disabled. A temporary localized toast reports failures; catalog conflicts refresh the list for a new selection. Offline active workouts/reminders continue from the existing durable issued planning state; recipes are never expanded on-device into a schedule.
- Android first resolves its account/locale catalog cache before showing loading feedback. Available cached results (including a successful empty catalog) render while automatic refresh runs silently. Progress appears only after confirming no cache, or for an explicit Retry; a Retry with cached content uses an overlaid Material indicator with the existing localized refreshing accessibility label, preserving card scroll geometry. Retry is the existing manual refresh entry; there is no pull-to-refresh gesture. Error/Retry and activation feedback remain visible.
- Presentation retains the existing native adaptive layout, original catalog prose, first two weeks/three positive-duration workouts and accessible controls. Both clients consume server display metadata. Canonical DB recipes may differ from the removed Swift preview recipes; exact issued workouts always remain server-owned.
- Analytics retain `planning_surface_opened(source_type=plan_picker)` for list entry and `training_plan_recommendation_selected` for canonical activation outcomes. Android catalog refresh uses only `feature_exposed(feature=public_plan_catalog,result=refreshed|failed)`. Catalog IDs, recipe contents and local training statistics are never analytics properties. Build/source checks do not establish on-device rendering, TalkBack, large-font/theme/localization layout, or activation behavior; those require separate device verification.

## Server-owned public catalog

- Authenticated `GET /v1/planning/catalog` returns the eight public recipes in base-30, consistency, comeback, 5K, 10K, 10-mile, half, marathon order. The database catalog (with the existing curated server fallback when unseeded) is the sole recipe source for browsing and activation. Old raw Swift previews can differ from these canonical recipes; no client recipe or tuning remains authoritative.
- Response includes `contractVersion=1`, canonical `locale`, `generatedAt`, `tuningPolicy`, recipe/display-vocabulary `catalogVersion`, and fully tuned recommendations with `selectionSource=public_catalog`. Display metadata lives under `template.display` and `workout.display`; localized vocabulary is display-only and never defines recipes.
- Public tuning uses all sports over the last 28 account-calendar days, four-week averages, the existing rounding and focus/session/minute clamps, seven-day comeback, account-local Monday momentum, and completed-today precedence. Browsing and public activation call the same helper with one request time and account zone. Legacy personalized recommendation ranking/freshness is unchanged.
- Public activation accepts `constraints.catalogVersion`; changed recipes, display vocabulary, or tuning policy return HTTP 409 `plan_catalog_refresh_required`. Clients retain offline browsing and refresh before resubmitting. Older public callers without a version remain accepted. Activity changes retune on activation without invalidating recipe identity. Profile, feasibility, schedule and programme safety checks remain mandatory.
- The endpoint is `Cache-Control: private, no-store`; app-owned account/locale last-good persistence supplies offline browsing. The operational `public_catalog_loaded` diagnostic carries only `result=content|empty`; catalog/version, account identity, locale, activities and tuned values are excluded.

- Canonical catalog display metadata currently translates exact known title/focus/effort vocabulary and duration formatting. Subtitle, summary, rationale, tradeoff and unknown editorial prose retain the existing authored content; this change does not assert complete editorial translations. Numeric metadata and recipe identity remain canonical across locales.
- Localization for new catalog feedback is authored in `Localizable.xcstrings`, routed by the dedicated `plan_catalog` module to `plan_catalog.xml`; regenerate/check with `shared-resources/scripts/generate-android-strings --module=plan_catalog [--check]`. Existing unrelated full-generator drift is outside this change.

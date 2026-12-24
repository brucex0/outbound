# Product Analytics

- Production Garmin receiver: `garmin_import_result`, `schema_version=1`, emits bounded `accepted|manual_update_disabled|missing_duration` after successful receipt handling. The last two acknowledge validated records intentionally excluded from import; no IDs, metrics or payload values are logged, and no product telemetry delivery is added. See `garmin-integration.md` for acknowledgement and retry semantics.
- Local Garmin summary fixture: `garmin_import_result` logs only `schema_version=1` and bounded `result=created|duplicate|unsupported|identity_mismatch|invalid_payload|persistence_failed`. Failures additionally carry the fixed operation `local_activity_import`. No identifiers, activity metrics, dates, raw payloads or credentials are included. This standalone harness emits console events only; it does not send production analytics. See `garmin-integration.md` for the fixture and production prerequisites.

Open this when defining product events, measuring feature adoption, changing analytics providers, or reviewing analytics privacy.

## Goal

Use analytics to answer a small set of product questions:

- Do runners discover a feature?
- Do they configure it and start an activity with it?
- Does it work through activity save?
- Do they use it again?
- Which combinations make activity starts, saves, and retention more likely?

Measure decisions and outcomes, not every tap. An event must support a product decision, funnel, reliability check, or privacy obligation.

- Route discoverability reuses `activity_configuration_changed`: `change_type=route_entry` with the opening mode `selection_type=generate|nearby|saved`, and explicit mode changes use `change_type=route_library_tab` with the same three bounded values. The existing iOS dock-intent event additionally retains `selection_type=launch_dock`. Preview/detail and explicit selection retain existing route events. No search text, route/creator names, IDs, geometry, coordinates or exact workout targets are included.

## Nutrition beta (iPhone)

`nutrition_beta_exposed`, `nutrition_advice_viewed`, `nutrition_advice_explained`, `nutrition_log_saved` and `nutrition_log_deleted` measure discovery, source review and successful local log operations. Diary events `nutrition_journal_viewed`, `nutrition_journal_date_changed`, `nutrition_history_viewed`, `nutrition_food_repeated` and `nutrition_association_changed` measure diary/history discovery, editable repeat drafts and explicit association changes. Each has no feature properties; shared app context follows the standard contract. Food/drink content, portions, consumption timestamps, workout identifiers and health information are never included. See `docs/nutrition-beta.md` for the local-only storage boundary.

## Wear recording and recovery

Android `wear_session_joined` records only `source=watch` when the phone joins a Watch owner. `wear_activity_recovery` records only `result=saved|review_required` for the durable recovery outcome. Explicit review emits `wear_recovery_review_resolved` with only `selection_type=skip|import_anyway`. No session/account identifiers, timestamps, routes, sensor readings, or workout metrics are included.

## Current State

- iOS and Android profile activity restrictions emit `feature_exposed(feature=profile_activities_restricted)`; profile Connect outcomes emit `feature_exposed(feature=profile_connection_request, result=success|failure)`. Existing profile-open and page-load events remain unchanged. Names, account/person identifiers, relationship IDs, and errors are excluded.

The app already has a provider-neutral foundation in `Core/Analytics`:

- `AnalyticsService` defines initialization, event, identity, property, and screen operations.
- `AnalyticsManager` fans operations out to one or more providers.
- `FirebaseAnalyticsProvider` and `NoOpAnalyticsProvider` are the only adapters.
- Firebase Analytics is linked through Swift Package Manager and is selected when Firebase configuration is available.
- `ProductAnalyticsEvent.swift` defines the canonical event names, property keys, scalar values, privacy allowlist, and coarse buckets.
- `AnalyticsManager` validates events, adds shared app/OS/language/authentication context, and fans the same canonical event out to every configured provider.
- Authentication identity is synchronized at the app root with the opaque Plainstride account ID and cleared when the authenticated user disappears. On both iOS and Android, Firebase collection is disabled before authentication and enabled only after that account ID is set, so anonymous app-open/session activity does not inflate registered-user dashboards. Android also drops events at the provider-neutral facade until a nonblank account ID is installed.
- Authentication recovery emits `authentication_session_recovered` with only a bounded recovery reason so rotation races and preserved transient failures can be monitored without sending credentials, account details, or raw errors.
- Legal surfaces emit `legal_document_opened` with only the document type and bounded entry source. Material Terms reacceptance emits presentation and completion events with the public integer Terms version and success/failure; it never sends document text, URLs, acceptance timestamps, account details, or errors. The backend account row, not analytics, is the acceptance record.
- The activity flow emits setup exposure, configuration, start/pause/resume/finish/save, discard-prompt, confirmed-discard, goal-threshold, live-workout-panel display changes, music, route-selection, shoe-selection, photo, and group-run events. Completed-activity photo viewing uses `photo_previewed` with only the opening surface and `photo_zoomed` with only the activity-detail surface plus the coarse `pinch` or `double_tap` control; neither event includes photo, activity, route, or location identifiers. `live_workout_panel_display_changed` contains only `expanded` or `collapsed` plus the originating `camera` or `map` surface; it excludes metrics, workout facts, route data, coaching text, and interaction duration. The discard events contain only coarse duration, distance, photo-count, and goal-completion buckets; they never include activity identifiers or exact workout facts. Interrupted-session UI recovery emits `activity_recovery_presentation` with only the direct-render result, a bounded recovery source (`recording`, `awaiting_save`, or Debug-only `run_simulation`), and a coarse render-attempt bucket; Debug local test-group recovery also emits `feature_exposed` with only `feature = test_group_recovery`; photo recovery emits `activity_photo_recovery` with only a coarse count and whether the restored set included a pre-run photo. Both exclude image content, workout details, route data, coordinates, timestamps, and session identifiers. Interrupted-workout music recovery emits only success/failure plus the bounded recovery source (`already_playing`, `existing_queue`, `rebuilt_selection`, or `unavailable`), never playlist or track metadata.
- The iPhone activity journal reuses `feature_exposed(feature=activity_journal)` with bounded results `saved|cleared|searched|filtered_by_tag|opened_detail|opened_editor|synced|reconciled`. Search, tag usage and opening a journal disclosure are counted once per relevant presentation. Sync results count accepted writes or stale-revision reconciliation. Private notes, tags, queries, match counts, and activity or account IDs are excluded.
- The iPhone start area trial uses `feature_exposed(feature=activity_start_area)` with bounded results `opened_editor|saved|cleared|filtered_by_year`. `opened_editor` counts explicit openings of the Start area form. Automatic geocoding has no analytics. Area names, GPS, search text, year values, match counts, and activity or account IDs are excluded.
- iOS interrupted-start feedback reuses `activity_recovery_presentation` with only `result=interrupted_start` and `source_type=pending_start`. It records that the setup toast was presented after an unmatched pending start, without account, attempt, workout, time, location, or failure-detail fields.
- On iOS and Android, expanding a live session with timed workout phases or catalog distance sections, including planned and curated workouts, emits `feature_exposed` with only `feature = live_workout_structure`; no phase labels, ranges, durations, coaching text, or activity identifiers are collected. Debug test-route selection retains the existing `activity_configuration_changed(change_type=run_simulation)` event, without workout details.
- Android activity media uses one account-scoped repository across Feed, Social detail, Group moments, and Recents. A successful disk-cache fill emits existing `feature_exposed` with only `feature=activity_photo_cached`; cache/local-file hits emit no fill event. No photo IDs, URLs, paths, image metadata, or account identifiers are included.
- Activity sync emits `activity_sync_completed` or `activity_sync_failed` with only a bounded source type, whether a route was selected, and a normalized error category. Photo transfer uses the same events and never adds image content, photo metadata, activity identifiers, or coordinates to analytics.
- Walk selection and Run/Walk start emit `motion_authorization_requested` only when iOS authorization is undetermined, followed by `motion_authorization_completed` with a bounded result. These events exclude step count, motion samples, activity identifiers, and timestamps.
- iOS outdoor starts emit existing `feature_exposed` with fixed `feature=activity_start_gps` and bounded `result=ready|acquiring` at the recording boundary. It excludes coordinates, exact accuracy, timestamps, sensor samples and identifiers; simulation and indoor starts emit no GPS-readiness event.
- Active outdoor recordings emit `activity_location_permission_changed` only when permission availability changes, with `result = unavailable` or `restored`. Coordinates, sensor values, activity identifiers, timestamps, and authorization history are excluded. Save and background elevation enrichment retain their existing completion events; local save does not wait for network enrichment.
- Activity finish also emits one `activity_recording_quality` event with only coarse accepted-point count, filter-ratio, segment-count, and final-distance-correction buckets; bounded delivery, final signal-quality, full/reduced precision, and route-match outcomes; and booleans indicating whether motion bridged a GPS gap and whether a walking step count was available (`walking_steps_available`) and whether running cadence was available (`running_cadence_available`). It never includes coordinates, timestamps, exact counts or distances, accuracy radii, route identifiers, or route geometry.
- Apple Watch live workouts emit bounded feature exposure, connection attempt/result, origin, first-live-heart-rate, disconnect/reconnect, control, save-result, and phone-only-fallback events. Properties are limited to device/source, control, success/fallback, and normalized error categories. Session/workout UUIDs, exact timestamps, heart-rate values or samples, route geometry, HealthKit metadata, and device identifiers are excluded.
- Outdoor post-run terrain reconciliation on iOS and Android uses bounded sources `mapzen_terrain_v2` (new save), `mapzen_upgrade_v2` (v1 refresh), and the existing backfill/fallback sources. It emits `activity_elevation_correction_completed` with only success/fallback, the bounded correction source, a coarse latency bucket, and a normalized error category on fallback. It never includes coordinates, exact elevation or gain, route geometry, activity identifiers, provider URLs, or timestamps.
- iOS Debug Test Mode uses the `ActivityFlowStore` action to emit `activity_configuration_changed` with `change_type=route_test_mode` and `selection_type=enabled|disabled` once for an actual explicit change. Route options Done and the immediate route-library toggle invoke that action; a mounted library no longer emits from shared-state observation. Draft toggles, cancellation, opening, unchanged Done and automatic save/discard/remove resets emit no Test Mode change event. Simulation-start events remain unchanged. Direct activity actions and removal of shell state/token handoffs add no separate events; route apply/remove/direction, option-change, session-entry and recording events retain their coordinator boundaries. No route or workout details are added.
- The DEBUG-only interactive run simulator emits `activity_simulation_started` with only a fixture label, coarse route-distance bucket, and coarse speed bucket. Its explicit clock/speed controls emit `activity_simulation_control_used` with bounded control and selection values. Neither event includes route geometry, coordinates, exact speed, exact elapsed time, or generated coaching content; exclude these debug sessions from production activity-funnel dashboards.
- Live Activity recovery emits `live_activity_reconciled` only when ActivityKit already owns a card, with a bounded result of `restored`, `duplicates_removed`, or `stale_replaced`; it never includes session identifiers, workout details, timestamps, or activity counts.
- Home Screen widget setup emits `home_widget_onboarding_viewed`, `home_widget_setup_action_selected`, `home_widget_setup_step_viewed`, and `home_widget_setup_guide_completed`; a later launch with the widget installed emits `home_widget_already_present`. Entry source is bounded to `after_workouts`, `settings`, or `debug`; step, selection, and result are also bounded. Widget payload content, workout details, and identifiers are never sent to analytics.
- Confirmed history deletion emits `activity_deleted` with only the history source and a coarse deleted-count bucket; it never includes activity identifiers or details.
- Expanding the split table emits `activity_splits_viewed` with only the bounded detail source and a coarse split-count bucket; it never includes pace, time, elevation, route data, or activity identifiers.
- Live Guidance emits bounded semantic moment, spoken-cue, evaluated-outcome, challenge-selection, and post-run-feedback events. Semantic values include the current pace-band, break, terrain, recovery, progress, segment, finish, and challenge families documented in `docs/live-coaching-moments.md`. It never sends generated coaching text or exact pace, grade, elevation, heart rate, distance, time, or sensor samples.
- Both clients emit `live_location_stream_started` at the first outbound authenticated group checkpoint in a publishing run. The event carries `source_type = group_run` and `selection_type = five_second_gps` (or Debug `five_second_simulated`). It excludes coordinates, measurement timestamps, exact accuracy, participant and session IDs, and per-fix events.
- `live_cheer_follower_opened` records the entry source and whether the follower initially saw `current_pace` or `average_pace`; it never records exact live metrics or location.
- Live Guidance speech-route experiments also emit only coarse provider source (`remote` or `local`) and result (`success` or `fallback`); provider/model/voice IDs, exact transcripts, prompts, and audio are excluded.
- Android independent notification and live Group-run loaders emit `notification_detail_loaded` and `group_run_detail_loaded`; leaving the viewed session emits `group_run_leave_result`, all with only `result=success|failure`; no entity IDs, content, participants, or location.
- Push tap routing emits `push_notification_opened` with only the share-safe notification type and coarse destination; it never sends notification, actor, connection, activity, or device identifiers.
- The iOS and Android notification permission flows emit `push_notification_prompt_exposed` and `push_notification_prompt_action_selected` with bounded entry sources (`authenticated_entry`, `social`, `settings`) and selections (`enable`, `not_now`), plus `push_notification_permission_completed` with only `permission = notifications` and a `granted` or `denied` result. They never include device or notification identifiers.
- Opening the in-app Social inbox from a primary screen emits `social_inbox_opened` with only `entry_source = social`, `today`, or `me`; notification content, actors, and identifiers are excluded.
- Product events currently flow to Firebase when configured and to the no-op diagnostic provider otherwise. The no-op provider logs only event names and parameter counts, never payload values.
- Subscription surfaces emit `subscription_paywall_opened` or `subscription_customer_center_opened` with only a bounded entry source such as `settings` or `live_guidance`. Purchase, restore, and Customer Center dismissal emit `subscription_reconciled` with only a bounded source and success/failure. Product identifiers, prices, receipts, transaction IDs, RevenueCat customer data, and entitlement dates never enter product analytics.
- Sharing a personal invitation emits `referral_code_shared` with the bounded surface and policy classification `founding` or `reward_eligible`. It never includes the invitation code, URL, reward balance, referral counts, or entitlement dates.
- Copying a personal invitation code emits `referral_code_copied` with the same bounded surface and policy classification. It never includes the code or URL.
- Startup routing emits `app_startup_resolved` once per process launch with the resolved destination (`authentication`, `onboarding`, or `main`), a coarse latency bucket, and a bounded source (`auth_state`, `local_cache`, `auth_session`, `session_refresh`, `fail_open_timeout`, or `fail_open_unavailable`). It excludes account identifiers, onboarding answers, session details, and exact timing.
- Feedback submission emits `feedback_report_submitted` with success/failure plus one bounded log state: `logs_empty`, `logs_unavailable`, or `logs_attached`. Earlier iOS versions also emitted `logs_excluded` when the optional logs switch was off; retain that historical interpretation, but current iOS always attempts log attachment on intentional submission. It never sends the report text, screenshot, log contents, current page, or the number or categories of captured lines to analytics. The iOS attachment may combine bounded eight-hour local lifecycle history across launches with recent current-process logs; this does not add analytics events or properties.
- Public Android waitlist submissions emit the server-side `android_waitlist_submitted` event with only schema version, source (`marketing_home`), and a bounded result (`accepted`, `invalid`, `spam_rejected`, or `failed`). The email address is stored only in the dedicated waitlist record and is never written to analytics or application logs.
- AI provider reliability emits server-only `ai_attempt` and `ai_generation` operational events under `docs/ai-reliability.md`. Provider/model IDs, exact latency, and closed validation reasons (`unsafe_pain`, `medical`, `guarantee`, `vague_form`, `abrupt_pace`, and existing schema/coverage/bounds reasons) remain in operational logs; no prompts, responses, user content, or runner identifiers enter either log or product analytics.
- The rewards administrator portal emits server-side operational events only after administrator verification. Values are limited to portal load, bounded section view or search, and a bounded mutation operation—including paywall-control and Rewards Center visibility updates—with success/failure. These logs never contain administrator or target identities, emails, code material, code labels, grant references, reasons, expiration values, search queries, timestamps as custom fields, or raw errors. The transactional reward audit remains the authoritative mutation record.
- iOS and Android Today recovery advice retain `feature_exposed(feature=planned_workout_recovery_advice)` when its warning control appears and add `result=opened` when the caution alert is opened. No workout, plan, recovery, or explanation details are sent.
- Opening the consolidated Me profile editor emits `feature_exposed` with the bounded feature value `me_profile_editor`; profile fields, training details, and companion memory are never included.
- Android fixed voice preparation emits `voice_audio_preparation` and voice-enabled starts emit `voice_audio_start`, with only `result = ready | incomplete`. Bundled countdown playback uses `activity_voice_enqueue` with the bounded countdown cue category, `source_type = bundled_audio`, and success/failure. No spoken text, metrics, pack URLs, checksums, identities, or exact progress counts enter analytics.
- Android Today’s adaptive location warmup emits `feature_exposed` with `feature = adaptive_start_location_warmup` and only `result = accurate`, `usable`, or `unavailable`, once after the first warmup attempt per visible/resumed visit. It excludes coordinates, exact accuracy, timestamps, and location samples.
- Showing the post-save activity postcard emits `feature_exposed` with the bounded feature value `activity_post_save_celebration`. Stretch offer, start, program-selection, completion, and dismissal events include only bounded activity type, stable routine ID, and (for dismissal) a bounded result. Route geometry, activity identifiers, exact metrics, and celebration copy are excluded.
- Opening a Me destination emits `me_destination_opened` with only a bounded destination and `entry_source=me`; invitation and reward codes are never included.
- Importing a Strava export emits `strava_import_prompt_viewed` when the wizard opens and `strava_import_completed` when the runner confirms an import, with only `source_type = strava_export`, a bounded result (`completed`, `partial`, or `failed`), whether the selection was all or a subset, the bounded selection control, and a coarse activity-count bucket. Neither event includes activity names, identifiers, route data, dates, coordinates, file names, or export contents. See `docs/strava-import.md`.
- Showing a reliable completed-workout calorie estimate emits `feature_exposed` with the bounded feature value `completed_workout_calories`. The event never includes the calculated value, weight, workout type, distance, duration, speed, activity identifier, or the reason an estimate was hidden.
- The iOS and Android saved-run weigh-in card emits `feature_exposed` with `feature=post_workout_weigh_in_prompt` and `result=shown|opened|hidden`. `shown` is recorded once per account-local Monday week on that device when the card is visible or acted on. Events include only these bounded feature and result values.
- The private weight journal emits `feature_exposed(feature=weigh_in)` with bounded results for Today and history entry, add/edit, 30/90-day ranges, camera and on-device reading, suggestion acceptance, and save/delete outcomes. Both apps record `result=unit_selected` when the user selects a weigh-in unit. Events exclude the chosen unit, measurements, dates, OCR, images, and journal identifiers.
- The optional onboarding training-profile screen emits only viewed and completed events. Completion records a bounded result and whether the runner used manual entry or Apple Health; it never records which fields were supplied or any age, body measurement, or sex value.
- Showing Social's accepted-connection preview emits `feature_exposed` with the bounded feature value `social_connections_section`; opening its full list emits `connections_opened` with `entry_source = social_home_preview`, while its add action uses `social_home_add`. Neither event includes connection identities, presence, names, or counts.
- Group membership controls use `group_membership_policy_changed` with bounded `source_type=open|request|invite_only` (`invite_only` applies to private Groups), `selection_type=approval_required|direct`, `change_type=member_invites_on|member_invites_off`, and `result=success|failure`; review uses `group_membership_request_reviewed` with `source_type=approve|deny` and result. `group_membership_request_submitted` distinguishes `self_join` and `member_invitation` without counting pending people as active members.
- Weekly-theme saves on Android mirror iOS `group_theme_changed` with `selection_type=curated|custom` and `source_type=now|next_week`. Personal commitments use `group_target_changed` with `selection_type=target|cleared`, a coarse `target_bucket`, and `source_type=now`. Android also records `result=success|failure` per mutation, including partial-save failures; theme keys, custom text, Group/person IDs, and exact targets are excluded.
- Weekly creation emits `activity_event_recurrence_configured` with `selection_type=weekly` and `source_type=group_activity`. Series edit/cancel uses `activity_event_series_changed` with `selection_type=this|following|series` and result. No series/Group/event/request/person IDs, invitation tokens, names, weekday/date/time values, time zones, meetup details, or user-entered content are collected. Both platforms retain existing invitation, RSVP, and activity lifecycle events.
- Group invitation previews on iOS and Android emit `feature_exposed` with only `feature = group_invitation_preview`. Accept/Decline reuse `group_invitation_accepted` / `group_invitation_declined` with `entry_source = group_invitation_preview`; acceptance adds only a coarse member-count bucket. Failed decisions emit `group_operation_failed` with `source_type = group_invitation_preview` and `error_category = api_unavailable`. Group, invitation, and person identifiers and all preview content are excluded. See `docs/run-groups.md`.
- iOS `connections_search_completed` reports completed current autocomplete/submitted searches only; task cancellation does not emit a failure or `social_operation_failed`. Search text remains excluded.
- Social operation failures presented by the home surface emit `social_operation_failed` with only the bounded source and error category. Raw HTTP status text, response bodies, request paths, and user or social identifiers are excluded.
- Account milestone reconciliation emits `recognition_sync_completed` with only a bounded source type and coarse award-count bucket, or `recognition_sync_failed` with a bounded source type and normalized error category. A newly earned local milestone emits `recognition_awarded` with only its source and a coarse count bucket. These events never include badge IDs, activity IDs, distances, earn dates, profile IDs, or raw server errors.
- Account configuration sync reuses `preference_changed` with `change_type = account_configuration_sync` and `selection_type = saved | conflict | failed`. Exclude account/configuration IDs, exact targets and routine contents. See `account-preferences.md` for the sync contract.
- Explicit unit changes emit `preference_changed` with only the bounded preference kind (`measurement_unit_system` or `temperature_unit`) and semantic choice. The event excludes locale identifiers, gear/music details, and the preference snapshot.
- Explicit race goal input unit choices reuse `preference_changed` with only `change_type=event_distance_unit|event_pace_unit` on both apps.
- Run-goal profile changes reuse `preference_changed` with bounded kinds (`primary_motivation` or `run_goal_type`) and enum selections only. One-off goal changes reuse `activity_configuration_changed` with bounded `activity_type`, coarse target buckets, and bounded source (`manual` or `planned_override`); committing an entered custom target additionally sets `selection_type = custom`. Race-plan selection may include only the bounded pacing strategy (`even`, `negative_split`, or `effort_based`). These events never include weight, exact distance, exact duration, exact calories, free-form motivation, workout IDs, learned pace, elevation, or estimated distance/duration.
- Search and text-form keyboard submissions emit `input_submitted` with only a bounded `source_type` surface: `onboarding`, `profile`, `shoes`, `rewards`, `comments`, `routes`, `groups`, `people`, `activity_entry`, `activity_edit`, `activity_event`, or `route_publish`. This observes Return-key submissions without changing multiline editing or replacing domain search/send/save events. Field identifiers, labels, values, and queries are excluded; ordinary typing, numeric-field dismissal, focus changes, and system dismissal are not tracked.
- Music-sheet explicit keyboard dismissal emits `activity_configuration_changed` with `change_type = music_keyboard` and `selection_type` limited to `search_icon` or `keyboard_search`; native system scroll dismissal is not instrumented. Search text and music metadata are excluded.
- Discovery tooltips emit privacy-safe `feature_exposed` events with bounded feature names. Music outside-tap dismissal continues to use `activity_configuration_changed` with `change_type = music_discovery_tip` and `selection_type = dismissed`; no tooltip copy or surrounding UI text is collected.
- Dog settings, the displayed weekly recap, and reminders reuse `feature_exposed` with `dog_outing_settings`, `dog_outing_weekly_recap`, or `dog_outing_reminder_open` (result `prepared`). The Dog settings exposure includes `result=settings|companion_first_use|companion_replacement`. Denied system authorization uses `dog_outing_reminder_permission` (result `denied`). `preference_changed` records `dog_outing_name` with `saved|cleared` and `dog_outing_reminder` with `enabled|edited|disabled`. `feature_exposed` records the first-dog information alert as `dog_outing_first_dog_info` with `result=shown`. `preference_changed` records `dog_outing_photo` with `saved|removed`. Dog events omit names, identifiers, images, dates, days, times, sport choice, and the outing count. Today More’s tip uses `today_more_options_tip` and `coordinated_tooltip` with source `today_more_options` and outcome `opened|dismissed`.
- Planning navigation emits `planning_surface_opened` with only a bounded surface (`race`, `curated_workouts`, `planned_workout_details`, `workout_change`, `plan_details`, or `plan_picker`) and entry source (`manual_mode_row`, `today_planned_card`, `today_planned_card_plan`, `today_planned_card_change`, `me_current_focus`, `plan_details_change`, `recommendation_more_plans`, or iOS `bottom_navigation`). Plan Details also includes the coarse `count_bucket` for required workouts in the current plan week, retaining its current-week meaning even when Plan Details displays the complete issued schedule. The compact iOS and Android phase summaries emit `feature_exposed` with only `feature = plan_phase_summary` and `result = shown`; phase dates and workout content are not collected. The iOS roadmap-boundary date display reuses this exposure event without additional date/status properties or a separate event. Ending the active plan emits `training_plan_ended` with only `entry_source = plan_details`. Choosing a curated workout additionally emits `activity_configuration_changed` with `change_type = curated_workout` and only the selected sport as `selection_type`. These events exclude workout and plan IDs, titles, details, recommendations, and runner data.
- Ad-hoc race planning on iOS and Android emits `activity_configuration_changed` with `change_type=race_plan`, `goal_type=race`, bounded `source_type` (`training_history`, `insufficient_history`, `manual`), `pacing_strategy` (`negative_split`, `even`, `effort_based`), and coarse `target_bucket`. Race opening uses `planning_surface_opened` with `source_type=race` and `entry_source=manual_mode_row`. Exact time, pace, distance, and history are excluded.
- iOS and Android opening the End plan confirmation emits `feature_exposed` with only `feature=plan_end_confirmation`. Cancelling emits no `training_plan_ended`; that event remains tied to the confirmed clear-plan action. Actual-week count fixes retain the existing coarse Plan Details `count_bucket`, with no durations or history added to analytics. Android reports `training_plan_ended` only after successful server clearing; failure emits `feature_exposed` with only `feature=plan_end_failed` and leaves retry available.
- Android's card title, Details/Plan actions and Plan dock button emit `planning_surface_opened`: `source_type=plan_details` for active plans or unresolved syncing, and `source_type=daily_recommendation_details` for daily recommendation details. Entry sources remain `today_planned_card`, `today_planned_card_plan`, or `manual_mode_row`. Daily details omit the weekly workout `count_bucket`; no titles, workout steps, plan identities or cache payloads enter analytics. Change workout retains its existing event, and training-plan setup remains an explicit action when a daily recommendation is present.
- Canonical reminder resolution uses bounded `feature_exposed` feature `workout_reminder_resolution` and result `resolved|unavailable`; rejecting a local goal change on an audited edit uses `edited_workout_goal_guard` / `rejected`. Neither includes workout IDs, targets or reminder content.
- Today Change Apply and proposal decisions use `today_adjustment_selected` / `today_adjustment_decided`, with `source_type=workout_change`. Android retains bounded reason results (`tired`, `sore`, `short_on_time`). iOS direct editing records failed Apply-time baseline refreshes with the same coarse failed decision (no draft content); local drafting without capabilities adds no event. iOS direct editing records only operation `edit|replace|skip`; optional private reasons and exact fields/targets are excluded. Decisions record `accepted` or `kept_original`, and iOS reports `saved` only after consuming the canonical Apply response or `failed` on save/refresh failure. iOS pending recommendations do not automatically open the editor or emit a surface-open event; explicit Change retains its existing navigation event, and recommendation decisions retain these events. Apply never emits a workout-start event. Notes, exact minute targets, catalog/request/proposal/workout IDs, readiness records and generated copy are excluded.

- Choosing a reviewed plan recommendation emits `training_plan_recommendation_selected` with only success/failure and whether it starts a plan or replaces the current one. Both clients report success only after consuming canonical accepted state; iOS additionally checkpoints it durably. Android public catalog refresh reuses `feature_exposed` with fixed `feature=public_plan_catalog` and only `result=refreshed|failed`. Automatic cached refresh stays visually silent; explicit Retry and uncached loading retain progress. Both triggers keep the same refresh outcome events, with no render-frame or cache-content properties. It excludes recommendation/template IDs, plan names, details, and runner data.
- The target onboarding/plan-builder redesign adds typed `onboarding_resolved`, `plan_builder_opened`, `plan_builder_exited`, and `plan_creation_completed` events. Properties are limited to skipped/completed result, bounded entry source or step, success/failure, and a coarse latency bucket. Objective and activity categories may use bounded enum values; free text, body details, event dates, constraints, workout content, and identifiers remain excluded. See `docs/new-user-onboarding.md`.
- iOS context recovery reuses `plan_intake_context_loaded` with bounded `source_type=refresh`, `result=success|failure`, and normalized `error_category` on failure. Plan creation uses bounded `error_category=planning_context_changed` for a stale review. Long-run day edits reuse `plan_intake_answer_edited` with `selection_type=long_run_days`; no chosen weekday, count, exact duration, body field, evidence contents or context token is sent to analytics.
- On iOS, `plan_builder_exited` also distinguishes `result=completed` (`Go to Today`) from `result=finish_later`, with the bounded setup entry source and step. This measures completion of the setup-to-Today handoff separately from successful plan creation; no plan or workout identifiers are included.
- iOS `plan_intake_baseline_submitted` records only bounded provenance (`self_reported`, `recent_activities`, `unavailable`) and load branch (`observed_load`, `provisional_load`, `starter_or_mixed`). It excludes recent frequency, comfortable duration, actual weekly minutes, and identifiers.
- Opening the optional Social event meetup-location picker emits `feature_exposed` with the bounded feature value `activity_event_location_picker`. Choosing a meetup place emits `activity_event_location_selected` with `source_type` limited to `autocomplete` (place-suggestion selection) or `map` (map-pin confirmation). Both events explicitly exclude the search query, place names, addresses, coordinates, and any other location detail. The event record may persist the resolved display label and exact meetup coordinate pair for participants, but those coordinates never enter analytics.
- Android Today workout-card body opens reuse `feature_exposed(feature=plan_workout_details,result=opened)` for the focused workout details sheet. Existing Change, recovery, warm-up, completed activity and manual completion events remain in use; no workout text, targets or identifiers are emitted.
- Minimizing or expanding a planned-workout or group-run card emits `today_card_display_changed` with the bounded card type `planned_workout` or `group_run` and display state (`minimized` or `expanded`). Group visibility on Today reuses `groups_section_exposed` with `entry_source = today`; neither event includes workout, plan, Group, or member identifiers.
- The assistant launcher retains `assistant_launcher_eligible_exposure`, `assistant_launcher_opened`, and `assistant_meaningful_engagement`; the former recurring `assistant_launcher_animation_shown` loop is retired. Meaningful engagement means selecting a suggestion or sending a message. Events contain only the current bounded destination and entry source, never prompts, assistant responses, workout details, or other personal activity data.
- Fox presence emits `feature_exposed` with `feature=fox_companion_presence` and `result=idle|delivery|celebration`. Idle exposure is bounded per foreground visit rather than emitted on every gesture. `fox_companion_action_selected` uses only `selection_type=notification_preview|notification_dismissed|envelope_opened`. Existing notification action events retain their normal routing contract; no notification IDs, actor names, message text, timestamps, or activity details are added.
- Android `primary_tab_selected` records the bounded `destination` (`social`, `today`, `plan`, or `me`) only when the shell selection changes, including programmatic handoffs. Repeated selection does not emit another event.
- Android assistant destination actions emit `assistant_destination_opened` with only the bounded destination route and `entry_source=assistant`; repeated outgoing taps are ignored. No message content is recorded.
- Assistant language interpretation emits `assistant_interpretation_completed` with only bounded provider (`source_type`: `apple`, `server`, `none`), outcome (`result`: `success`, `unavailable`, `invalid_input`, `invalid_output`, `cancelled`), and coarse `latency_bucket` (`under_250ms`, `250ms_1s`, `1s_3s`, `3s_8s`, `8s_plus`). Timing uses a monotonic clock around interpretation, excludes analytics delivery, and never records exact duration. It excludes prompts, model output, extracted workout fields, and selected destinations.
- Today shoe-picker actions emit `shoe_selected` with only the bounded selection type `active_shoe` or `add_new`; shoe names and identifiers are never included.

The legacy provider methods still accept vendor-facing string names after the manager boundary, but product surfaces emit typed events and values. New product instrumentation must use the typed contract rather than arbitrary event strings or `[String: Any]` dictionaries.

- Automatic iOS cadence beats emit `live_guidance_pacer_playback` with only bounded `result` (`started`, `completed`, `interrupted`, `failed`, `introduction_started`, `introduction_completed`, `introduction_interrupted`, `introduction_failed`, `introduction_unavailable`, `handoff_skipped`, `paused_for_speech`, `resumed`, `resume_skipped`). Introduction results distinguish the explanatory speech from the subsequent beat; `introduction_started` occurs at most once per run after playback starts, including when that introduction is later interrupted; `handoff_skipped` records a handoff that could not start with current eligibility. `paused_for_speech` and `resumed` record a drum yielding to an announcement and continuing its remaining audio; `resume_skipped` records cancellation when current eligibility no longer permits continuation. No new attempt or introduction is counted for a resume. The technical reason stays in device logs. Cadence readings, exact timing, workout content, transcripts, and identifiers remain excluded. See `docs/live-coaching-moments.md` for signal gates and playback scope.

- Scheduled execution instructions emit `live_guidance_execution_coaching` with only `result = scheduled`, `spoken`, or `audio_unavailable`. Instruction IDs, text, cadence, exact metrics, and timestamps are excluded.

## Measurement Model

### Post-Workout Stretch Contract

Both clients emit `post_workout_stretch_offered`, `post_workout_stretch_started`, `post_workout_stretch_completed`, and `post_workout_stretch_dismissed` with only canonical activity type, bounded routine ID, and bounded dismissal result.

The run templates add bounded routine IDs `pre_run_v1`, `post_run_1_v1`, `post_run_2_v1`, and `post_run_3_v1` under the existing sport/standalone prefixes. Existing offer, selection, start, step, completion and dismissal events cover them. `held` and `fully_held` mean completed timed intervals; dynamic intervals do not assert a static hold or detected exercise. No artwork, instruction text or inferred movement performance is emitted.

### Core Activity Funnel

Track:

1. activity setup viewed;
2. configuration changed;
3. activity started;
4. paused, resumed, or finished;
5. saved, or shown the discard warning and then explicitly discarded.

`activity_started` should carry bounded configuration rather than separate events for every selected setup control:

- `entry_source`: quick start, Today workout, Me suggestion, route, group invitation;
- `activity_type`: running, walking, cycling, hiking, or swimming;
- `goal_type`: freestyle, distance, time, calories, workout;
- `target_bucket`: coarse distance, duration, or calorie range; never the exact target;
- `music_enabled`;
- `route_selected`;
- `shoe_selected`;
- `pre_run_photo_added`;
- `group_run_enabled`;
- `live_share_enabled`;
- `indoor`;
- `voice_guide_enabled`;
- `ai_coach_enabled` (iOS and Android; false for non-running Android activities).
- `auto_pause_enabled`.
- `auto_stop_at_goal`: whether a manual distance, time, or calorie goal is set to pause recording when reached.

iOS and Android AI Coach changes reuse `activity_configuration_changed` with `change_type=ai_coach` and `selection_type=enabled|disabled`; live changes include `source_type=live_workout` and canonical activity type. Voice keeps the existing `voice_guide` analytics identity. No speech or coaching content is collected. Onscreen-only Android delivery advances local cue history without emitting speech events or increasing the spoken-cue count.

Neither platform emits motion-pause configuration changes; `auto_pause_enabled` reports the effective internal sport default with the indoor exclusion.
iOS and Android More settings (or standalone setup) goal pause changes use `activity_configuration_changed` with `change_type=auto_stop_at_goal`, the enabled/disabled selection, and canonical activity type. The effective session value is also captured on `activity_started`. Do not include exact goal values in these events.
Live dashboard changes reuse these events with `source_type=live_workout`, `change_type=voice_guide|ai_coach|auto_stop_at_goal`, enabled/disabled selection, and activity type. Voice and goal-pause changes apply only to the current session; AI Coach also updates its device-local launch preference. Recipient changes reuse `live_cheer_invitation_configured` with coarse participant counts. Android `live_cheer_start_eligibility` records `result=deferred|empty|eligible` when an armed recording start awaits its account roster or validates recipients; it excludes account/recipient/session IDs, names, and exact counts. `live_share_started` continues to record actual invitation request success/failure.

`activity_saved` may add coarse duration, distance, goal-completion, and photo-count buckets. Keep exact activity facts in the activity record, not general product analytics.

Activity cancellation records `activity_event_cancellation_result` with bounded `entry_source`, `group_run_enabled`, and `result` (`success` or `failure`). Never include event IDs, titles, dates, invitee identities, or cancellation text.

### Feature Funnels

| Feature | Recommended sequence |
| --- | --- |
| Music | setup exposed -> authorization requested/result -> quick pick selected -> playback started -> control used or playback failed -> activity saved with music |
| Routes | owner Save Route exposed -> publish started -> publish completed/failed -> optional publication removal; library exposed -> searched/imported -> bookmark saved/removed -> route selected -> route displayed -> Route Guidance started -> 25/50/75/100% progress -> wrong-way or deviation/rejoin when applicable -> arrival/recovery when applicable -> activity saved with route outcome |
| Distance/time goals | goal control exposed -> type/preset/custom selected -> activity started -> progress bucket reached -> activity saved |
| Shoes | gear entry exposed -> shoe added/defaulted -> shoe selected -> activity saved with shoe -> retirement reminder acted on |
| Photos | capture entry exposed -> capture attempted/succeeded (including whether a coordinate was attached, never the coordinate itself) -> retained or deleted -> activity saved with photo -> explicitly shared |
| Photo album export | default-on preference changed -> automatic export completed with success, permission denial, or failure; record only a coarse photo-count bucket |
| Group runs | group control exposed -> create/join attempted -> invitation shared/opened -> joined -> activity started -> activity saved |
| Groups | Groups exposure -> template selection -> creation -> invitation/request -> acceptance -> active Group -> capability use -> activity participation -> following-week contribution |
| Live Guidance | coaching level selected -> semantic moment detected -> cue spoken -> cue outcome evaluated -> optional challenge completed -> post-run feedback submitted |
| Assistant launcher | eligible exposure -> animation shown -> launcher opened -> suggestion selected or message sent |
| Apple Watch live workout | setup exposed -> connection attempted/result -> origin resolved -> first live heart rate -> controls or disconnect/reconnect -> Watch save result or phone-only fallback |
| Progress | surface opened -> bounded tab/range/metric/sport control changed -> insight set exposed |

Groups use the typed `group_*` events defined in `ProductAnalyticsEvent.swift` for exposure; template exposure/selection; creation; invitation and request outcomes; activation; capability and setting changes; progress; member-list opening; discovery searches; Cheers; activity planning and RSVP; notices; membership, mute, member, ownership, archive, report, and block outcomes; and normalized failures. The allowlist accepts only entry/source/result categories, template/policy selections, and coarse participant/target/count buckets. IDs, names, activity facts, locations, free text, notification text, member identities, search queries, and exact counts are rejected from this event family.

Exposure matters: a missing action means something only when the runner actually saw the relevant control. Use explicit exposure events for optional features and compare exposed users with adopters.

Progress uses `progress_surface_opened`, `progress_control_changed`, and `progress_insights_exposed`. Allowed values are limited to entry source, coarse activity/insight count buckets, bounded control selections, and the top semantic insight category. Exact activity totals, pace, heart rate, load, goal completion, time-of-day evidence, activity identifiers, and rendered explanation copy are excluded.

Avoid continuous progress telemetry. Emit at most one event for each meaningful activity goal threshold, such as 25, 50, 75, and 100 percent.

Route Guidance follows the same bounded rule. Its events may contain source (`community` or `imported`), intended direction, coarse progress percent, coarse distance bucket, and a semantic outcome. They must never contain raw route ID, route name, geometry, coordinates, or exact remaining distance. Recovery suppresses already-fired progress, deviation, wrong-way, and arrival events.

`live_guidance_moment_suppressed` reports only a bounded `result`: `unreliable_pace`, `measurement_gap`, `no_actionable_target`, `repeat_correction`, or `workout_phase`. Each reason is emitted at most once per session on each client; no GPS timestamps, measurements, or text are included.

Live Guidance uses semantic values such as moment type (including periodic `progress`), coaching contract, outcome, and a coarse cue-count bucket. `live_guidance_voice_selected` records only the product voice style and whether the change came from settings or preview; it excludes the provider voice ID. `live_guidance_provider_result` permits only typed product values: `source_type` (`dynamic_generation`, `planned_cache`, `fixed_pack`, `cached_fallback`), bounded result category, effective `audio_mode`, bounded `access_reason`, and a coarse latency bucket. `live_guidance_audio_first_byte` records only source type plus `under_1s`, `1s_2s`, `2s_4s`, or `4s_plus`, measured from the device request start to the first PCM frame. `live_guidance_audio_playback_route` records only `cloud_stream` or `recorded_audio`; the app no longer uses system-synthesized speech. `live_guidance_fixed_audio_unavailable` records only a bounded cue group (`start_countdown` or `segment_countdown`) and `audio_unavailable` or `late_start`, making an intentionally silent fixed cue observable without recording its text or voice identity. For the founding-access policy, `promotion` means a durable founding grant, `open_beta` means one of a later account's three trial runs, and `entitlement_required` means the trial is exhausted; do not add account ordinal or exact remaining-run count. None of these events includes provider/model/voice IDs, request/session IDs, guidance-plan status, generated speech, prompts, audio, snapshot history, exact pace, distance, elapsed time, location, weather, survey, or profile data. Evaluated outcomes update only local aggregate evidence used to reduce repeatedly unhelpful Responsive cues.

### Questions And Dashboards

- Weekly active runners and saved activities.
- Start-to-save conversion, discard-prompt stage, and confirmed discard stage.
- First-activity completion and 7-day/30-day retention.
- Feature discovery, adoption, successful use, and repeat use.
- Permission denial and operational failure rate by feature.
- Goal completion by goal type and coarse target bucket.
- Feature combinations used at activity start and their relationship to save and repeat-run rates.
- Group-run create/join conversion and participant-count buckets.
- Group invitation acceptance, activation, weekly contribution, focus completion, support actions, continuity, and their relationship to D7/D28 saved-activity retention. Follow the privacy contract in `docs/run-groups.md` and do not treat observational correlation as causation.

Do not treat correlation between a feature and retention as proof that the feature caused retention.

## Event Contract

### Canonical Types

Product code should emit a typed, provider-independent value:

```swift
struct ProductAnalyticsEvent: Sendable {
    let name: ProductEventName
    let schemaVersion: Int
    let properties: [ProductPropertyKey: AnalyticsValue]
}

enum AnalyticsValue: Sendable {
    case string(String)
    case integer(Int)
    case double(Double)
    case boolean(Bool)
}
```

The exact Swift shape may differ during implementation, but preserve these rules:

- Event names, keys, and enumerated values are centrally defined.
- Values are scalar and explicitly supported; no `Any`, nested objects, dates, URLs, or model serialization.
- Each event has an owner, purpose, trigger, required properties, optional properties, and schema version in one event catalog.
- Feature code emits domain meaning such as `music_playback_started`; it never imports or names Firebase, PostHog, Amplitude, or Mixpanel.
- Provider adapters perform the final naming, length, and capability mapping.

### Shared Context

The manager may add a small, centrally controlled context to every event:

- app version and build;
- operating-system major version;
- locale language;
- measurement system;
- authenticated or anonymous state;
- analytics schema version.

Do not let each feature assemble these properties. Avoid device fingerprinting, exact timestamps as custom properties, and user properties that merely duplicate event facts.

### Identity

- Use a stable opaque Plainstride account identifier after authentication, never email, display name, provider subject, or contact data.
- Reset provider identity on logout.
- Do not collect pre-login activity for registered-user reporting. If anonymous measurement or anonymous-to-known merging is later needed, define its semantics in the manager and test every adapter.
- Treat user properties as a small governed allowlist, not an alternate user database.

## Privacy And Governance

Never send:

- GPS coordinates, route geometry, precise start/end locations, or route names from product analytics; event meetup coordinates are operational event data and must not be sent as analytics properties;
- photo contents, filenames, captions, or metadata;
- playlist, album, artist, track, or shoe names and notes;
- contact, group, participant, or invitation identifiers;
- free text, assistant prompts, reflection text, or error messages that may contain user data;
- raw health, reproductive-health, cycle, symptom, readiness, or private adjustment data.

Use coarse buckets for distance, duration, participant count, photo count, goal progress, and error category. Maintain an allowlist sanitizer and reject unknown keys in development. Production should drop invalid properties and record only a local diagnostic.

Before release, decide and document:

- whether collection is opt-in or opt-out and where the control lives;
- what is collected before authentication;
- retention period and regional storage;
- deletion behavior after account deletion;
- App Store privacy disclosures;
- who can access raw events and dashboards.

Do not enable session replay, autocaptured UI text, or automatic interaction tracking by default. A fitness app has too many sensitive surfaces for indiscriminate capture.

## Framework Evaluation

Evaluated against official vendor documentation on 2026-08-21. Pricing and plan limits change frequently and must be rechecked before procurement.

Identity completion during onboarding emits `onboarding_identity_prompt_viewed` and `onboarding_identity_completed`. Both include only boolean `missing_display_name` and `missing_email` properties; names, usernames, and email addresses are never included.

`activity_feed_loaded` includes `timestamp_source` (`activity_start`, `post_created_fallback`, `mixed`, or `empty`) so rollout of exact activity-time display can be monitored without sending activity dates or other personal data.

`activity_feed_returned` records an iOS return from activity detail with only `source_type = activity_detail`, the coarse loaded-post count bucket, and page-depth bucket. It measures return usage at different feed depths; it does not claim that restoration succeeded or include post IDs, titles, offsets, or activity data.

`paginated_list_page_loaded` records additional-page loads for `activity_history`, `activity_feed`, and `connections`. It includes only the list source, a coarse count bucket for newly revealed rows, and a coarse page-depth bucket; activity history also includes success/failure in `result`, so failed retries are observable; activity facts, connection identities, cursors, and exact totals are excluded. Profile history uses `source_type=friend_profile` for first and subsequent successful page loads; detail opens use `activity_detail_opened` with the same source. Neither event includes a person ID.

`route_import_completed` records the app-side result for an iPhone route import or an Android pasted Maps link with only `source_type = share_sheet|open_in|files|google_maps_share|apple_maps_share|google_maps_paste|apple_maps_paste|maps_link_paste` and `result = success|failure`. For hosted Apple Maps and Google Maps shares, the app records the outcome when applying the explicit Save request to My Routes. A replayed Maps save does not emit another completion. The extension does not emit analytics. Files, filenames, routes, coordinates, URLs, and transfer identifiers are excluded.

On iOS and Android, the Import sheet tracks `feature_exposed(feature=external_route_planning,result=opened|prompt_copied)` for explicit actions. It sends neither clipboard text nor route data.

The iPhone Maps share arrival emits `feature_exposed(feature=maps_share_saved_route,result=opened)` after the saved route detail appears. It includes no route, transfer, provider, or account identifiers.

`route_detail_opened` records independent Android route-detail loading with only `source_type` (`community` or `imported`) and `result` (`success` or `failure`). Route IDs, names, geometry, and location are excluded.

`social_profile_opened` records only the source surface for profile navigation through the shared social-profile link. It excludes the runner's name, username, profile ID, and connection ID.

`connections_search_completed` measures successful and failed people searches with only the trigger (`autocomplete` or `submitted`), coarse input script (`han`, `latin`, `mixed`, or `other`), query-length bucket, result-count bucket, match mode (`none`, `literal`, `fuzzy`, `mixed`, `unknown`, or `unavailable`), and result. Match mode makes fuzzy-search usefulness measurable without identifying a search or result. The event never includes the query, matched names or usernames, profile IDs, or connection IDs.

| Provider | Strengths for Plainstride | Tradeoffs | Fit now |
| --- | --- | --- | --- |
| Firebase Analytics | Already linked; minimal implementation work; familiar iOS SDK; automatic baseline events; custom events; direct BigQuery export for SQL and long-term ownership | Console analysis is less product-focused than dedicated tools; custom parameters need console registration for standard reports; GA naming and reporting constraints can leak into a poorly designed taxonomy | Best initial provider |
| PostHog | Strong funnels, retention, paths, stickiness, lifecycle, SQL, flags, experiments, and optional replay in one product; iOS SDK queues offline events; cloud and self-hosting paths | Adding the SDK and a new data processor increases operational/privacy work; powerful autocapture and replay require strict disabling or masking; self-hosting is real infrastructure ownership | Best next provider to trial |
| Amplitude | Mature product analytics, cohorts, funnels, experimentation, and broad Swift support; current Swift SDK has a plugin architecture | More platform surface and governance overhead than needed for the first beta; experimentation/replay integrations increase coupling if called directly | Strong alternative for deeper product analysis |
| Mixpanel | Mature event analytics and funnels; maintained Swift SDK; explicit controls for opt-out, regional endpoint, IP geolocation, and automatic events | Another SDK and processor; provider-specific identity, profiles, timing, and flags should remain outside feature code | Strong alternative, especially for straightforward event analytics |

Relevant official documentation:

- [Firebase iOS event logging and event-type limits](https://firebase.google.com/docs/analytics/ios/events)
- [Firebase Analytics export to BigQuery](https://firebase.google.com/docs/projects/bigquery-export)
- [PostHog iOS SDK, identity, and offline queue](https://posthog.com/docs/libraries/ios)
- [PostHog product analytics capabilities](https://posthog.com/docs/product-analytics)
- [Amplitude SDK capabilities and Swift support](https://amplitude.com/docs/sdks)
- [Mixpanel Swift SDK configuration and privacy controls](https://docs.mixpanel.com/docs/tracking-methods/sdks/swift)

### Recommendation

Use Firebase Analytics for the first instrumentation pass because it is already present. Design dashboards around the canonical event catalog and enable BigQuery export when raw analysis becomes useful.

Trial PostHog only after the core events have real volume and Firebase demonstrably blocks a needed analysis, such as fast exploratory paths, behavioral cohorts, or integrated flags. Run both providers through `AnalyticsManager` for a time-boxed comparison using identical canonical events. Do not rewrite feature instrumentation for the trial.

## Provider-Neutral Architecture

Use four boundaries:

1. **Domain event catalog**: typed names, values, descriptions, and privacy classification.
2. **Analytics client/manager**: consent, identity, common context, validation, and fan-out.
3. **Provider adapter**: vendor SDK initialization and canonical-to-vendor mapping.
4. **Destination configuration**: selects zero, one, or multiple adapters without changing product features.

Keep vendor-only capabilities behind separate optional protocols, for example `AnalyticsFlushing`, rather than expanding the core contract until every feature depends on the richest provider. Feature flags, experiments, crash reporting, and session replay are separate products and should not be placed on `AnalyticsService` merely because one vendor bundles them.

Provider adapters should own:

- SDK imports and credentials;
- event/key sanitization and vendor limits;
- consent enable/disable calls;
- identity/reset semantics;
- offline/flush behavior;
- regional endpoints and IP/geolocation settings;
- translation of screen events if screens remain part of the canonical catalog.

The central manager should own:

- schema validation and privacy allowlists;
- shared context;
- sampling policy, if ever needed;
- dispatch to all configured providers;
- debug inspection with no production payload logging.

### Switching Or Comparing Providers

1. Add a new adapter that passes the same contract checks.
2. Dual-write a controlled percentage or internal cohort to old and new providers.
3. Compare event counts, identities, funnel conversion, latency, deletion, and consent behavior.
4. Resolve semantic differences in the adapter, not in feature code.
5. Stop registering the old adapter after the comparison window.
6. Remove its SDK and credentials only after its local queue is flushed or intentionally abandoned.

Historical dashboards do not migrate automatically just because the client adapter changes. BigQuery export or a first-party event pipeline is the stronger long-term portability layer if historical continuity becomes important.

## Delivery Sequence

1. Approve product questions, privacy policy, naming convention, and event catalog.
2. Replace free-form calls at the product boundary with typed canonical events and values.
3. Instrument the core setup-to-save funnel.
4. Add music, route, goal, shoe, photo, and group-run funnels.
5. Add development validation and a provider contract check without sending private payloads to logs.
6. Validate Firebase DebugView and initial dashboards with internal activity sessions.
7. Review data after two to four weeks; delete unused events before expanding.
8. Re-evaluate PostHog or another provider only against concrete unanswered questions.

`group_moment_opened` records iOS and Android recent-moment detail opens with only `entry_source=group_detail` and bounded `selection_type` (`cheer`, `completed_activity`, `weekly_completion`, or `other`). IDs, names, dates, and content are excluded.

`group_moment_results_loaded` records success/failure and, on success, a coarse participant count bucket. It excludes event/person IDs, names, outcomes, stats, and photos.

`group_activity_presence_viewed` records the first successful participant-panel load per mounted panel (setup or live recording), with only a coarse `participant_count_bucket`. It excludes event/person IDs, names, attendance modes, outcomes, and location.

iOS live runner/follower map presentation emits `feature_exposed` with only `feature=live_map_motion_smoothing` when mounted. It contains no coordinates, timestamps, speed, or participant identity.

Android `live_location_publish_result` records the first realtime publish acknowledgment/failure and subsequent success/failure transitions per channel connection. Only `source_type=live_share|group_run` and `result=success|failure` are sent; payloads, location, and identifiers are excluded. Enqueueing a message or starting a stream alone does not establish delivery.

`activity_event_rsvp_result` records join/leave success or failure with only bounded `entry_source`, `selection_type`, and `result`. On iOS and Android, `group_participant_location_unavailable` records a participant selection without an available location, and `group_participant_focused` records a successful map focus with only `source_type=participant_pill|group_card`; participant IDs, names, and coordinates are excluded.

Android planned-activity cancellation retains `activity_event_cancellation_result` with only bounded `entry_source`, `group_run_enabled`, and `result=success|failure`. Recurring cancellations also emit the existing `activity_event_series_changed` with `selection_type=this|following|series` and result. The result describes the server mutation independently of a subsequent Group refresh; IDs, titles, dates, and cancellation content are excluded.

`feature_exposed` with `feature=group_activity_recovery` records restoration of durable event context. It contains no event ID, participant names, or location. Live-map reconnection emits safe recovery diagnostics and existing participant presence analytics.

- iOS and Android running cadence use `feature_exposed` with only `feature=running_cadence_live` or `running_cadence_summary` when those surfaces appear. Recording quality reports availability only; cadence values, step counts, samples, timestamps, and activity IDs are excluded.

- Android recording emits `activity_recording_quality` with only `running_cadence_available` for motion coverage. Optional motion permission uses the canonical requested/completed events and a bounded result, without step timestamps or counts.

## Apple Watch running parity

The Watch app toggle, automatic Plainstride Watch imports, and allowlisted lap/goal/alert controls reuse the existing typed events. `health_workout_write_back` records phone write success/failure or a skip backed by a confirmed same-session Watch save, with only source, result, and normalized failure category. See `docs/apple-watch-running-parity.md` for exact values and offline limits. No exact health metrics, route points, session IDs, or target values enter these events.

- Gemini assistant generation emits server diagnostics with success/failure and coarse latency; failures include only operation, numeric HTTP status when available, and a bounded category. Prompts, replies, runner context, and provider error bodies are excluded. Existing client assistant outcome events remain unchanged.

### Activity duration semantics

- New phone-recorded outdoor activities use moving time for the `activity_finished` / `activity_saved` `duration_bucket`. Both events also carry `elapsed_duration_bucket`, using the same coarse duration buckets over start-to-finish wall-clock time.
- No coordinates, speed samples, exact durations, or stop locations enter analytics. Other event timing and workout-goal progress retain their existing clocks.

- Live-coach planning fallback diagnostics use only operation, numeric HTTP status, and bounded failure category, including timeouts. Existing moment/provider-result events remain unchanged; diagnostics never include runner context or generated phrases.

- iOS and Android `live_guidance_preparation_result` permits only `source_type` (`selection`, `generation`, `start`, `attachment`) and bounded result (`pending`, `generating`, `ready`, `fallback`, `failure`). Backend `live_coach_preparation` diagnostics record cache reuse, readiness, attachment, and coarse generation latency. Neither includes preparation/session IDs, request fingerprints, prompts, context, phrases, or exact runner metrics.

- iOS coaching reference diagnostics report only a bounded source (`profile`, `local_history`, `unavailable`) when it changes. Pace values, activity IDs, dates, and runner data are excluded; `live_guidance_eligibility_resolved` includes this optional `source_type`; existing moment and provider-outcome events stay unchanged.

- Android `live_guidance_reference_resolved` reports `source_type=server_statistics|unavailable` when starting a catalog workout that requests an athlete reference; it excludes pace, activity identifiers, and dates.
- Guide-profile recovery emits `guide_profile_resolution` diagnostics with bounded source/outcome. Activity completion emits `activity_completion_task` with operation/outcome and safe failure metadata only; no user IDs, prompts, activity bodies, or provider error bodies are logged.

- Weekly reviews use shared `ai_attempt` / `ai_generation` diagnostics with operation `weekly_review`. These retain the existing metadata-only privacy contract; no new client event or runner identifier is added.

- iOS and Android `live_guidance_speed_change` record `source_type=increase|decrease` and `result=detected|spoken|audio_unavailable` (plus Android `stale` for dropped queued alerts) for independent local speed-change guidance. It excludes raw speed, pace, profile, locations, timestamps, and activity identifiers. The cue-wording and bundled-recording update retains these event names and bounded properties; preparation diagnostics log only ready/expected counts, never scripts or measurements.

- Phone finish/save events use `moving_time_method=gps_observations_v2` for outdoor timestamped stop accounting; iOS explicit Indoor recording uses `indoor_active_duration`. Existing `indoor` and effective `auto_pause_enabled` booleans describe configuration. These bounded implementation values never contain locations, sensor readings or raw observations.

- Android `activity_share_previewed` includes `count_bucket` for the coarse number of geotagged photos eligible for route annotations. Off-map or unavailable thumbnails may be omitted from the rendered card. iOS records only `source_type=activity_detail|post_save`; schematic cards omit geotagged photo pins.
- iOS and Android post-save sharing reuse `activity_share_previewed` and `activity_share_action` with `source_type=post_save`; preparation failure uses `result=prepare_failed`; Android share-sheet launch failure uses `result=share_failed`. iOS style and privacy choices and caption copying use the bounded results `photo_selected|route_selected|stats_selected|route_hidden|route_shown|route_endpoints_hidden|approximate_area_shown|approximate_area_hidden|caption_copied`. No activity identifiers, exact metrics, coordinates, links, or captions are included.

## Control hit targets

- Enlarging a control's label hit area retains its existing action analytics. Taps on row padding or transparent spacers execute the same action and event path as taps on text; no separate hit-area event or coordinate is collected.

## Account Statistics

- iOS and Android Me weekly summaries emit `feature_exposed` with only `feature=me_weekly_run_goal`. Goal frequency, activity counts, schedule differences, dates, source IDs, and health measurements are excluded. Existing server-statistics refresh and Progress-entry events remain unchanged.

- The iOS Progress Weekly Streak card emits `feature_exposed` with only `feature=weekly_streak` once per Progress view visit when the card appears. The event excludes streak lengths, activity counts, dates, and identifiers.
- iOS Today reuses `feature_exposed` with `feature=weekly_streak`, `entry_source=today`, and bounded `result=shown|intro_shown|opened|dismissed`. The Progress open event uses `entry_source=today` for the direct Today entry. A shown post-save streak highlight uses `feature_exposed(feature=weekly_streak, entry_source=post_save, result=celebrated)`. These streak events exclude streak lengths, metrics, active dates, and identifiers.

- Successful server snapshot refresh emits existing `feature_exposed` with `feature = server_statistics`. Existing Progress controls and insight exposure events retain their coarse/semantic properties. Snapshot metrics, evidence, account/activity/source IDs, routes, timestamps, and raw errors never enter analytics.

## App Review

- `app_review_requested` records only invocation of StoreKit’s native review action or Android Play’s `launchReviewFlow` after the persisted three-save milestone and explicit post-save exit. It carries no event-specific properties; standard shared context and authentication collection rules still apply.
- Never interpret this event as prompt presentation, rating, submission, or sentiment. Do not send activity IDs, workout facts, exact save counts, or review content.

- Debug review requests emit only `feature_exposed` with `feature=debug_app_review_request`; they never emit production `app_review_requested` or alter milestone persistence.

## Stretch customization

- Opening the optional warm-up from a planned workout card emits `feature_exposed` with only `feature=planned_workout_warmup` and `result=opened`. Existing stretch funnel events continue to use the `today` source and actual stable routine ID; no workout or plan identifiers are sent.

- `stretch_routine_edited` records `result=opened|add|remove|replace|reorder|duration|undo|saved|reset`, with stable built-in `routine_id`, optional `activity_type`, `source_type=post_save|today|standalone`, and `stretch_customized` indicating whether the selected routine is customized. Draft actions describe editor interactions, not persisted changes; only saved/reset changes persistence.
- Existing stretch funnel events also include bounded source and customized status. Existing hold-time count buckets remain unchanged. No free text, custom IDs, posture sequences, selected body areas or health conditions are sent.

- Stretch starts and successful editor saves/resets include posture-count buckets (`one_to_three`, `four_to_six`, `seven_plus`) and estimated duration buckets (`under_3_min`, `3_to_6_min`, `6_plus_min`). Per-step/completion count buckets continue to mean held time.

- Entry-point defaults do not add an analytics event or property. Existing stretch offer/start events continue to report the stable routine ID actually shown or started; Today defaults to `pre_run_v1`, while post-save defaults to `standing_standard_v1`, regardless of indoor/outdoor context or saved customization requirements.

- iOS and Android `stretch_interface_used` records bounded `result=instructions_opened|options_opened|routines_opened|voice_enabled|voice_disabled|feedback_enabled|feedback_disabled`, stable `routine_id`, `source_type`, `stretch_customized`, and optional `activity_type`. Android also records `result=audio_ready|audio_unavailable` after preparing the selected voice’s routine clips, without voice IDs, transcripts, or audio. It contains no instruction text or user content. Today uses the existing offered/started/dismissed funnel with `source_type=today`.

- iOS and Android activity editors emit `feature_exposed` with `feature=activity_editor` on opening and `feature=activity_editor_saved` after successful metadata save. Android also emits `feature_exposed(feature=activity_editor_expanded_inputs)` once when its wrapping title and full-width distance inputs appear; typing and field contents are never tracked. No titles, metric values, or photo data are included.

- The iOS shared photo management strip retains finish-review photo events and emits existing `photo_capture_attempted`, `photo_captured`, `photo_previewed`, `photo_removed`, and `photo_reordered` events for edit drafts with `source_type=activity_edit`. Capture events include only `location_attached` as a boolean; no images, coordinates, filenames, or user content are sent. Remove/reorder describe draft actions, with persistence confirmed by `activity_editor_saved`. Native drag drops and accessibility move actions share the same reorder event; beginning or cancelling a drag does not emit a reorder.


Android Social home/feed refresh emits `social_feed_refresh_result` with only `source_type=manual|automatic` and `result=success|failure`, excluding account IDs, feed contents, timestamps, and raw failures. Manual means Feed pull-to-refresh; automatic covers existing initial, tab, and mutation-follow-up refreshes.

iOS emits `social_activity_post_reconciled` when a confirmed upload adds its canonical post to the loaded feed. The only property is the bucketed lookup-to-insertion duration (`latency_bucket`). Account, activity and post identifiers are excluded.

Android shared inbox/roster refresh emits `social_state_refresh_result` with only `source_type=foreground|push` and `result=success|failure`. It excludes notification content, relationship/account IDs, names, and exact counts.

iOS and Android emit `social_post_map_visibility_changed` for a confirmed activity-post privacy update. It includes only `selection_type=hide_endpoints|show_full_route` and `result=success|failure`. There are no post, activity, or user identifiers, geometry, or coordinates.


- iOS and Android `workout_feedback_opened` record `source_type=finish_review` when the save-review Feedback entry opens the reusable editor. It includes no selections, workout identifiers, coaching text, or sensor values. Existing submission events are unchanged.

### Single recording entry

- `activity_recording_entry`: `entry_source` is `app` or `group_activity`; `result` is `prepared` or `reused_existing`. Opening an existing recording/review does not emit a new `activity_started` event. No recording IDs, event IDs, or user content are included.

- iOS photo import location fixes retain existing `photo_captured.location_attached` instrumentation, including pre-activity imports; the boolean reflects the imported metadata. No capture times or coordinates enter analytics.

- iOS automatic `photo_album_export_completed.count_bucket` counts only camera photos eligible for export; library imports are excluded before permission requests and produce no export event when no camera photos remain. Existing `photo_captured.location_attached` reflects resolved asset/EXIF GPS after placement. Metadata diagnostics contain availability booleans and bounded placement reasons only, never asset IDs, file paths, dates, or coordinates.

- Android `photo_import_location_access` records only `source_type=activity_edit|finish_photo_library` and `result=requested|granted|denied` for optional photo-metadata access. Existing `photo_captured.location_attached` reflects actual plausible GPS for imports, without camera-route fallback. Automatic album event counts exclude imports, and imported-only saves emit no album event. Import diagnostics contain operation/error type or bounded placement reason only; no URIs, filenames, photo IDs, dates, or coordinates are logged.

### Group recording selection and location consent

- `group_activity_recording_selection_changed`: `selection_type=joined|solo`, `entry_source=today|group_activity`. Records explicit next-recording selection or attaching an existing unlinked recording.
- `group_activity_location_sharing_changed`: `selection_type=on|off`, `result=requested|success|failure`. Records the current user's location consent operation independently from recording linkage. Today explicit opt-in records success only after the authorized sharing state becomes active; rejected server snapshots record failure. Existing `group_run_join_attempted` / `group_run_joined` events retain their transport semantics.
- Neither event includes account, event, recording, participant identifiers, titles, or coordinates.

- Android post-run guidance feedback mirrors iOS `live_guidance_feedback_submitted`: bounded `selection_type=helpful|too_much|too_generic|bad_timing` and `cue_count_bucket`. Counts persist locally; analytics excludes coaching text and workout/activity identifiers.

- Bundled countdown playback continues to report `activity_voice_enqueue` with `source_type=bundled_audio` and success/failed results after playback completion, including audio unavailable at a requested beat. The visible beat awaits rendered playback and its minimum duration; playback failure shows one transient unavailable notice per countdown, independently of full coaching-pack readiness. No audio timing, spoken text, or voice identity is collected.

- On iOS, expanding a scheduled roster records `feature_exposed` with `feature=activity_event_roster` and `result=opened`. It includes no names or counts.
- Scheduled attendance on iOS and Android uses `activity_event_arrival_changed` with `selection_type=arrive` and `activity_event_finish_changed` with `selection_type=finish`. Both record `result=success|failure` separately from RSVP, workout recording and live-map sharing. Existing ad hoc check-in can retain `selection_type=undo`. No location, timestamps or participant or event identifiers are collected.

### Race goal and planning window

- Both clients emit `planning_surface_opened` with bounded `source_type=race_goal_edit`, `entry_source=plan_details` when opening the saved race editor.
- `race_goal_updated` records only `result=success|failure` and `selection_type=short|standard`. Dates, distances, finish times, frequencies, goal/plan IDs, free text, and body measurements are excluded.
- Initial short-session and optional-mobility edits reuse `plan_intake_answer_edited` with bounded `selection_type=short_sessions|optional_mobility`, `source_type=conversation`.
- Backend operational `generated_window_refreshed` records bounded reason (`goal_updated|policy_updated|refill`), phase, and required-session count only. It is a privacy-safe service diagnostic, not a client analytics event.
- Opening an iOS or Android scheduled workout detail from Plan Details uses `feature_exposed` with fixed `feature=plan_workout_details` and `result=opened`; workout IDs, titles, phases, dates, duration and effort targets are excluded. Phases appear on that detail page without a separate expansion event.
- Expanding or collapsing a dated Plan Details schedule week uses `feature_exposed` with fixed `feature=plan_schedule_week_toggled` and `result=expanded|collapsed`. Week numbers, dates, timezone, schedule contents and identifiers are excluded.

- Backend `catalog_programme_decision` operational analytics records only bounded `outcome=initial|same_week|advanced|repeated|completed`, existing planning-event trigger or `refill`, and `result=version_created`. It excludes programme/runner/workout IDs, dates, readiness/effort values, activity facts and text. `catalog_programme_failed` diagnostics contain only operation and bounded failure category.
- Backend `scheduled_rest_day` operational analytics records only bounded `result=rest_recommended` and `source=active_plan` when an active plan has no required workout today. Dates, timezone values, identifiers and workout details are excluded.

- Structured running generation retains existing operational refresh analytics and adds only `structuredRunning` as a boolean. Workout kind, quality seconds, per-phase effort and durations remain prescription data, not analytics properties.

- Backend `goal_feasibility_decision` records only `result=eligible|blocked`. Goal distance/date, experience, history, runner identifiers and user text are excluded. Expected infeasibility is validation flow, not an error log.

- Reported session-effort planning adds only `reportedEffortLoadAvailable` (boolean) to persisted engine decisions and the existing bounded refresh diagnostic. Ratings, duration×effort values, coverage counts/ratios, activity/completion IDs and private metadata never enter analytics.

- Generic running allowance staging adds only `stagedRunningProgression` and `runningProgressionHeld` (booleans) to `generated_plan_created` and the existing `generated_window_refreshed` diagnostic. Staging excludes adverse holds; the hold boolean distinguishes negative evidence from progression. Detailed policy targets and eligibility remain private persisted engine decision data; exact volume, dates, constraints, history and identifiers are excluded from analytics.

- iOS/Android optional session effort uses `feature_exposed` only with bounded `feature=session_effort_optional|session_effort_selected|session_effort_cleared|session_effort_saved`. Selection values, rating, duration×effort, activity IDs and feedback content are excluded; saved exposure follows durable local save. Categorical feedback events stay separate.

- Running benchmarks emit only bounded status/source/presence and operation/category through `running_benchmark_updated`, `running_benchmark_validation`, `running_benchmark_fallback` and version decision metadata. Distance, time, date, pace, performance estimate, goal/activity identifiers and user text are excluded. Expected invalid input is validation flow, not an error log.
- Opening or editing the benchmark summary in Plan Details continues to use the existing bounded `planning_surface_opened(source_type=running_benchmark, entry_source=plan_details)` event; summary visibility itself adds no event.

- The optional benchmark editor uses `planning_surface_opened` with `source_type=running_benchmark`, `entry_source=plan_details`; `feature_exposed` uses bounded `feature=running_benchmark_saved|running_benchmark_removed|running_benchmark_save` and success/failure only. Report fields, dates, pace estimates, rating, identifiers and entered content are excluded.

- Durable iOS/Android performed-workout save uses `feature_exposed` with only `feature=performed_workout_saved` after local persistence. Receipt/plan/workout identifiers, revisions, hashes, exact effort and suitability are excluded. Backend reconciliation retains its bounded recorded/replayed categories.

- Opening running programme progress that needs review emits only `feature_exposed` with `feature=running_programme_review`. Source-week indices, calendar estimates, constraint details, prescriptions and identifiers are excluded. Expected schedule/programme validation logs only bounded operation/category.

- Existing-plan `running_plan_review` operational diagnostics use only `result=entered|cleared` and the bounded validation category. They exclude plan/version/workout/issuance identifiers, exact volume/caps/dates, ratings and private engine content. Repeated unchanged review does not emit a new entry. Generic running review reuses `feature=running_programme_review`; no new personal-data property is added.

## Activity reconciliation

- Existing `activity_sync_completed` / `activity_sync_failed` events retain safe source/route/error-category properties. Reconciliation checkpoints use `feature_exposed` with `feature=activity_reconciliation` and bounded `result=pending|complete`. No account/activity/workout IDs, receipts, exact ratings or entered text are emitted.

- iOS and Android showing the planned-workout recovery caution emit `feature_exposed` with only `feature=planned_workout_recovery_advice`. Backend `today_plan_preserved` reports only bounded result `recovery_change_recommended`; `recovery_workout_change` reports `blocked|rest_allowed|recovery_allowed`. These diagnostics contain no activity/plan/workout/runner IDs, load/readiness values, dates, prescription text or entered content. Existing Change workout and Apply events remain unchanged.

- iOS emits `feature_exposed` with `feature=activity_photo_order_synced` and a coarse photo-count bucket after an activity snapshot containing ordered photos is accepted. It excludes photo/activity IDs, positions, capture timestamps and image metadata. Existing editor save and photo reorder events remain unchanged.

### Explicit iOS plan adjustments

- `feature_exposed` records only fixed `feature=plan_adjustment_move|availability|pause|edit_pause|resume|rebuild|end|undo` with `result=opened|previewed|applied|failed`. Applied follows accepted canonical state. The reused event editor retains its existing race-goal events.
- Backend `plan_change_preview` and `plan_change_apply` diagnostics carry only bounded operation/result; failures carry operation/status/category/error type. Preview suppresses speculative generated/catalog refresh diagnostics.
- Account/plan/workout/command IDs, revisions, hashes, dates, weekday selections, schedule contents, readiness responses and optional reasons are excluded. Reasons remain only in private `PlanChangeCommand` audit rows and never act as readiness evidence.

- iOS expanding the Plan Details past-week group uses `feature_exposed` with fixed `feature=plan_past_weeks`, `result=expanded|collapsed`; Android reuses the existing `plan_schedule_week_toggled` event for that disclosure. Opening an exactly associated completed activity uses `feature_exposed` with fixed `feature=plan_completed_activity`, `result=opened`. No week numbers, dates, account/activity/workout identifiers, receipt data or metrics are included. Backend `planned_workout_complete` reports only bounded `result=complete`, `source=active_plan`.

## Explicit planned-workout completion

- iOS and Android use `feature_exposed` with `feature=manual_workout_completion`, `selection_type=link|complete|undo`, and `result=success|failure` for explicit online commands from workout details. `feature=group_workout_completion` records only `result=success|failure` for an accepted optional post-save group-recording link.
- iOS Plan-schedule Workout detail completion choices additionally reuse `manual_workout_completion` with `selection_type=link|complete`, `result=opened`, and fixed `entry_source=plan_workout_details`. Picker and command results retain their existing events; no workout content or identifiers are included.
- Same-day picker results emit `feature_exposed` with `feature=manual_workout_completion_picker`, `source_type=same_day`, and `result=shown|empty` on both clients.
- These events exclude activity/workout/plan/event IDs, titles, dates, metrics, receipt data, candidate counts and user text. Pending recording upload is a retryable local presentation state, not a claimed successful link.

- Loop planner exposure reuses `feature_exposed` with `feature=loop_planner`. Generation reuses `activity_configuration_changed` with `change_type=loop_planner_generate`, bounded activity type and `entry_source` in `initial_location`, `my_location`, `confirmed_start`, `confirmed_via`, `explicit`. Emit only when a generation request starts. Route attachment retains `route_selected` with source `generated` or `community`, coarse route-distance bucket, bounded goal type and coarse workout-target bucket. No queries, places, coordinates, exact targets, provider payloads or route IDs enter analytics.

- Today compact launch controls expose `feature_exposed` with bounded `feature=activity_picker` or `launch_settings`. Direct Route entry reuses `activity_configuration_changed` with `change_type=route_entry` and `selection_type=launch_dock`; selection and attachment keep existing route events. No selected labels, names, recipients, coordinates, or target values are added.

- iOS inline Plan-tab entry retains `planning_surface_opened` with the existing `plan_details` / `plan_picker` surface and bounded entry source. Today footer View activity retains `feature_exposed(feature=plan_completed_activity,result=opened)` with `entry_source=today_complete_footer`; footer Link activity records `feature_exposed(feature=manual_workout_completion,selection_type=link,result=opened)` with the same entry source. Link results retain existing manual-completion success/failure events. No workout/activity identifiers or titles are added.

## Compact goal card (iOS and Android)

- Today card/Free-entry opens retain `goal_editor_opened` with bounded `entry_source = compact_goal_card`, existing activity/goal types, and no target values or workout prose.
- Selecting a mode emits `activity_configuration_changed` with `change_type = goal_mode`, a stable mode enum as `selection_type`, and the same bounded entry source. Existing editor, curated selection, and race planner events continue unchanged.

- iOS loop-planner shared foreground lookup emits `feature_exposed` with `feature=loop_planner_location` and only `result=cached|fresh` when resolving the requested start. It excludes coordinates, accuracy, timestamps, request IDs and per-fix samples.

- iOS selected-route direction marks emit `feature_exposed` with only `feature=route_direction_arrows` when usable geometry is presented. Reverse retains its existing route configuration event; camera frames and individual arrowheads emit no events, coordinates, geometry or route identifiers.

- iOS route comparison browsing reuses `feature_exposed` with only `feature=loop_planner_comparison` and `result=browsed`. No selected index, source IDs, names, place labels, coordinates or exact distance enter analytics. Saved matches retain existing attachment source analytics (`imported`, `community`, or `generated`).

- iOS compact route-start search emits `feature_exposed` with only `feature=loop_planner_start_search` and `result=opened` when opening the existing place sheet. The current-location icon retains existing bounded location-result and generation-trigger events. Search text, start labels, places and coordinates are excluded.

- iOS explicit planner attachment emits `feature_exposed` with only `feature=loop_planner_use`, `entry_source=map` from the comparison panel (the duplicate details sheet is removed), and `result=success|failure` after the shared guarded persistence callback. Stale/inactive choices do not emit an attachment attempt. Existing `route_selected` remains unchanged; no route names, indices, identifiers, coordinates or targets are added.

- iOS planner autocomplete emits `feature_exposed` with `feature=loop_planner_place_search`, `result=results|empty|failure` after a current lookup settles, or `result=selection_failure` when a tapped suggestion cannot resolve. Debounce and selection cancellation emit no failure. Restoring the committed route emits `feature=loop_planner_selection`, `result=restored`; restoring its valid private requested target additionally emits bounded `result=distance_restored` without the target value. Existing submit-sheet exposure and explicit route-selection events remain. No query, place label, route identifier or coordinates are included.
- iOS restored route comparisons emit existing `feature_exposed` with only `feature=loop_planner_selection`, `result=alternatives_restored|selected_only` after matching the selected route’s fresh cache context. Existing cache hit/miss/expired/error and explicit generation events remain. No route IDs, coordinates, waypoint labels, targets or continuation tokens are collected.
- iOS loop-planner exposure includes bounded `result=compact_comparison` for the naturally sized panel, single-row icon metrics and non-layout loading overlay. Loading retains the existing generation/location events. No rendered sizes, font choices, membership state, route names or route identifiers are collected.

- iOS included-place selection/removal emits `feature_exposed` with only `feature=loop_planner_included_place` and `result=selected|removed|viewed` (`viewed` when its map marker reveals the name). No place names, coordinates, queries, route IDs or exact targets are collected.

- iOS direct start-pin interaction emits `feature_exposed` with only `feature=loop_planner_start_drag`, `result=started|completed|cancelled|map_opened|map_selected`. Drag frames and camera movement emit no events. Release or alternative map-tap commit retains the existing `confirmed_start` generation trigger. Coordinates, map regions, pin positions, names and place labels are excluded.

- iOS Music warning visibility uses existing `feature_exposed` with fixed `feature=music_warning_badge`, `result=shown`. Setup and shared live playback affordances use one derived warning state; search text, error payloads, music identifiers and titles are excluded.

### Hybrid route planner

- Capability resolution additionally emits bounded `enrichment_enabled|provider_only` through iOS `feature_exposed(feature=loop_planner_hybrid)` and Android `route_planner_result`. No route data or exact counts are added.
- iOS reuses `feature_exposed` with bounded `feature=loop_planner_shape`, `result=loop|outback_allowed`; `feature=loop_planner_trails`, `result=opened|adopted`; and `feature=loop_planner_hybrid`, `result=continued|exhausted|expired|failure|trails_failed`. These use the existing feature/result property allowlist. Existing generation/cache/attachment events remain.
- Committing a different iOS Nearby radius emits `feature_exposed` with `feature=loop_planner_hybrid` and `result=nearby_radius_changed`. The event contains neither the chosen radius nor the Start location.
- Android reuses `route_planner_result` with `result=shape_loop|shape_outback|trails_opened|trail_adopted|trails_failed|continued|exhausted` in addition to existing outcomes, plus bounded activity/source enums. The typed analytics property allowlist is unchanged.
- No user query, address, coordinate, route or trail name/ID, provider response body, exact target or exact crossing count is emitted. Server diagnostics retain bounded categories/counts and HTTP status only. Route quality metadata stays in private canonical snapshots and never becomes analytics payload.

- Named route run ranking retains existing generation/cache/attachment events. Bounded `rankingPolicy=repetition-utility-v5` identifies the current continuous utility and duplicate-ranking policy; once-per-batch operational `named_run_metadata` adds only available/unavailable counts (0–10); named-run fractions, street names, instructions, recommendation ordinals, provider weights, exact targets, geometry, provider payloads and location are not logged.

### Adhoc activity-event invitations

- Direct invite entry emits fixed `feature_exposed`, `feature=run_together_direct_invite`, `result=opened`. On iOS and Android, only explicit Start now (including an explicit retry) emits the create attempt/success events. Opening can prepare an already retained/preferred room; opening or reopening never creates a room. A synchronous per-opening request guard prevents repeat creation; the store owns operation/revision checks and the UI only records success for the returned invitation. Creation starts without awaiting analytics first. The iOS toolbar Invite retains `group_run_invite_shared` and the participant-count bucket; Close emits no creation or sharing event.
- iOS setup choice taps and Android location choices emit `group_run_setup_choice_selected` with only `entry_source=run_together_setup` and `selection_type=start_now|plan_for_later|share_location_on|share_location_off`. Plan for later opens the existing scheduled composer; cancellation emits no adhoc creation or location-sharing event. Start now opens/reuses a room with the selected location preference and never starts the personal recorder.
- Adhoc event creation/reuse and canonical activity invitation URLs reuse the existing create/join/share events. `feature_exposed` uses bounded `feature=run_together_close|run_together_leave` and `result=success|failure` for explicit room management. Android uses the same creation/join semantics and privacy boundaries. Ensuring an existing event restores room/invitation state without rearming GPS; event membership alone never starts location sharing.
- Opening the host End group run confirmation emits `feature_exposed` with only `feature=run_together_end_confirmation`, `result=opened`. Cancel does not emit a close result; confirmed room closure retains the existing `run_together_close` success/failure event. No room, participant or workout details are collected.
- Hosting, joining and explicit share-link actions retain `group_run_create_attempted`, `group_run_created`, `group_run_join_attempted`, `group_run_joined` and `group_run_invite_shared`; successful creation/join and sharing retain coarse participant-count buckets.
- The shared location notice retains `feature_exposed(feature=run_together_consent, result=opened)` only when displayed. A remembered account-local dismissal suppresses exposure on subsequent explicit On requests; it never emits a sharing success itself. No account key or checkbox preference is collected.
- `feature_exposed` uses fixed `feature=run_together_lobby`, `result=reopened`; `feature=run_together_invite|run_together_consent`, `result=opened`; `feature=run_together_invitation_review`, `result=opened` when incoming-link consent is presented automatically after authenticated startup (or manual setup Review presents consent); and `feature=run_together_scanner` for the shared QR scanner. Reviewing an incoming, pasted or scanned invite never emits a joined event or changes membership until explicit consent succeeds.
- No invitation tokens/URLs, host or participant names/IDs, titles, coordinates, sport/goal/route contents, or exact roster counts enter these new events. Diagnostics use only operation and bounded error category.

### Android Plan and route parity — 2026-11-28

- Plan-tab browsing and Today’s explicit picker keep separate presentation state; both retain existing privacy-safe picker/selection events. Switching from Plan to Today emits only the existing primary-tab selection event, with no implicit picker-open event.
- Android Plan tab exposure uses existing `planning_surface_opened` with `entry_source=plan_tab`; existing schedule/completion/benchmark/race and plan-selection events remain. Adjust reuses the fixed `feature_exposed` feature family `plan_adjustment_<operation>` with `opened|previewed|applied|failed` and no optional reason or schedule content.
- Planner adds bounded `route_planner_result.result` values `cache_hit|cache_miss|cache_expired|cache_error|cache_bypass`, `location_success|location_unavailable`, `start_selected|map_opened|map_cancelled|start_drag_started|start_drag_completed|start_drag_cancelled`, `included_place_selected|included_place_removed|included_place_viewed`, `distance_applied|options_applied|browsed`, and `saved_opened|saved_selected|saved_removed`. Existing activity/source properties remain coarse enums. No query, address, coordinates, place/route/account IDs or names, exact target, geometry, payload or filename is emitted.
- Canonical local generated-route detail uses `route_detail_opened.source_type=generated`; imported/community values retain their existing meaning. Today AI Coach reuses the existing `activity_configuration_changed` event with `change_type=ai_coach` and enabled/disabled selection, plus localized switch semantics. Its state remains the same persisted adaptive-coach preference.

- Android restored generated-route comparisons reuse `route_planner_result.result=alternatives_restored|selected_only` after fresh private cache-context matching; existing cache results and explicit generation events remain. No IDs, coordinates, waypoint labels, exact targets or continuation tokens are emitted.
- Android unified Route entry emits `activity_configuration_changed(change_type=route_entry, selection_type=generate|nearby|saved)` for its opening mode and existing route-selection/removal/direction events. Restored previews and settled search use bounded `route_planner_result.result=restored|search_results|search_empty|search_failure|search_unavailable`; restoring a valid committed requested target additionally emits `distance_restored` without the target value; page/numbered-marker browsing reuses `browsed`. Source preservation includes `imported`, alongside `community|generated`. No geometry, query, place/route/account identifiers, names, exact targets, or stored snapshot contents enter analytics.

Android direct start-pin drags reuse the bounded started/completed/cancelled results above; frames and camera movement emit no events. Only a changed release commits start intent and generates routes. The compact action-row reflow retains existing browsing/attachment events.

### Android Today contextual goal/route parity — 2026-11-28

- Android now emits `goal_editor_opened` with bounded activity/goal types and `entry_source=compact_goal_card`, and `activity_configuration_changed(change_type=goal_mode)` on mode selection with the same entry source. Goal target application retains `goal_value` with `selection_type=preset|custom`; canceled draft values emit no application event.
- Private calorie prerequisite save emits `feature_exposed(feature=calorie_goal_weight,result=saved|failed)` only. Body measurements, profile fields, error text and account identifiers are excluded.
- Today directed geometry exposes existing `feature_exposed(feature=route_direction_arrows)`. Camera/arrow frames emit no events. Route direction/removal/attachment retain existing analytics; no coordinates, route names/IDs, exact targets or draft text enter analytics.

### Flexible event intake

- iOS custom distance and target time/pace reuse `plan_intake_answer_edited` with `selection_type=event_distance|target_time`; usual/weekday session limits use `schedule`; course and experience changes use `event_intent`. Creation and race edits retain existing submit/result events. No distance, pace, duration, ascent, weekday values, course conditions or free text enter event properties.

- Android uses the same bounded `plan_intake_answer_edited` categories for custom distance, target time/pace, usual/weekday limits and course/experience context. Existing race-goal update events report success/failure only; new input measurements and conditions remain private goal data.

### Ordered waypoint controls

- iOS `feature_exposed(feature=loop_planner_included_place)` uses `result=list_opened` when the Waypoints button opens the ordered editor, alongside the existing moved_up/moved_down/applied/selected/removed/viewed results. The viewed result continues to mean revealing the name on a map marker. `feature=loop_planner_waypoint_count` uses bounded `result=count_0` through `count_5` when the editor opens or waypoint actions report a count.
- Android `route_planner_result.result` adds `waypoint_moved_up|waypoint_moved_down` and bounded `waypoint_count_0` through `waypoint_count_5`; existing selected/removed/viewed events remain.
- Never emit waypoint names, queries, coordinates, identifiers, geometry or exact distance. Ordering events contain only action direction and coarse count.

- Waypoint selection, removal, and reordering analytics describe draft interactions. On iOS, Done in Waypoints or Route options commits intent and reports application. Cancel in either editor discards its draft. Picker Close returns to the parent editor with its draft intact. Android commits through Route options Done. In the shared iOS Create flow only Generate requests new routes.

- Pause at goal now uses the same existing `auto_stop_at_goal` configuration/live-option events and `autoStopAtGoal` launch property for eligible Planned/Curated workouts. Eligibility uses the complete authored workout endpoint, with no new target values, workout titles, interval details or identifiers in analytics.

### Rewards Center visibility

- iOS and Android emit `feature_exposed(feature=me_rewards_center_entry)` only when the enabled Me entry is mounted, bounded by its visible visit rather than config refresh. Hidden entries emit no exposure. Existing `rewards_center_opened` and bounded Me destination events occur only for permitted content/navigation. No account IDs, codes, grant data, configuration timestamps, or raw failures are included.
- Admin operational telemetry adds only bounded operation `rewards_center_control_update` with success/failure; the transactional audit remains authoritative.

- iOS device-local manual launch restoration reuses `feature_exposed` with fixed `feature=activity_launch_setup`, `result=restored`. Explicit sport, mode and applied-goal changes retain existing configuration events; synced default learning retains live-start preference events. Exact targets, account identifiers, and stored setup contents are excluded.
- iOS unavailable personal-plan launch recovery reuses `feature_exposed(feature=activity_launch_setup, result=unavailable_plan_fallback)` when Today restores Run/Free. Existing scheduled activity and recording-start events remain; no plan/event identifiers, workout contents or pause details enter analytics.

- Android process-owned Today route setup emits `feature_exposed(feature=today_route_session,result=started_empty)` when its signed-in account/session owner starts, including account changes. Configuration recreation does not emit another owner-start event. Existing explicit attachment, direction, removal, planner location and generation events remain. No route/account identifiers, coordinates, queries, exact targets or saved snapshot data are included.

### Map-first route finder

- The route finder and existing planner events record bounded layout and Nearby/generation outcomes. Map-first generation adds `feature_exposed(feature=loop_planner_hybrid,result=generation_preview_retained)` when keeping the prior comparison read-only; existing request and cache outcome events retain their semantics. Route names, IDs, coordinates, geometry, exact distances, and waypoint details stay out of telemetry.
- iOS mode switches use `activity_configuration_changed(change_type=route_finder_mode,selection_type=nearby|saved|generate)`. The Create label keeps the `generate` value. Explicit authored Save emits `feature_exposed(feature=route_finder_explicit_save,result=success|failure)` independently of Use and without a workout attachment event.
- Shared Find and Create retain the existing mode event values (`nearby` and `generate`). iOS Find emits `feature_exposed(feature=route_find)` with `result=opened|search_submitted|saved_filter|race_filter|near_selected|near_cleared|area_searched|place_selected|previewed|used|unsaved|map_attribution_opened`. `unsaved` is historical race-pin removal only; there is no Find bookmark-creation action. Searches, place names, addresses, route/revision IDs, coordinates, and geometry stay out of product analytics.
- Opening map credit in iOS Create emits `feature_exposed(feature=loop_planner,result=map_attribution_opened)` with no provider, route, or URL properties.
- When the iOS route elevation chart becomes visible, emit `feature_exposed(feature=route_elevation_profile,result=find_preview|planner_card)` once per preview. Both Find and Create cards use `planner_card`. The exposure excludes route identifiers, geometry, elevation, and distance values.
- Historical iOS Route preview Customize actions emitted `feature_exposed(feature=route_finder_customize,result=started)` from Nearby and `feature_exposed(feature=route_find,result=customized)` from Find results.
- Shared iOS Find also emits bounded `route_find` results for All selection and private rename (`all_filter|renamed|rename_failed`). Saved management reuses `route_import_deleted`, `route_bookmark_changed`, and `route_publication_removed`. The Files flow emits `feature_exposed` using an entry-specific feature (`today_route_import|workout_setup_route_import|social_route_import|planned_activity_route_import|joined_activity_route_import|my_routes_file_import|connection_route_file_import`) with `result=picker_opened|picker_cancelled|previewed|preview_cancelled|file_failed|save_failed|saved`. These events omit filenames, names, file contents, coordinates and route or account identifiers.
- Today event-card route retry emits `activity_configuration_changed` with `change_type=today_group_route|today_activity_route` and `selection_type=retry`. The event ID and route details are excluded.
- Android Find reuses `route_planner_result` for `find_opened|find_search_submitted|find_all_filter|find_saved_filter|find_race_filter|find_success|find_failure|find_preview|find_unsaved|find_bookmark_failure|find_used|find_renamed|find_rename_failed`. The route Use action emits `accepted` with its existing source, including `race_course`. Historical Find outcomes include `find_preview_map`, `find_customize` and `find_saved`.
- Android Find destination selection uses `find_near_selected|find_near_cleared`. Its settled place searches use `find_place_results|find_place_empty|find_place_failure|find_place_unavailable`. These events omit queries, place names, addresses, and coordinates.
- Android Files uses `feature_exposed` with `feature=today_route_import|social_route_import|planned_activity_route_import|my_routes_file_import` and `result=picker_opened|picker_cancelled|previewed|preview_cancelled|file_failed|save_failed|saved`. Existing document picker import outcomes continue to use `route_imported`. Saved management uses `route_import_deleted` or `route_publication_removed`. Filenames, IDs, search text and route geometry stay out of analytics.
- Android records chart visibility through `route_planner_result` with `result=find_preview_elevation|planner_card_elevation|create_card_elevation`. Opening route-data credit uses `map_attribution_opened`. These outcomes use existing coarse activity properties and exclude identifiers, provider, geometry, elevation and distance values.
- Android shared-map entry reports Nearby under the existing trace, and explicit map mode switches record `activity_configuration_changed(change_type=route_library_tab,selection_type=nearby|generate)`. The planner keeps the bounded results `mode_create|waypoint_editor_opened|saved_private`. Explicit generated Save emits `saved_private` independently of route Use.
- Admin telemetry adds `map_first_route_finder_control_update` with success/failure. The audited feature-control transaction records the authoritative change.

### Active-run voice messages

- iOS `live_voice_message` uses categorical `result` (`sent|failed|played|acknowledged|leader_changed`), `selection_type` (`private|broadcast`) and `source_type` (`inline`). Android emits the same event/categories through its typed analytics boundary.
- Invited cheer sends retain `live_voice_cheer_sent` even through the new private-send path; legacy original-clip playback and heart actions retain `live_voice_cheer_played`/`live_voice_cheer_acknowledged` with their existing categorical properties. Private replies and participant messages use the new message event; broadcast receipts remain per recipient in authenticated product state.
- No audio, transcript, name, message/room/event/account identifiers, recipient lists, location, or free-form errors enter analytics.
- iOS participant map cards (including self) emit `feature_exposed(feature=group_participant_location_details, result=opened, source_type=participant_card)` when opening compact-pill location details. No location values, freshness ages, accuracy measurements or participant identifiers enter the event.
- iOS participant voice map cards emit `feature_exposed` with `feature=group_participant_voice`, `result=available|unavailable`, and `source_type=participant_card`. Actual-playback pill promotion uses `feature_exposed(feature=group_participant_speaking,result=promoted,source_type=participant_strip)` without sender identity or timing. Opening an eligible participant's direct microphone retains `live_voice_message(result=participant_selected, selection_type=private, source_type=inline)`; there is no intermediate action selection. Capture/send outcomes retain the existing events.
### Indoor equipment totals (iOS)

- Reuses `feature_exposed` with fixed `feature=indoor_equipment_scan|indoor_totals_manual` and bounded `result=opened|camera_opened|library_opened|library_selected|submitted|auto_submitted|retried|reviewed|applied|cancelled|failed|manual_opened|manual_fallback|cloud_result|on_device_result|network_unknown|network_healthy|network_poor|network_offline`. These network categories describe the global OS path status only, never measured bandwidth or signal strength. New-photo extraction emits `auto_submitted` and one temporary-editor confirmation emits `applied`. The simplified inline editor exposes no explicit Retry action and therefore no longer emits `retried`; provider-level transient retries are unchanged. Totals confirmation is explicit and separate from Activity Save; existing save and Health write-back instrumentation remains.
- No photo, OCR text, measurements, units, request/activity identifiers, location, filenames or raw errors enter analytics. Private correction provenance and optional workout location are canonical activity data only.
- An explicit indoor distance unit selection that changes the remembered preference emits `result=distance_unit_changed` on the existing indoor editor event. The selected unit stays on the device.

- iOS inline Workout details reuses `indoor_totals_manual` with `result=opened` for the Edit manually menu choice and `indoor_equipment_scan` for photo review. Take photo and Choose photo menu choices use the existing bounded `result=camera_opened|library_opened`, from the normal nonediting menu and the camera’s library action. Cancelling the initial library picker or using Close emits `cancelled` and `manual_opened` while leaving temporary totals unapplied; failure keeps the flow open and retains `failed|manual_fallback`. A successful read emits `reviewed` before returning to inline editing; existing `opened|applied|cancelled`, extraction/provider and failure results retain their meaning. No typed totals, image data, OCR text or account/activity identifiers are emitted.

- iOS manual Add Workout uses `feature_exposed` with fixed `feature=manual_workout_equipment_scan` and bounded `result=camera_opened|library_opened|library_selected|auto_submitted|reviewed|failed|manual_fallback|cancelled`. Cancelling the initial library picker or using Close emits `cancelled`. `reviewed` means the reader found a usable duration or distance. Manual inputs take precedence in the draft, and Save remains a separate action. The event excludes images, OCR text, totals, units, account/activity identifiers, and raw errors.

- Inline voice replies use peer-only authorization and explicit completed item IDs. Completion is separate from played/heard and emits no message/peer IDs or content; the categorical sent/failed result remains the application signal. Playback settings are removed; the master Voice configuration event is unchanged.

- Manual indoor elevation confirmation additionally reuses `feature_exposed` with fixed `feature=indoor_elevation_manual`, `result=applied` only when canonical elevation changes. No exact elevation, units, activity/account identifiers or entered text are emitted; no-op Done and Cancel emit no elevation application event.

- The iOS and Android Today action rail reuses `feature_exposed` with fixed `feature=today_action_rail` and bounded `result=expanded|collapsed|stretch|photo|group_run`; expanded/collapsed now represent only explicit saved chevron choices. Temporary visibility changes emit no preference decision. The moved Stretch entry adds bounded result=stretch; its existing stretch lifecycle events and Today launch context remain unchanged. Existing photo/group events retain their semantics. No run count, account/session identifier, photo contents or metadata enter analytics.

### Apple Health possible-duplicate review (iOS)

- Opening the workout-type chooser reuses `feature_exposed(feature=health_import_type_filter,result=opened)`. Opening alone does not change import control attribution; type changes retain `activity_type`, individual changes retain `individual_workout`, and combined use retains `mixed`. Restored defaults retain `default`.
- Reuses `feature_exposed` with fixed `feature=health_import_duplicate_review`, bounded `result=viewed|import_anyway|unchecked|skipped`. Ordinary workout Skip uses fixed `feature=health_import_review`, `result=skipped`. Skipping the final candidate returns to the prior view without recording import completion. Existing Health import completion/selection events remain unchanged.
- No workout/account/HealthKit identifiers, titles, source app names, timestamps, sport metrics, similarity values or Health contents enter these events.

## Garmin local OAuth linking

- Garmin local OAuth emits server-only `garmin_link_result` with `schema_version=1` and closed `result=started|connected|denied|invalid_state|invalid_callback|provider_failed|identity_conflict|disconnected|unsupported_client`. Codes, state, verifiers, tokens, URLs, provider/account identities, permissions and raw errors are excluded. The local fixture and production linking share these result-only diagnostics; production route eligibility rejection emits `unsupported_client`.

- Direct Garmin history edits emit server-only `garmin_activity_edit_result` with `schema_version=1` and bounded `result=updated|retained|untrusted_source`. No identifiers, dates, metrics, source payloads, user-entered content or credentials are emitted. This diagnostic does not enqueue product planning/AI or social events. See `garmin-integration.md` for the history-only edit boundary.

### iOS Today sport selector discovery

- The anchored sport callout reuses coordinated-tooltip analytics: `feature_exposed(feature=today_sport_selector_tip)` on presentation and `activity_configuration_changed(change_type=coordinated_tooltip, source_type=today_sport_selector, selection_type=opened|dismissed)` on dismissal. Existing activity-picker exposure and sport selection events remain. No sport title, goal, account identifier or user content is added. The revised copy retains these analytics identifiers; only device-local eligibility keys move to v3. Exposure is recorded on actual callout mounting, once per app-process session across the first three qualifying sessions. Closing or withdrawing a displayed tip does not record another exposure in that session.

- iOS coach overview sheet changes reuse `feature_exposed` with only `feature=group_coach_overview`, `result=expanded|collapsed|minimized`, and `source_type=coach`. No event, participant, location, voice-content or recording identifiers are included.

Android Today sport selector discovery uses `feature_exposed(feature=today_sport_selector_tip)` once on actual callout mounting in each of three qualifying process launches. Dismissal reuses `activity_configuration_changed(change_type=coordinated_tooltip, source_type=today_sport_selector, selection_type=opened|dismissed)`. No copy, sport, goal, account identifier or user content is collected.

### Scheduled activity route authoring

- Route changes saved through the shared Plan Activity composer reuse `route_selected` / `route_removed`, with `source_type=scheduled_group_run` for Group-linked events and `source_type=scheduled_activity` for standalone events. Cancel and failed saves emit no route change. No event/Group identifiers, names, geometry, meetup coordinates or user-entered content enter analytics.

### iOS Social invitation QR codes

- `feature_exposed` uses bounded `feature=social_invitation_qr_group|social_invitation_qr_scheduled_activity` and `result=opened|failed|copied|shared`. No invitation URL/token, title, date/time, Group/event/account identity, or roster content is emitted.
- Explicit QR acceptance uses `group_invitation_accepted` for Groups and `activity_event_rsvp_result` for scheduled activities with `entry_source=qr_invitation`.

### Android Health Connect permissions

- Health education now forwards its existing `health_connect_education_viewed` and `health_connect_permission_requested` events through product analytics. Only bounded availability/state or `all|partial` results are included.
- Permission callbacks emit `health_connect_permission_result` with `result=none_granted|granted`; `granted` means a nonempty returned set, not full access. Platform launch failures emit `health_connect_permission_launch(result=failed)`.
- Events omit permission names, health contents, identifiers, package names and exception text. Normal cancellation is not an error log; launch diagnostics include only operation and normalized failure category.

### Garmin connected devices parity

- Android reuses `connections_action` with bounded `control=garmin_authorize_started|garmin_authorize_failed|garmin_disconnected|garmin_disconnect_failed|garmin_privacy` and `source_type=garmin`. Root, Add and provider-details actions retain the existing connection event family. No account/provider/activity IDs, consent URLs, dates, device names or imported metrics are collected.
- iOS keeps `feature_exposed`, `feature=garmin_connection`, with existing bounded results for connection actions; toolbar entry records `feature=connections_toolbar`, `result=root_opened`. Attribution/layout changes introduce no health-data analytics.

### iOS Connections setup and transfers

Connections reuses `feature_exposed` with `feature=connections_toolbar` and bounded `result=root_opened|garmin_opened|plan_opened|routes_opened|route_selected|route_not_exportable|activity_file_opened|route_file_opened|health_opened`. `routes_opened` marks the Garmin route-finder entry, and `route_selected` marks the route accepted for confirmation (the historical `route_not_exportable` value is no longer emitted by route source selection). The static Garmin sync status emits no interaction event. Existing Garmin consent/export and import-completion events remain authoritative for outcomes. No account/device IDs, import dates, file names, activities, route geometry or credentials are included.


The Garmin shared finder additionally emits `activity_configuration_changed` with `change_type=route_finder_mode`, `selection_type=saved` when inline Saved is opened. Existing generation/comparison/use and connection entry/selection events remain in use. No route IDs, names, coordinates, attribution, distances, or Garmin identity are added to product analytics. The previous `route_not_exportable` result is retained historically; route-source membership no longer rejects generated/imported/public selections.

### Apple Health access settings (iOS)

- Reuses `feature_exposed`, fixed `feature=health_access_settings`, bounded `result=authorization_requested|access_checked`. These describe explicit user actions only, with no grant inference or permission, Health sample, account/device, date or identifier properties.

### Browser run signup

- The backend emits `run_board` with `schemaVersion=1` and a bounded `result` of `opened`, `claim_requested`, `save`, `withdraw`, `arrive`, `undoArrival`, `finish` or `undoFinish`. The backend records authenticated finish writes as `activity_event_personal_finish` with `result=finish|undoFinish`. The undo results remain valid for prior API consumers. Refreshes do not count as signups. No identity, event, URL, token, browser cookie, performance or location details are included.

### Weekly run guest RSVP pilot

- Backend lifecycle diagnostics emit `weekly_run_guest_rsvp` with only bounded `result`: `enabled`, `revoked`, `previewed`, `verification_sent`, `confirmed`, `withdrawn`. They contain no identity, event/Group IDs, URL, token, email, display name, meetup, coordinates or route.
- Android link mutations emit `weekly_run_guest_link_changed` with `selection_type=enabled|revoked` and `result=success|failure`. iOS reuses `feature_exposed(feature=weekly_run_guest_link, result=enabled|revoked|failure)`.
- Guest form contents, private email URL visits, and verified guest identities are never product analytics properties. Email provider failures log only operation and HTTP status; provider bodies are not logged.

### Unified activity share scope

- Android `social_activity_link_shared` uses only `selection_type=occurrence|series` and the shared mutation result; existing `weekly_run_guest_link_changed` retains enable/revoke diagnostics. iOS reuses `feature_exposed(feature=social_invitation_qr_scheduled_activity|social_invitation_qr_weekly_series, result=opened|shared|copied|failed)` from the common QR/share destination. No activity, Group, date, identity, email or link/token property is added.
- Native weekly invitation Join keeps existing RSVP-result analytics and never implies map consent. Android occurrence invitations retain their explicit **Join and share live map** consent. Backend lifecycle events remain bounded as documented above.

### iOS Group Calendar and future dates

- Opening the recurring Group Future dates list reuses `feature_exposed(feature=group_future_dates, result=opened)`. Occurrence details retain existing activity events with `entry_source=group_future_dates`; Up Next retains `group_up_next`. No Group, series, occurrence, date, title, attendance identity or RSVP contents are added as analytics properties.
- Opening Calendar from Up Next emits `feature_exposed(feature=group_calendar, result=opened)`. Its occurrence detail uses `entry_source=group_calendar` on existing activity events with the same privacy boundary.

- Authenticated unified route finder emits server-only `route_finder_result` (schema version 1), with bounded `operation=find|detail|bookmark` and `result=success|invalid|not_found|failure`. No query, coordinates, identities, route names/IDs, geometry or source content are logged. Course revision/year-association publication/withdrawal use operator CLI outcomes, not product events. Private catalog object failures use bounded missing/integrity/codec/decode/timeout/configuration diagnostic categories without object keys, buckets, hashes or source data. See `docs/race-course-catalog.md`.

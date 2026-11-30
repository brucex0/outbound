# Social

## Activity photo order

- The accepted activity `clientData.photoOrder` snapshot stores ordered client photo UUIDs before media uploads. Activity reads, feed previews, group results and the full carousel apply this order; media upload completion never writes the order. Older records without it fall back to capture time and client photo UUID for deterministic ties. No schema change or image reencoding is needed.
- Feed metadata waits for the designated first photo to upload instead of temporarily promoting a later photo. It is limited after ordering, so a manually selected cover outside the earliest two captures remains eligible. Private client extras are never serialized in Social payloads.
- Existing records gain an explicit order on their next activity save/sync. This change does not rewrite historical account data. Server behavior requires deploying the backend change.

## Member avatar actions

- iOS and Android member photos and initials use the shared `SocialAvatar` renderer. Standalone avatar actions use `SocialProfileAvatar`; an existing row-wide profile action keeps the renderer inside that single control. Image decoding, cache, cropping, and quality are unchanged.
- Coverage includes feed/detail authors, comments, connection previews/search/requests, Group previews/directories/results/pending invitations, activity participants and invitations, creation/invitation selection rows, individual compact cheerers and full cheerer lists, the live-group roster, Active now, and live-map participant strips/panels. Android Cheer and trusted-contact pickers expose the same avatar action. Selection, management, notification-target, cheerer-count, live-Cheer, and location-focus controls remain separate sibling actions.
- Profile browsing from a picker or comments opens above the retained source; Back preserves its draft and selections. Shared local profile/activity/event navigation keeps nested destinations visible. Android uses a separate ViewModel store for each local profile flow and clears it on dismissal; profile previews are cached before loading the ID-addressed profile. Existing server authorization and blocked-profile behavior remain authoritative.
- Explicitly starting an activity leaves the browsing flow and source picker/comment presentation, then hands off to the app's existing recording navigation. This explicit navigation-away action is separate from browsing and Back. iOS sequences source dismissal after the local profile cover closes; Android closes outside-navigation Cheer/comment sources on handoff.
- Exceptions: the current profile's hero; signed-in account and avatar-editing controls; blocked-person management; noninteractive exported share cards; true geographic map annotations and sport-motion live markers; absent/system identities and the optimistic `current-user` comment placeholder until the server supplies its real identity; and the unreachable synthetic `ActivityFeedView` sample. Geographic annotations keep map selection; the surrounding person strips/panels provide separate profile targets. Route owners currently have text only, so this audit adds no route avatar UI. Watch/Wear contain no member-avatar controls.
- Standalone profile actions expose localized person-specific labels and at least 44 pt / 48 dp targets, including initials fallbacks. Opens reuse `social_profile_opened` with a bounded entry source, never names or person IDs.
- Source review and builds do not verify rendered appearance, screen-reader traversal, retained draft behavior, nested Back, or recording handoff. Check these on physical devices; no simulator/emulator runtime check is implied.

## Friend profile activity history

- `GET /v1/social/posts?userId=<id>&cursor=<opaque cursor>` returns `posts` and `nextFeedCursor`; omit `userId` for the connection feed.
- The endpoint and Social home share one query and Social activity payload, ordered by activity start time and post ID descending, 12 posts per page.
- A target must be the viewer or an accepted, unblocked connection. Each page rechecks access and includes only nondeleted activities/posts visible to connections.
- iOS resolves the discoverable profile relationship before requesting restricted activity history. Unconnected and pending profiles show “Connect to see shared activities.” with the existing Connect, Sent, or incoming-request actions; they do not request history or show a load-error toast. Accepting a request updates the open profile, enables history and refreshes newly visible milestones without making mutation success depend on that refresh.
- The account-scoped Social store owns loaded profile relationships. Connection mutations and complete directory refreshes reconcile them; a loaded missing relationship overrides old navigation previews. Known accepted cached connections keep the existing offline feed fallback. Successful blocks immediately revoke profile access, cached profile posts and connection/feed previews without depending on refresh. Profile 404 responses revoke cached profile access; account changes clear profile snapshots and reject in-flight results.
- iOS profiles fetch their own first page, automatically load older pages, and support pull-to-refresh. The existing feed cache remains an immediate/offline fallback; successful profile loads replace it with the authoritative page. Failures use temporary feedback; pull-to-refresh retries.
- Profile-loaded posts retain independent interaction state so cheers and comments work outside the main feed; this in-memory state clears on account changes.
- Restricted-history exposure and profile connection-request outcomes use `feature_exposed` with bounded `feature=profile_activities_restricted` or `profile_connection_request` (plus success/failure for the request), without person identifiers.
- Profile page loads use `paginated_list_page_loaded` and detail opens use `activity_detail_opened`, with bounded `source_type=friend_profile` and no person identifiers.

## Current Social implementation

This section is an archived pre-consolidation reference. `docs/run-groups.md` defines the implemented Group destination, API, persistence model, and authorization contract; endpoint and terminology descriptions below must not be used for new work.

Social is the production social surface. `GET /v1/social/home` returns only the signed-in runner's accepted connections, joined groups, compatible upcoming group runs, and connection-visible posts. The previous `/v1/social/together` path remains as a temporary backend alias. The client caches the last successful response for a useful offline state. Invitations, Cheers, comments, group joins, and activity sharing are authenticated mutations. Compatibility explanations are share-safe and never expose private plan inputs or health reasons. The database and some internal DTOs retain `Club` names while the product consistently says `Group`.

Social uses one sticky compact feature row with five destinations: `Feed`, `People`, `Circle`, `Groups`, and `Routes`. A runner with accepted connections initially lands on Feed; a runner without accepted connections initially lands on People. The choice is made only once per Social presentation, so a connection refresh never switches tabs underneath the runner. Each destination retains its production store and navigation destinations rather than nesting another navigation stack.

People embeds the production Connections experience: authenticated listing, search, requests, acceptance, decline/cancel, removal, QR, referral, and block management. With no accepted connections, discovery becomes the primary content through labeled Find people, Invite a friend, and Scan QR actions. Search accepts a single Unicode character, normalizes compatibility forms before lookup, and submits committed keyboard input as well as debounced changes, so Chinese names work without a Latin-centric minimum length. One- and two-character queries remain literal; longer queries use indexed trigram matching so minor typos can still find a display name or username. Exact, prefix, and substring matches rank ahead of fuzzy results. Search remains within the entered script and does not transliterate identities between scripts. Its server list uses a stable opaque cursor ordered by relationship update time and ID, and the screen loads 20 relationships at a time. Pull-to-refresh resets the list to its newest page; event invitation pickers exhaust the remaining pages so eligible friends are not silently omitted. Referrals remain invitation links and do not silently create a connection.

Feed begins with conditional compact context only: Active now when an accepted connection is recording, then up to three prioritized Upcoming cards, then Activity Feed. Invitations needing action come first, followed by joined or relevant activities inside 72 hours and then later activities. Upcoming disappears completely when empty, while See all owns the complete upcoming and past-event history. iOS refreshes connections and authorized live-share sessions when Social becomes selected or returns to the foreground, every 30 seconds while selected in the foreground, and on Feed pull-to-refresh. Automatic connection refresh retains the loaded page range. Active-now exposure analytics also run when polling first reveals a recording connection. Presence heartbeat/end failures emit safe operation and error diagnostics. Active presence remains share-safe: the connection response exposes only a boolean—never workout metrics, location, goal, timestamps, or session IDs—and only an existing authorized live-share session opens live Cheer; otherwise the avatar opens the connection profile. Permanent People, Circle, milestone, past-event, and joined-Group sections no longer sit above the feed.

Usernames are editable from Me and use 3–30 lowercase letters, numbers, underscores, or hyphens. The backend owns normalization, uniqueness, and reserved-name enforcement. A user may change their username once every 30 days, and the previous username remains reserved to that account for the same period to reduce impersonation risk. Relationships, posts, invitations, QR connection links, and routes continue to use stable user IDs rather than usernames. Username-change analytics record only the bounded fact that a change occurred, never either handle.

The signed-in runner's Me and Profile cards expose an owner-only QR action. That shortcut and Me's My invite entry open the same QR-first screen, whose permanent eight-character lowercase-alphanumeric code also supports copying and remote sharing. Connections' add menu still provides Scan QR code, Show my QR code, and Invite by link. The canonical QR and invitation URL is `https://plainstride.ai/invite/r/:code`; scanners and App Links also accept the compatible `/connect/:code` form. Opening a recognized link claims the referral when the signed-in member is eligible, opens the owner's Social profile, and lets the viewer explicitly Connect; opening alone never sends a connection request. Scanning from the explicit in-app connection scanner sends a normal pending request and also claims an eligible referral. Denied camera access provides a Settings recovery action, while unsupported devices receive an explicit unavailable state. The authenticated read-only lookup returns only the owner's existing Social identity and the viewer's relationship state; blocked and invalid links remain indistinguishable as not found. Connections never auto-accept. Self links, existing pending requests, accepted connections, blocks, invalid codes, and retryable network failures remain idempotent without exposing account IDs or personal codes in analytics.

People keeps discovery in its always-visible inline search field. Debounced matches appear in a floating autocomplete panel directly below the field instead of being appended to the relationship list. Submitting from the keyboard opens a dedicated Search people screen with full results and relationship actions; autocomplete and submitted-result states remain visually separate from Requests, Connections, Sent, and Blocked. The standalone Connections destination retains its QR/referral add menu for entry points outside the Social tab.

Background refresh failures leave cached Social content in place and use a transient localized toast rather than inserting raw HTTP status text into the page layout.

Circle is a dedicated destination. It shows pending invitations, meaningful creation content when empty, and compact Circle navigation with the account-owned primary first. Circle detail owns the optional Weekly Focus, member progress, preset private Cheers, existing activity-event planning flow, recent Circle moments, history, and management. Today consumes only the primary eligible Circle and keeps imminent joined activity events ahead of it in the existing one-opportunity slot. The full product and privacy rules remain canonical in `docs/your-circle.md`.

Notifications remain a dedicated top-toolbar action. A fixed Create/Add menu has stable meaning on every Social destination and routes to the supported Plan a run, Add person, Create Circle, and route-import flows. Groups and Routes are explicit tabs rather than overflow-menu destinations. Groups shows joined Groups before discovery and intentionally does not offer arbitrary Group creation. Routes reuses the community library and supported saved, bookmarked, import, publish, and activity-owned route flows.

The feature-row badges summarize trustworthy action/content state without replacing the chronological notification inbox. People shows unresolved incoming connection requests; Circle shows unresolved Circle invitations; Feed uses an account-scoped latest-viewed-post watermark and clears its dot only after the runner explicitly opens or refreshes Feed and the refresh succeeds. Opening the bell does not resolve those underlying states. Groups and Routes intentionally remain unbadged until their contracts expose reliable personally relevant update signals. Numeric badges cap visually at `9+`; badge analytics record only bounded destination, kind, source, and count buckets.

Compact Social rows use circular icon actions with 44-point tap targets for recognizable commands such as accept, decline, connect, invite, unblock, and send. Text remains on primary navigation, RSVP, membership, and other actions whose state or destination needs a label.

Feed activity cards are map-first and full-bleed: the square photo or route preview fills the screen width with no rounded frame, while the distance/time/pace strip overlays its lower edge. The preview uses a fixed square layout so photos and routes remain contained in the card; route framing fits the snapshot camera above the stats strip and draws the route using the snapshot’s unchanged coordinate projection, keeping the line aligned with the underlying roads and paths. Preview cache version 6 regenerates earlier misaligned images. Author, title, caption, and Cheer/comment actions keep readable horizontal insets. The feed preserves its scroll position when opening and returning from activity detail. Feed payloads include metadata for at most two photos plus the total count; opening a detail fetches all photo metadata and shows loading tiles for the remaining photos until they arrive. Feed and shared-detail recency use the activity's end time and compact relative labels, so both surfaces answer when the workout finished; profile history retains the absolute start date and time. When the end time is unavailable, clients derive it from start time plus duration, then fall back to start time or post creation time for legacy data. When one of the runner's account-backed recognitions belongs to their activity, its compact milestone pill appears directly on the map. The 44-point overflow target contains only delete or safety actions; repost is not part of the feed menu. Social responses select only share-safe activity summary, timing, and route fields rather than returning private reflection, guidance, or client snapshot data.

The home activity feed uses a stable opaque cursor ordered by activity start time and post ID. This keeps workouts imported after they occurred in their chronological position; the compact relative label communicates completion recency separately. It loads 12 newest visible posts across the runner and accepted connections, then automatically appends subsequent pages as the runner reaches the end. Pull-to-refresh resets to the newest page, while the cached accumulated feed remains useful offline. iOS background refreshes re-fetch the loaded range and publish it once, preserving older loaded cards while removing posts that are no longer visible. A feed revision prevents an older pagination response from appending to a refreshed feed.

iOS renders the feed in a retained SwiftUI `ScrollView` with a lazy stack, so header, post, and pagination rows use the same measured layout. Social keeps visited feature tabs mounted, preserving the feed's scroll position when opening and returning from activity detail, but does not build unvisited hidden tabs. Home loading does not restart merely because activity detail was popped. Route previews use a bounded cache of decoded 720-pixel images; route hashing, disk reads, and image preparation stay in the preview-cache actor.

Opening a feed activity reuses the same layered map-and-sheet detail shell as Me, following Strava's one-detail-screen model. Social keeps the common map, stats (including stored elevation gain and calorie total), route analysis, and Share action; adds a tappable author profile card and caption in the sheet; pins Cheer and comments at the bottom; and does not expose owner-only editing or unavailable private activity metadata. Calories come only from the activity owner's stored summary and are never recalculated using the viewer's private weight. Post payloads include the cheerers' share-safe profiles: the detail shows the first five cheerer avatars followed by the total count, and tapping the count opens the full list, where every row opens that runner's profile.

The production Social tab participates in the account-backed recognition layer. The server awards `Good Teammate` after support on three distinct friends' activity posts in a calendar week, `Relay Player` after joining a Group or activity event, and `Photo Finish` after sharing an activity with a photo. The client caches those awards for immediate/offline presentation, and a fresh Social recognition appears as a lightweight `Guide noticed this` card for three days. `Rival Edge` remains dormant until the deferred Rivals feature has a real backend-owned outcome rather than a manual claim button. Accepted connections can see only the small shareable subset of another runner's milestones on their profile.

The support loop is API-backed: each newly synced activity automatically creates one Connections-visible post. Social home repairs missing posts for older synced activities, while soft-deleted posts preserve the runner's opt-out and are not recreated. Later syncs do not duplicate posts. A runner can Cheer or remove a Cheer, open the full comment sheet, and add a comment. Post reads and mutations verify connection visibility on the server. Private reflections and guidance context are never included in Social responses.

Authenticated profile lookup returns the same basic identity exposed by People for existing unblocked runners, even without an accepted connection. It includes the current pending/accepted relationship (or null after disconnect), so profiles opened by ID can show Connect, Sent, or incoming actions. Shareable milestones remain restricted to self and accepted connections; blocked profiles in either direction and missing profiles return the same 404. This requires a backend deployment, with no schema change.

Profiles resolve the current relationship from the loaded connections list even when opened from feed or Group author data without relationship metadata. Android profiles, including QR profiles, keep a persistent `Sent` status for outgoing pending requests, matching the iOS connection-link profile; successful Connect no longer leaves the action area empty. This uses a localized Sent status and the existing `social_connection_requested` / `connection_qr_code_request_result` mutation analytics. Accepted connections expose visible Disconnect and Report actions on iOS and Android, including QR profiles. Disconnect requires confirmation; Report presents the shared reason choices and submits a private `user` report. Success/failure uses transient feedback. Profile actions emit `social_connection_removed` and `social_content_reported` with only a success/failure result, excluding person identifiers and report reasons.

Safety is server-owned. Runners can report posts or comments, block an author, review their block list, and unblock. iOS and Android require confirmation before reporting a post, blocking a person, removing a connection, or deleting a post; the post-deletion prompt alone offers a persistent `Don’t ask again` choice. Post reports use the shared harassment, hate speech, spam, sexual content, violence, privacy, and other reason set. A block removes any connection and is enforced in people search, connection creation, feed queries, and post mutations. Authors can delete their posts; comment authors and post owners can delete comments.

The in-app notification inbox covers connection requests and acceptance, Cheers, comments, targeted group-run invitations, and invitation acceptance. Notification rows route to their actionable context: connection events open Connections, Cheers and comments open the shared activity card with comment access, and run events open the run or invitation action. Opening the inbox marks current notifications read, while the bell remains badged for actionable incoming connection requests and run invitations until they are handled.

Groups are the user-facing product term. Discovery, membership, and group runs use `Group` in UI copy; the existing Prisma `Club` and `ClubMembership` names remain internal. Runners can discover and join/leave Groups, open a group-run detail, RSVP, invite a specific accepted connection, share a link, and accept targeted invitations from Notifications.

Together referral and group-run invitations are shared as a single plain-text message containing the canonical URL. Do not add a separate `URL` activity item: some messaging apps serialize that secondary clipboard representation as an extensionless Apple binary property-list attachment.

Open this when changing the Social tab, social graph concepts, feed cards, clubs, relays, challenges, or rivalry loops.

The end-to-end event flow was originally explored in `docs/prototypes/future-activities-e2e.html`. It remains an interaction reference, but the production concept is an activity event because the same object persists before, during, and after its scheduled time.

## Product Direction

Social is the app's network-effect surface. It should make activities feel shared, timely, and worth returning to even before a user starts recording.

Groups are the permanent relationship layer. `docs/run-groups.md` is canonical for the target product, privacy, data, analytics, migration, and implementation contract. It consolidates the current private Circle and community Group shapes while retaining a hard trust-policy boundary for workout visibility.

Core loops:

- `Squad`: friends' activities, live relays, cheers, comments, and route prompts.
- `Groups`: private shared motivation or community coordination around people, time, place, identity, and recurring activities across supported activity types.
- `Rivals`: lightweight weekly competition and segment ownership.
- `Activity visibility`: newly synced activities appear for Connections by default, with post deletion as the opt-out.

## Activity Events

The production activity-event loop follows `docs/prototypes/future-activities-e2e.html`:

`Plan -> Invite -> Discover -> Review -> Joined -> Record -> Reconcile`

- Social's Upcoming add action opens a two-step `Plan a run` / `Invite friends` flow.
- The MVP form stores a name, date/time, optional meetup label, optional exact meetup latitude/longitude, and optional pace/note. The optional meetup field uses native MapKit place autocomplete with a choose-on-map sheet, so the runner can pick a suggestion or center the map on a precise point; the resolved display label is persisted as `locationName` and the exact coordinate pair is persisted on `ActivityEvent` for invited participants to find the meeting spot. No third-party location provider is used.
- Every activity event is hybrid by default: participants may meet at the suggested location or join from anywhere.
- Creation, Upcoming cards, and activity detail label this explicitly as `Meet up or join from anywhere`; the person-and-radio-waves icon reinforces that both in-person and virtual participation are first-class, and meetup location remains optional.
- Creating an activity automatically joins its creator. Eligible connections and invitation recipients can RSVP while the event is scheduled or active, before its scheduled end; there is no approval or pending-RSVP state. Cancelled, reconciling, and completed events reject new RSVPs.
- When a connection joins or accepts a targeted invitation, they choose `in_person` or `virtual`; that attendance intent is stored independently from recorded results and never inferred from GPS.
- Connections-visible activities, direct invitations, joined activities, and joined-group activities appear in Upcoming with a share-safe source label. Both Upcoming and past-event lists from `GET /v1/social/home` (and its `/together` alias) require active membership for every Group-owned event, including events created by a connection or previously joined/invited events. Non-Group event visibility is unchanged; public Group discovery previews remain separate. Existing client Upcoming exposure/open and RSVP-result analytics consume this filtered list without adding identifiers or a new event. Deploy the backend to apply this rule to both iOS and Android; no schema change is required.
- A targeted invitation or shared `/invite/activity/:token` Universal Link joins the recipient after authentication.
- Targeted invitations create an in-app notification. APNs delivery is still deferred, so invitees see it in Plainstride's Notifications inbox rather than as an OS push notification.
- The creator's invite picker supports multi-select and marks friends who are already invited or already going so they cannot be selected twice.
- The creator sees pending targeted invitations on the planned activity detail and can delete an invitation before it is accepted; deleting it also removes the invitee's matching notification.
- Today presents one primary next activity. A joined activity event takes precedence over the planned recommendation while Quick Run remains available; after completing a workout, the recommendation remains available as the compact Up next affordance.
- Starting an event uses an event-specific session intent rather than a Quick Run or planned-workout intent. The setup and live session use the event title, while the saved personal activity stores the event ID. Offline sync later links the canonical server activity to that participant idempotently.
- When an event-linked recording finishes syncing, the server resolves that participant and immediately completes the event if every going participant is resolved. Social refreshes from the resulting server activity ID so the shared result and automatic feed post appear without requiring an app restart or manual refresh.
- Reconciliation distinguishes a linked recording from participation without a recording. Finishing and discarding an event recording resolves the participant as finished without saving personal activity data. It never infers physical attendance from GPS.
- Results use participation-neutral language and expose individual stats only where connection visibility permits. The results API includes up to two photo previews for each visible recorded activity; another person’s photos require a non-deleted public/connections post, matching media access. Deploy the backend change before expecting photo previews in iOS moment details.
- Event lifecycle is `scheduled -> active -> reconciling -> completed`, with `cancelled` as a terminal alternative. The server derives and persists transitions from `startsAt`, `endsAt`, participant outcomes, and a four-hour reconciliation window after the scheduled end. An event completes sooner when every going participant has resolved an outcome. Only scheduled and active events appear in Upcoming; reconciling and completed events appear under Past activities.
- Organizers can cancel standalone or Group activities before the scheduled start through the same activity-detail confirmation. `POST /social/activity-events/:id/cancel` enforces creator ownership and future scheduled status; retries are idempotent. Cancellation retains the event, participants, and personal recordings, removes the event from Upcoming/Today/Group Up next, and keeps a read-only Cancelled detail under Past activities.
- Cancellation sends `scope=this|following|series` as a URL query item, separate from the endpoint path. iOS uses the request helper's query items; putting `?scope=...` in its path encodes the question mark and produces a 404 before cancellation authorization runs. Existing cancellation-result and series-change analytics cover the outcome.
- Cancellation atomically invalidates pending targeted/shared invitations, removes their actionable inbox notifications, ends the event live map, and sends one `activityEventCancelled` in-app update per joined participant or pending invitee. Cancelled invitation recipients retain detail access. Cancellation has no undo; rescheduling requires a new event. No schema migration is needed. Deploy the backend before using the iOS control.
- The owner sees organizer and invitation controls but no redundant personal RSVP or Leave action. Participants see their RSVP and attendance mode. Everyone sees whether each participant plans to meet in person or join from anywhere.
- Every participant's recording remains an ordinary personal `Activity` with its own ID. `ActivityEventParticipant.recordedActivityId` links that record to the shared parent event. Personal history shows a subtle Shared activity marker; Social owns the cross-participant result view. A participant who did not record has no synthetic personal activity row.

The database uses durable `ActivityEvent`, `ActivityEventParticipant`, and `ActivityEventOption` models rather than time-relative or run-specific names. The event has an explicit duration (`startsAt` and `endsAt`). Creation offers an optional duration choice and uses one hour when it is left unset. Activity detail shows the duration, scheduled end, and exact results deadline. The MVP stores `activityType = running`, `activityPolicy = fixed`, and `participationMode = hybrid`; later open activities can set `activityType = null` and allow walking, trail running, cycling, strength, or other activity types without changing invitation, attendance, personal recording, or reconciliation ownership.

This schema replacement is intentionally destructive for pre-release data. Apply it with:

```sh
cd backend
npm run db:generate
npm run db:push -- --accept-data-loss
```

## Current iOS Shape

- `Domains/Social/SocialHomeView.swift` composes the production feature destinations and retains the existing feed, event, notification, Group, and Connections flows; `SocialFeatureTabBar.swift` owns the compact sticky feature selector and restrained badge rendering.
- `Domains/Social/TogetherStore.swift` and `TogetherContracts.swift` still retain their earlier internal names while owning API-backed Social home, connection, invitation, referral, and Cheer state; rename these after external behavior stabilizes rather than maintaining a second store. Together's offline cache is account-scoped and is cleared from memory and storage when authentication changes; exact meetup coordinates are never reused across accounts.
- `Features/Simplified/SimplifiedAppShell.swift` owns the `Social · Today · Me` tab shell and routes Today's social invitation into Social.

- `Social/ActivityFeedView.swift` owns the legacy local social hub UI.
- `Social/SocialModels.swift`, `Social/SocialSeed.swift`, and `Social/SocialStore.swift` retain its seeded models and interaction state behind the `OUTBOUND_ENABLE_SOCIAL` compilation condition.
- `Social/SocialRecognitionStore.swift` is no longer gated with that prototype. Production Social uses it as an account-scoped offline cache and presentation store for server-owned Social awards.
- The legacy prototype flag should remain unset; production Social is independent of it.
- The current implementation is local/seeded UI state. It does not call a backend yet.
- Squad feed cards use route previews, cheers, local comments, route prompts, report, and block controls.
- Clubs support local join/leave state. Challenges support local join state and progress cards.
- Relays can be locally composed from route, time window, and audience choices, then appear in Squad.
- Rivals show a weekly leaderboard and a local edge-claim action.
- Legacy Social assistant and seeded interaction copy remain gated behind `OUTBOUND_ENABLE_SOCIAL`; production recognition copy is always compiled because the production Social tab uses it.

The feature-flagged files above are a legacy prototype, not the production Social implementation. Port useful interaction patterns into `Domains/Social` and then delete the legacy module; do not connect its local store to the backend.

## App Review Readiness

Apple treats apps with user-generated content or social networking services as needing abuse controls. Before enabling `OUTBOUND_ENABLE_SOCIAL` for external beta or release, add:

- Objectionable-material filtering before posts, comments, cheers with text, photos, routes, or profiles are published.
- Report content/user flows with timely developer response ownership.
- Block user controls that affect feed, comments, clubs, relays, rivals, notifications, and search/discovery.
- Published in-app contact information and matching App Store metadata/privacy policy links.
- Privacy controls for activity visibility, route/photo sharing, and live presence.

## Backend Schema Rollout

This slice adds `SocialBlock`, `SocialReport`, `SocialNotification`, `GroupRunRSVP`, and account-owned `RecognitionAward` rows. Apply it to the intended environment before deploying the new API:

```sh
cd backend
npm run db:push -- --accept-data-loss
```

The deployment schema job described in `docs/backend-deploy.md` remains the production path.
Production schema rollout uses the Cloud Run database job documented in `docs/backend-deploy.md`. `Activity.updatedAt` has a database default so existing pre-publish activity rows can be upgraded without blocking the current Social tables. The current production schema was applied successfully on 2026-08-14; Social database errors now surface normally rather than being masked by missing-table fallbacks.

## Deferred

- Push notification delivery; the inbox is complete without APNs.
- Consolidated Group creation and administration are specified in `docs/run-groups.md` but not implemented.
- Public following, public feed ranking, direct messages, rivals, challenges, and relays. The existing Circle implementation is a migration input for the consolidated Group product.
- Automated moderation classification and an operator review console; reports are persisted but still require response ownership.

- The live map shows a separate row of at most five attendee pills below the activity panel, including attendees who have not joined location sharing. Pills reuse Social avatars and show first names, adding a last-name initial for duplicate first names across the roster. The location icon indicates active sharing; tapping focuses an available location or shows a temporary localized unavailable toast. The expanded activity panel retains the full attendee list. Both top controls and pills hide while the workout dashboard is expanded.

- Eligible attendees can explicitly join an event live map before, during, or after its scheduled time, including reconciling/completed events and attendees with saved outcomes. Event timing, recording state, RSVP, and result deadlines do not gate live-map consent; organizer cancellation, current membership, and block rules still apply. An explicit event-map join can renew an ended or expired event-linked live session, including one that expires during the join. Renewal clears every previous location and membership before opting in only the requester; other attendees must opt in again. Concurrent joins reuse one renewed session, and a delayed expiry cannot close the renewed session. Standalone expired invite-link sessions remain unavailable. `group_live_map_join` server events record aggregate join results, event phase, renewal, and rejection categories without user IDs or locations.

- Active recording recovery persists the activity-event launch context and existing live-map session ID in the session journal. Restart restores the event title, attendee panel, pills, and saved event attribution; it reconnects an existing active membership rather than joining a new session. Ended/left memberships are not resumed.


## Android Shared Connection State

- Social and accepted-connection pickers observe the account/locale-scoped Room `social.home/current` snapshot through `SocialRepository.observeHome`. Me no longer presents a connection roster.
- Full refresh, lightweight connection refresh, and connection pagination publish their roster/cursor to that same snapshot. ViewModels do not keep a separately refreshed roster. Repository writes are serialized, retain the loaded page range, and preserve unrelated cached feed/Group data and its expiry on roster-only updates.
- The app shell refreshes inbox and connections on foreground entry, every 30 seconds while resumed, and on foreground push receipt, regardless of the selected tab. Social additionally refreshes active-now state while visible.
- Regression coverage lives in `NavigationInteractionTest`: Social quick refresh → Me, push → bell and roster, missing push callback → foreground poll, and pagination retention across consumers.
- Verification (2026-10-31): 25 app interaction tests and 5 profile-control tests passed with `ANDROID_SERIAL=emulator-5556 ./android/test-navigation.sh`; debug assembly and release Kotlin compilation passed. Push tests exercise the foreground invalidation signal and missed-callback polling against local HTTP fixtures; live FCM delivery was not replayed.

### Today recording selection and location consent

- Today’s eligible group activity card has a **Join** checkbox in its compact footer. It selects the event for the next normal Today start, preserving the personal workout, goals, route, and test-mode configuration. Selection is account-scoped and does not change RSVP attendance intent. On iOS and Android, an eligible event with RSVP **Going** defaults Join on unless an explicit Join choice is already saved for that event. A different selected event and any unfinished recording are preserved.
- **Share location** is the compact Today footer switch; its accessibility label, event detail, and the live recording panel use **Share live location**. Today requires the event checkbox before enabling it. The first selected Join defaults location sharing on once per account/event, using the existing live-map join API and analytics; an explicit opt-out or later refresh never reapplies that default. A failed default join leaves sharing off and can be retried with the switch. Event-detail controls remain independent. Only the caller’s active/stale live-map membership determines their switch state.
- The footer keeps Join and Share location on one row when they fit and wraps for narrow widths or large text. It has no paired-with label or permanent explanation; the header alone opens event details, and the controls remain independent touch targets.
- Group Start during an active/paused unlinked recording attaches the event to that recording and persists the attribution for recovery. It preserves recorder identity and metrics; review/save cannot be reassigned, and an already-linked recording is not reassigned to a different event.
- Stopping location sharing changes only the caller’s membership. Retain the other attendees’ last known server snapshots rather than clearing the whole roster; icons describe location sharing, not recording/event linkage. In-flight location responses must not restore revoked consent.
- Finish stops publishing and hides the completed event’s Today controls immediately, including while other attendees continue. Account-scoped completion markers persist across review, discard, save, and relaunch. The event remains available in Social.
- Verification commands and limits are in `docs/build-test-device.md` and `docs/android-build.md`. A build alone does not establish two-device location delivery.

- Compact-footer verification (2026-11-01): iOS Simulator and Android debug builds passed. iPhone 17 Pro / iOS 27.0 visual review confirmed one-row English controls at normal text size and unclipped stacked controls at accessibility-medium and with longer Spanish labels. Android rendering and physical phones were not visually checked; no test suite was run for this layout-only change. Existing selection/sharing handlers, eligibility, accessibility identifiers, and analytics are retained.

- Cross-platform card style: Today group activity cards use the selected hero gradient and readable hero foreground, a 24-point/dp radius, platform-tuned compact padding (iOS 22 points; Android 18 dp horizontal / 12 dp vertical), a leading weekday/day, event title and local time/location, a trailing detail chevron, and a low-contrast divider above the existing compact footer. Android retains its group name and optional pace note. Native checkbox/switch mechanics and accessibility remain platform-appropriate.
- Style-parity verification (2026-11-01): Android `:app:assembleDebug` passed; installed the debug update with `adb install -r` on the connected SM-S901U1 and visually reviewed the actual Today event card against the supplied iPhone screenshot. Confirmed the date/time, retained group name, gradient, chevron, footer, and disabled sharing state render without clipping at the current phone text size. No test suite was run; other text sizes, themes, and locale rendering were not rechecked on hardware for this styling change. Selection, sharing, and navigation callbacks and analytics remain unchanged.

- Android compact-card follow-up (2026-11-01): redundant attendance icon is omitted from the Today card on both platforms; header/footer gaps are 4 dp and metadata gaps are 2 dp. Native 48 dp control touch targets and adaptive footer wrapping remain unchanged.
- Compact-card verification: Android debug build passed and the updated Today card was installed and visually reviewed on the S22 at its current text size. iOS uses the same summary with its attendance icon disabled only on Today; other summary consumers retain it. No test suite was run.

- Default-selection analytics use `group_activity_recording_selection_changed` with `entry_source=today_rsvp_default`; manual selection retains `today`. No event, account, or location identifiers are added.
- Default-behavior verification (2026-11-01): Android debug and iOS Simulator builds passed. Android update installed on the S22; existing Join/share-on state survived the update. No test suite was run. Fresh-RSVP initialization, opt-out/relaunch, and two-device location delivery were not replayed; iOS runtime behavior was not checked on a device.

## Explicit arrival check-in (iOS iteration 1)

- Going, in-person participants explicitly **Check in** on event details from 30 minutes before `startsAt` until `endsAt` (end exclusive). **Undo check-in** uses the same window. Remote participants have no control; cancelled, reconciling, and completed events reject changes.
- The roster shows **Arrived** and an arrived/going count. Recording, GPS, and live-map consent never imply arrival. Arrival does not resolve participant outcomes or complete an event.
- `POST /v1/social/activity-events/:id/arrival` accepts `{ "arrived": true | false }`, requiring current event eligibility and a going, in-person RSVP. Retrying preserves the original arrival timestamp. Leaving the RSVP or switching to remote clears arrival.
- The nullable `ActivityEventParticipant.arrivedAt` is independent of `startedAt`. Detail responses expose participant `arrivedAt` and `currentUserArrivedAt`. Android UI is unchanged.
- Before backend deployment, apply the additive schema change: `cd backend && npm run db:generate && npm run build && npm run db:push`. Production uses the schema job in `docs/backend-deploy.md`. No data reset is required. Deploy backend before shipping iOS.
- Backend compilation, the arm64 iOS Simulator build (result bundle: `/tmp/outbound-arrival-final.xcresult`, succeeded with zero errors), and the design-system guard passed. No test suite was run. End-to-end API/device behavior and light/dark, large-text, and narrow-screen visual checks were not performed; a build does not establish them.

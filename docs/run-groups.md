# Social Groups

Open this when designing or building Group creation, private motivation Groups, community activity Groups, membership, weekly themes, notices, scheduled and recurring activities, discovery, or moderation.

Status: implemented unified Group contract. The destructive pre-release cutover uses `SocialGroup` and the `Group*` relations below; rebuild local or deployed databases from the final Prisma schema before seeding.

## Product Decision

Consolidate Circle and Group into one user-facing **Group** product, one Social destination, one API family, and one persistence model.

- A private motivation Group carries forward Circle's weekly theme, optional commitments, workout contributions, and preset Cheers.
- A community activity Group carries forward Group discovery and membership, then adds notices, administration, and scheduled activities.
- `Create Group` guides the organizer through activity interests, access, and profile. Choosing running as the only activity in a community Group offers run-club next steps after creation. The server evaluates permissions from the saved Group and membership.
- Features are independent capabilities. A Group may enable a weekly theme, notices, or scheduled activities without being re-created.
- A server-owned trust policy remains a hard security boundary. It is not a marketing label and does not grant administrative authority.
- `Circle` stops being a destination, entity, API namespace, analytics namespace, and user-facing noun after migration.

This replaces the earlier recommendation to share a domain layer while keeping Circle and Group as separate products.

## Why Consolidate

- People should not have to decide whether the same relationships belong in a Circle or a Group before they can invite them.
- Both products already need the same container, membership, invitation, role, event, notification, management, analytics, and offline-cache machinery.
- Social currently spends two of five top-level destinations on overlapping collections of people.
- A single Group can grow in capability without forcing members to recreate relationships or learn a second noun.
- The meaningful distinction is not group size or formality. It is whether membership implies trusted workout sharing or community coordination among people who may be strangers.

The alternatives are weaker:

- Keeping two products preserves the safest existing data defaults but permanently duplicates navigation, creation, management, and language.
- Merging only the UI leaves two authorization and persistence systems behind one screen, making mutations, invitations, badges, and cache behavior harder to reason about.
- A `circle` versus `club` type enum merely moves the product split into the database and makes later capability changes a migration.

## Product Vocabulary

- **Group**: the only user-facing relationship container.
- **Private Group**: invite-only Group whose active members are accepted connections and may share detailed workout context.
- **Community Group**: unlisted or public Group that may contain strangers and never exposes ordinary member workout details.
- **Featured**: Plainstride has chosen to highlight the Group. This is editorial treatment only.
- **Verified organization**: Plainstride has reviewed an external identity claim. Verification never grants application permissions.
- **Owner**, **admin**, and **member**: the only authorization roles in the first version.

Do not use `official`, `formal`, `club`, or `Circle` as overloaded state. Editorial curation, organization verification, trust, discovery, and authorization are separate fields.

## Names And Identity

- Group display names are not globally unique. Common names such as `Morning Crew` are legitimate in different places and relationships.
- The immutable `SocialGroup.id`, never the name, is the database and API identity.
- Invitation and share links use distinct, revocable opaque tokens. Community share digests are domain-separated from direct invitation digests so older direct-admission handlers cannot resolve a share token. Legacy community `invite_only` policy retains its existing approval-required `request` presentation and admission when shared. `/invite/group/:token` is an admission invitation. `/invite/community/:token` is a preview and normal join path. Both resolve the stable Group ID. Community recipient preview/join APIs accept both root `/invite/community/:token/{preview,join}` and `/v1/invite/community/:token/{preview,join}` with the same bearer authentication; preview remains anonymously readable, while join requires authentication.
- Store a normalized, indexed name only for case- and compatibility-insensitive search; do not place a uniqueness constraint on it. Private Groups never enter search.
- Creation accepts an idempotency key so a retry cannot create an accidental duplicate. Name uniqueness is not used as retry protection.
- Lists and search disambiguate duplicate names with the Group image or member avatars, privacy badge, city when supplied, organizer or mutual-member context when authorized, and member count.
- Never append an artificial numeric suffix to the displayed name. If two results remain visually identical, their surrounding authorized context and stable destination still distinguish them.
- Renaming a Group does not change its ID, invitation links, memberships, events, or history.
- Public vanity URLs and SEO slugs are deferred. If added later, their uniqueness is a routing concern and never makes the display name unique.

## Safety Model

One entity does not mean one data-access policy. Every Group has a server-owned `trustPolicy`:

| Rule | `trusted_private` | `community` |
| --- | --- | --- |
| Visibility | Private only | Unlisted or public |
| Joining | Invitation only | Invitation, request, or open |
| Member eligibility | Accepted connections, block-free | Any eligible account, block-free |
| Ordinary workout detail | Visible to active members | Never returned |
| Member directory | Visible to active members | Names and member details are hidden from non-members; aggregate member count remains visible |
| Weekly theme and contributions | Allowed | Disabled |
| Directory discovery | Never | Optional |
| Notices and scheduled activities | Optional | Optional |
| Typical creation template | Stay motivated together | Organize activities |

Server invariants:

- `trusted_private` requires `visibility = private`, `joinPolicy = invite_only`, and accepted connections for every active membership.
- Community responses never select or serialize member activity title, timing, distance, route, heart rate, energy, plan, readiness, or health context.
- `GroupContribution`, personal commitments, and workout-based Cheers exist only for `trusted_private` Groups.
- Community momentum comes only from Group-owned activity events and aggregate RSVP/result state. It never scans or links members' unrelated activities.
- Roles authorize management. Trust policy, verification, featured status, and creation template never do.
- Blocks override discovery, membership, member lists, notices, events, and mutations in both directions.
- Trust-policy conversion is deferred. The MVP does not broaden a private Group into a community Group or expose its history to a new audience.

Use separate server projection functions for trusted-private and community detail. Do not fetch private workout fields and remove them after serialization.

## Capabilities

Capabilities describe what members can do and remain independent of the trust policy where safe.

| Capability | Purpose | Default: motivation template | Default: organize-activities template |
| --- | --- | --- | --- |
| Weekly theme | Shared intention and optional personal commitments for the current week | On | Off and unavailable for community trust |
| Workout contributions | Count qualifying saved activities and show trusted detail | On | Off and unavailable for community trust |
| Preset Cheers | Encourage a trusted member's contribution | On | Off |
| Notices | Owner/admin broadcast with no replies | Off | On |
| Scheduled activities | Group-owned single activities and weekly recurring series | On | On |

Capabilities can be enabled later only when the trust-policy invariants allow them. UI labels explain the job, not the implementation flag.

## Information Architecture

Social has four destinations after consolidation:

`Feed · People · Groups · Routes`

- Remove the separate Circle tab and sealed-huddle destination icon.
- Groups opens to `Your groups`, with pending invitations and join requests requiring the viewer's action first.
- A compact `Discover` section follows for public community Groups; search by name and city expands into a paginated directory.
- `Your groups` orders unresolved actions first, then recent Group activity; there is no primary Group concept.
- iOS and Android Group list cards show the enclosed private Group mark for trusted-private Groups and the people mark for community Groups.
- Cards use plain badges such as `Private`, `Featured`, or `Verified`; never infer authority from those badges.
- One Create/Add action says `Create Group` everywhere in Social.
- The Groups badge combines unresolved invitations, owner/admin join requests, and unread notices. It does not mirror the chronological notification inbox.

## Creation UX

`Create Group` opens a full-screen flow with centered progress, Back after the first step, and Close on the right. Close returns to the Social tab where setup started. Entered details, selected photos, and invitations prompt for confirmation before discard. Back retains the draft.

1. **Activity** collects optional activity interests once. They describe the Group and each Group can still schedule any supported activity.
2. **Who can join?** offers open admission, approval required, or a private Group for invited friends. Open and approval-required Groups also require a discovery choice of listed or unlisted. The private choice explains which workouts members can see inside the Group.
3. **Group details** asks for a name and offers an optional description, home city, and image for community Groups. Private Groups offer an optional name and require at least one accepted connection to invite. The server can generate a private Group name when the field is empty.

The compact footer uses Continue on the first two steps and Create on the last step. Missing required answers get specific feedback on tap. Create saves the Group on the final input screen. A failed save retains the draft and its creation key for retry.

### After creation

- Community Groups begin with notices and scheduling enabled. Offer Group sharing and optional activity planning. Running as the sole interest offers `Plan first run`, which opens the activity composer with running selected and weekly repetition available. Other selections offer `Plan an activity`.
- Private Groups use `trusted_private` and invitation-only admission. Weekly themes, contributions, Cheers, and scheduling are available. Show accepted members separately from pending invitees and offer the existing Group and weekly theme actions.
- Management shows the saved settings and capabilities. The server evaluates permissions from the saved Group and membership.

Each step uses a scrollable form where needed for large text and keyboard access. Transient API results use toast feedback.

### Community setup and share links

- `POST /v1/social/groups/setup` validates and saves visibility and join policy in the same transaction as Group creation and owner membership. A retry uses the original creation idempotency key. Existing callers continue using their existing creation contract.
- The Group owns its profile and access. A series owns its recurring schedule, meetup, route, and common run guidance. An occurrence owns its date-specific changes, RSVP, attendance, and recording attribution. Use the event note for pace and no-drop guidance during the pilot.
- Group detail `upcomingActivities` summaries include nullable `seriesId` and `seriesFamilyId` for authentic recurrence grouping. Family identity survives following-schedule edits; no title/date inference is valid. Fields are additive, need no migration, and do not change occurrence authorization or the existing 20-summary coverage limit.
- iOS Group detail shows the earliest eligible occurrence per recurring family in chronological Up Next order alongside separate one-offs. A started date remains until its scheduled end or a terminal/cancelled status. Missing identity retains the existing individual rows. Future dates opens a compact browsable native sheet of later loaded occurrences; every date keeps its own RSVP, attendance count, and existing exact detail destination.
- iOS Calendar opens from Up Next and shows the returned eligible occurrences from all series and one-offs, ordered and grouped by the viewer’s local start date. Each row keeps its own RSVP, attendance count, and exact occurrence detail. Ended and terminal occurrences are excluded. Groups with scheduled activities enabled can open an empty Calendar. The agenda observes the same Group summary as Up Next and has the same server coverage.
- iOS GroupStore applies confirmed date-specific RSVP/cancellation results immediately, then reconciles the scoped Group summary. Returning, resuming, and the next recurring end boundary refresh that Group while retaining useful cached content on failure. Per-Group request sequencing rejects superseded reads.
- A manager-issued community share link opens a limited preview with the group’s public-facing profile and an upcoming activity summary. The preview excludes exact meetup, route geometry, member identities, and personal workout data. A recipient must explicitly join or request membership. Admission applies the current policy, membership capacity, and block rules.
- A group invitation is the existing pre-approved manager invitation. Use the share link when posting where membership approval should apply.
- Rollout requires the additive `SocialGroup.imageStorageKey` and `GroupInviteLink.purpose` fields. Apply the [pinned schema job](backend-deploy.md) before serving the new backend and distributing clients that use setup. Existing Groups and invitation tokens require no reset.

## Group Detail UX

Every detail screen shares:

1. Name, privacy/verification badges, member count, and membership action.
2. About text and the next scheduled activity when present.
3. Enabled capability modules.
4. Members and management/reporting entry points.

Group settings and weekly themes use an explicit Save action. Group managers can edit the Group's base location alongside its name and group-week settings. Owners and admins control `Allow Members to plan activities`, which defaults on for new Groups. When enabled, active members can schedule activities in any Group with scheduled activities enabled; owners and admins can always plan. Keep editors open when saving fails or when unsaved changes remain; show a distinct next-week theme when it differs from the current week. Location analytics record only that the location changed, never the location text.
The Android weekly-theme editor mirrors iOS: grouped recommended and remaining curated themes, an optional custom title (50 characters) and note (120), Now/Next week timing, and a separate optional personal commitment with 2–5 presets and a 1–100 activity range. Only owners edit the shared theme; eligible members edit their own commitment. Save waits for both mutations, retains the draft on failure, and Back asks before discarding changes. Clearing a commitment deletes it rather than marking the week skipped. Curated titles and notes render in the viewer’s locale, including the distinct next-week preview.

Member-avatar rendering, profile actions, retained-picker navigation, and exact role exceptions follow [the shared Social contract](social.md#member-avatar-actions). The expanded directory and draft-owning invitation and creation pickers retain the source while browsing profiles through the same shared presentation owner.

Owners/admins can invite connections from the icon in the Members section header or expanded Members page when the Group has room. Members see the icon only while `memberInvitesAllowed` is enabled. Role changes, ownership transfer, removal, and pending invitation cancellation live in expanded Members; Group settings contains the policy switches and the membership-review queue. Archive requires confirmation. Past-week records remain stored but the non-interactive History list is hidden until it has useful details.

Trusted-private detail leads with:

1. Current weekly theme and the viewer's optional commitment.
2. Member progress, recent authorized workout context, and preset Cheer.
3. `Plan an activity` and upcoming activity events.
4. Recent supportive moments and settings. On iOS and Android, each recent moment opens details with its timestamp and available Cheer or weekly-theme context. Completed activity moments also load participant outcomes and authorized saved-activity distance/duration from the event results API, plus up to two photo previews per visible saved activity. Stats follow the existing self/accepted-connection permission boundary; other participants’ photos additionally require an explicitly shared, non-deleted post, matching media access.

Community detail leads with:

1. Pinned notice and unread notices.
2. Upcoming Group activities and RSVP state.
3. About, join policy, and member list with role and coarse presence only.
4. Owner/admin management or member report, mute, and leave controls.

Community detail has no general member activity feed. Completed Group activities may show participants and results only through the existing activity-event and connection-visibility rules.

## Today Boundary And Post-Activity

- Today never shows a Group container, weekly theme, Group progress, notice, or creation prompt.
- Today remains focused on what the person may do today: an active recording, a Group or direct activity event they are participating in, their own planned workout, and the existing quick-start affordance. A selected route does not suppress the eligible Today card. A going attendee can open `Run options` on a Group activity card to opt into its live map.
- A Group activity reaches Today only through the ordinary `ActivityEvent` contract after the viewer has joined or accepted the invitation. The card may show a share-safe `From <Group name>` source label.
- Group invitations awaiting a decision, notices, weekly themes, and general Group state remain in Social and Notification Center.
- A saved activity reconciles into every eligible trusted-private Group by activity start time. Community membership alone never links the activity.
- Post-activity copy may say `You moved <Group name> forward` when exactly one Group received a contribution. For several Groups, show one aggregate acknowledgement such as `Counted toward 3 private Groups` without choosing a primary Group or stacking celebration screens.

## Live Map During A Scheduled Activity

- An eligible member can opt into live location before recording. Attendance alone never shares location.
- When **Share live location** is the only run option, the scheduled detail shows the switch on its own. The privacy notice and permission checks still apply. **Start activity** begins recording immediately.
- Other eligible participants can opt in from the same scheduled activity. The event has one live session, so runners do not need to exchange a separate invite link.
- The backend checks current Group membership or direct-event eligibility on every location read and write. Peer coordinates require viewer and runner opt-in and are hidden between blocked accounts. Organizer Coach view can read opted-in runners subject to its own authorization and expiry. Stop sharing or finishing clears the runner’s point and peer location access. An eligible runner can opt in again while the event remains joinable.
- Unscheduled runs keep the existing invite-link flow.

## Membership And Administration

- Roles are `owner`, `admin`, and `member`.
- User-created Groups always have exactly one active owner. System-curated Groups use an explicit `managementMode = system` instead of a fake owner.
- Owners may edit settings, manage capabilities, approve requests, invite/remove members, promote/demote admins, transfer ownership, archive, and reactivate.
- Admins may manage members, notices, and activities but cannot transfer ownership or change trust policy. Only owners and admins can create, edit, or delete notices; original authors have no separate authorization from their current Group role.
- Members may invite accepted connections, leave, mute optional notifications, report the Group or content, and block another member.
- Owners cannot leave until they transfer ownership or archive the Group.
- New Groups use the server-configured member capacity, which defaults to `500` and can be adjusted with `GROUP_MEMBER_LIMIT` (valid range `2`–`5000`). The configured value is returned to clients and stored on each Group at creation.
- Removal, leaving, and blocking revoke future access immediately.
- Archiving preserves history but prevents new invitations, notices, and activities.
- Ownership recovery without the current owner is an operator action and is deferred until a secure recovery policy exists.

### Joining And Member Invitations

- Community Groups always allow self-joining. `joinPolicy = open` joins immediately; `request` requires owner/admin approval. Existing community `invite_only` rows are treated as `request` until the owner saves the new policy. Private Groups remain invitation-only. Unlisted Groups remain outside public discovery but can be reached through an invitation or valid link.
- Owners control two switches: `memberInvitesAllowed` (default on) governs whether members can send new invitations, and `Require approval to join` governs discovery joins and member invitations. Approval defaults off for new community Groups and on for private Groups. Owners/admins can always invite accepted connections; their direct invitations and invite links are pre-approved, although invitees must still accept. Existing invitations are not cancelled when member invitations are turned off.
- Community invitations from managers retain their block-free account eligibility; private invitations additionally require an accepted connection with the owner and inviter at sending, acceptance, and approval. A member invitation records `approvalRequired` when sent; changing the setting affects subsequent invitations and never silently approves an existing request.
- Invitations are delivered immediately. An invitee must first accept. If review is required, `GroupInvitation.status` becomes `awaiting_approval`, and a `GroupJoinRequest` references that invitation. No active membership, member directory, notices, private workouts, event participation, or live-map access is granted while waiting.
- The invitation preview and Groups invitation card show the waiting state and a withdrawal action. Unaccepted invitations expire after seven days; timely acceptance keeps a review request available until a decision, withdrawal, or revocation.
- Owners/admins see the oldest 50 requests, their requester and optional inviter, and the total pending count. Resolving requests reveals the next page. A member sees only their own sent invitations; managers see all pending invitations. A sender can cancel their own invitation before admission, including while approval is pending; managers can cancel any.
- Approval rechecks Group lifecycle, the inviter's active membership, block/connection eligibility, and capacity. Admission and review are idempotent; invitation acceptance, request approval, and open self-joins serialize capacity decisions and retry database serialization conflicts.
- Requests and decisions use the existing targeted inbox notifications. The Groups attention badge includes manager review requests; waiting invitees are not counted as requiring another acceptance.
- A known pending-membership response removes any cached joined-Group detail. Preview data remains separate from iOS membership caches. iOS uses Group cache v2; Android replaces its Social home, Group/event/invitation destination cache namespaces with current v2 data. Room schema and local recordings are unchanged; no cache migration or copying occurs.

## Notices And Attention

A notice is an owner/admin broadcast for schedule changes, meetup information, cancellations, or other concise updates.

- Notices have bounded optional title and body, one optional structured activity-event reference, pin state, publish/edit/delete timestamps, and no replies or attachments in the MVP.
- One `GroupNoticeRead(groupId, userId, lastSeenNoticeId)` watermark per active member drives unread state.
- Opening a community Group advances the viewer's watermark after the latest notices load. Active members, including owners and admins, can use `Mark notices read` while unread notices remain; the action is hidden after the watermark advances. Publishing a notice also advances the publisher's own watermark so their update is not marked unread for them.
- The member-only Groups list includes each Group's unread notice state so its card can show the unread badge and the Groups tab can aggregate it with other pending attention. Discovery results never expose member unread state.
- Do not create one `SocialNotification` row per member for informational notices.
- Optional notice push delivery queries eligible, unmuted device tokens directly and routes to Group detail; it does not create a durable inbox record.
- Join requests, invitation acceptance, ownership transfer, and targeted activity invitations remain per-recipient durable notifications because they require personal action or confirm a personal state change.
- Notice bodies never enter push payloads or analytics.

## Scheduled Activities

- `ActivityEvent.groupId` is the only Group source relation. Remove `sourceCircleId` and `clubId` during migration.
- Owner/admin may create Group-visible activities. Active members may also plan when `Allow Members to plan activities` is on; it defaults on for new Groups and applies to both trust policies. The backend checks active membership, Group lifecycle, scheduled-activity capability, and the owner-controlled setting.
- The event creator may edit their own scheduled event. An active Group owner or admin may cancel any future, unstarted Group activity. Cancellation uses the existing notification and recurring-series cleanup paths; it does not grant admins edit access to another member's event.
- iOS and Android show [scheduled attendance](social.md#scheduled-activity-attendance), meetup and participation details, eligible options and invitation actions. A single three-person preview covers visible app members, browser participants and verified email guests. The list expands and collapses in place. The preview never changes signup capacity or the server totals. Edit stays in the toolbar, eligible **Start activity** stays at the bottom and organizer cancellation remains separate.
- Successful Android cancellation closes the activity detail and immediately removes that occurrence from account-scoped Group and Social home snapshots. Mounted Group pages observe the shared snapshot and refresh their canonical activity list when a nested page returns or the app resumes, including all occurrences changed by a recurrence cancellation. Transient refresh failures keep the remaining cached Group content; a later return/resume retries. The client never guesses sibling occurrences from titles or dates. Cancellation failures retain the detail and show a temporary message with a safe operation/status diagnostic.
- A Group activity appears in every active member's Group detail without individual invitations. Members opt in from activity details with the existing attendance RSVP; the creator is going automatically.
- Android's Group `Plan an activity` opens a full-page form matching the iOS creation fields: activity name/type, future local date/time, optional duration (one-hour default), searchable meetup with map selection, plan/note, and virtual attendance enabled by default. Place selections carry coordinates; editing the location clears them. Creation closes only after success and refreshes the Group; failures retain the form and use transient feedback. Location analytics record selection source only.
- Both map pickers include place/address search and a center pin: pan or zoom beneath the pin to refine the meetup, then confirm the selected location. Search selections zoom to the resolved place. Android opens near an existing meetup or an available device location; location denial leaves search and manual map selection usable. In-flight location lookups must never overwrite a newer search or map selection. Search queries, place labels, and coordinates stay out of analytics and diagnostics.
- Each event uses a canonical activity type such as running, walking, hiking, cycling, swimming, or strength, or an explicit open/mixed policy. Group activity interests provide defaults but do not gate event types.
- Active Group members may see the scheduled meetup location before they RSVP. The browser signup keeps the meetup label private until signup and does not expose coordinates.
- Non-members may see a public activity summary as a reason to join but never participant identities or coordinates.
- RSVP, attendance intent, recording, and reconciliation remain governed by the existing activity-event contract.
- Never infer physical attendance from GPS.
- Weekly repetition supports selected ISO weekdays, every 1–4 weeks, and an optional inclusive local end date. No end date means ongoing repetition. Each occurrence is an ordinary `ActivityEvent` with its own RSVP, targeted invitations, live-map consent, recording links, cancellation, and results; only its creator is automatically going.
- A series stores an IANA time zone, local start date/time, weekdays, interval, duration, and end date. Weekly calculation follows the local calendar across DST. Repeated local times use the earlier instant; nonexistent local times advance by the gap. The explicitly selected first instant is retained, including a later repeated-hour choice.
- Creating a series materializes a 90-day window from today or its future start, whichever is later. Authorized Group/home reads extend it; no background scheduler is required. Dormant periods do not synthesize completed historical activities. Archived Groups, disabled scheduling, and departed organizers stop extension.
- Editing/cancelling offers `This activity`, `This and following activities`, and `Entire series`. Only unstarted occurrences change; completed/active history and recorded results remain. A one-occurrence edit keeps its slot and ID. Broader edits apply the editor's settings to affected future occurrences, preserve matching event IDs and RSVP/invitation state, and cancel removed dates through the normal cancellation cleanup/notification path. Previously cancelled dates stay cancelled.
- Future-rule edits create segments sharing a stable series family. Whole-series changes and future cancellation cover that family across prior edits. Unique family/date keys prevent duplicate or resurrected occurrences, including under retries. Turning repetition off keeps the selected event and cancels the other affected future occurrences.

### Android Planned Detail Verification — 2026-11-07

- Build-only: `cd android && ./gradlew :app:assembleDebug :app:compileReleaseKotlin --max-workers=2 --no-parallel --no-watch-fs` passed. File watching was disabled for the final build to avoid stale retained file snapshots. No test suite was run.
- Static review covered creator/member/admin action visibility, cancellation success/failure, duplicate-tap prevention, account-scoped cached and uncached Group entry, nested-page return, recurring-scope canonical refresh, and preserving remaining content after transient refresh failures. The design-system checker passed without exceptions; English, Spanish, and Simplified Chinese resource keys match.
- Device/runtime and visual verification were not performed. Cancellation delivery and return behavior, recurring-scope refresh failure/retry, location-sharing/recording interactions, light/dark themes, large text, narrow layouts, long translations, and TalkBack remain manual checks. The change reuses Material theme colors, typography, cards, and accessible button/switch labels; compilation does not establish visual parity.

## Technical Model

Use `SocialGroup` as the Prisma model name to avoid SQL and language ambiguity while the API and UI say Group.

### Core

- `SocialGroup`: owner, management mode, non-unique display name, normalized search name, description, city, activity interests, trust policy, visibility, join policy, lifecycle, featured state, organization verification state, capability flags, capacity snapshot, timestamps.
- `GroupMember`: group, user, role, status, notification preference, display snapshots, joined/removed timestamps.
- `GroupInvitation`: sender, recipient, status, expiry, and idempotency key.
- `GroupInviteLink`: revocable opaque token digest, creator, expiry, use policy, and timestamps. Store only the digest; return the raw token once when the link is created.
- `GroupJoinRequest`: requester, status, reviewer, decision timestamp, and idempotency key.
- `GroupNotice` and `GroupNoticeRead`.

### Motivation capabilities

- `GroupWeek`: interval, timezone, reset weekday, theme configuration, and history.
- `GroupCommitment`: one member's optional activity-count commitment for one week.
- `GroupContribution`: unique Group-week/activity relation, permitted only for trusted-private Groups.
- `GroupCheer`: preset sender/recipient encouragement scoped to a Group week.

### Coordination capabilities

- `ActivityEvent.groupId`: Group attribution and authorization source.
- `GroupActivitySeries`: weekly rule segments with a common family, local calendar/time zone, and bounded occurrence materialization. `ActivityEvent.seriesFamilyId + occurrenceDate` is the unique slot identity.

Do not add a generic JSON permissions field. Stable capabilities and policies must be typed, validated, and queryable.

## Authorization And Read Projections

Every Group route resolves, in order:

1. Authenticated viewer.
2. Group lifecycle and visibility.
3. block relationship in both directions where another member is involved.
4. membership status and role.
5. trust-policy invariant.
6. capability required by the operation.

Return one common Group envelope with a policy-specific detail payload:

- `trusted`: weekly theme, commitments, contributions, recent authorized activity, Cheers.
- `community`: notices, join state, scheduled activities, and coarse member data.

The community query must not select private activity or health columns. Mutation responses return canonical server state rather than asking clients to recreate policy decisions.

## API Direction

Authenticated, role-authorized, block-aware, idempotent where retried, and cursor-paginated where lists may grow:

- `GET /v1/social/groups?scope=mine|discover&query=&city=&cursor=`
- `POST /v1/social/groups` with a creation template and its tailored fields
- `GET /v1/social/groups/:id`
- `PATCH /v1/social/groups/:id`
- `POST /v1/social/groups/:id/archive` and `/reactivate`
- invitation list/send/cancel/accept/decline routes
- join-request create/cancel/approve/deny routes
- member remove/role/leave/ownership routes
- notice list/create/update/delete/read routes
- weekly-theme, commitment, and Cheer routes
- `POST /v1/social/activity-events` accepts `groupId`

The destructive cutover removes `/v1/circles`, legacy `/clubs`, `sourceCircleId`, and Circle-specific notification destinations. No compatibility adapters are retained.

## Client Direction

### iOS

- The iOS implementation uses one focused `GroupStore` and `GroupContracts` under `Domains/Social`; the old Circle store and contracts are deleted.
- Cancelled iOS Group list, invitation, and detail reads retain their saved state without publishing an unavailable toast or `group_operation_failed` analytics. Real HTTP, network, and decoding failures still report safe diagnostics and the existing failure feedback; access-denial responses still remove unavailable joined detail.
- Remove `.circle` from `SocialFeatureTab`; keep `.groups` as the only destination.
- Render detail modules from the server's policy-specific payload, not client guesses based on member count or badges.
- Weekly Theme, commitment, contribution, Cheer, post-activity, and account-scoped cache behavior use Group naming; Today contains no Group container card or primary-Group state.
- Split the current `SocialGroupsView` into Groups home, discovery, creation, detail, notices, members, and management screens.
- Clear old Circle and Group caches when authenticated account or schema version changes.
- Localize every visible string naturally in English, Simplified Chinese, and Spanish.
- Preserve Dynamic Type, VoiceOver labels, Reduce Motion, and 44-point targets.

### Android

- Consume the same policy-specific API contracts and capability rules.
- Android has no separate private-motivation destination; both templates use the unified Group navigation and server policy.
- Ship Group navigation, creation, privacy projections, analytics, and moderation behavior before calling Social parity complete.

## Analytics

Measure one coherent funnel:

`Groups exposed -> creation or discovery -> invitation/request -> active membership -> capability used -> following-week return`

Typed events cover:

- Groups destination and creation-template exposure;
- creation start/completion/failure;
- invitation and join-request outcomes;
- Group opened and membership activated;
- weekly theme, commitment, contribution, and Cheer use;
- notice published/read;
- Group activity created, RSVP'd, and reconciled;
- capability/settings changes;
- mute, leave, remove, block, report, archive, and ownership outcomes.

Allowed properties are bounded: entry source, template, trust policy, visibility, join policy, viewer role, enabled capability, coarse member-count bucket, outcome, and normalized failure category.

The guided flow emits `group_template_selected` when the organizer advances from **Who can join?** with `selection_type=run_club|activities|motivation`.

Never send Group IDs, user IDs beyond the existing analytics identity contract, names, invitation tokens, cities, exact counts, notice text, member identities, activity IDs or facts, locations, routes, health data, custom theme text, or notification copy.

Primary success measures are invitation/request conversion, second- and fourth-week active membership, repeated capability use, Group-activity participation, and saved-activity retention. Guardrails are mute, leave, block, report, creation abandonment, and qualitative confusion or pressure feedback.

## Moderation And Privacy

- Group names, descriptions, custom theme text, notices, profiles, and public activity summaries are user-generated content and inherit the filtering, reporting, blocking, deletion, contact, and response-ownership requirements in `docs/social.md`.
- A public profile shows no Group memberships by default.
- Unlisted Groups are absent from discovery and accessible only by valid invitation or share link.
- A block in either direction hides the participant from run previews, rosters and individual results, including responses after editing or cancelling a run. Scheduled attendance totals still count every active RSVP.
- Verification evidence, reports, and moderation notes are operator-only and never enter normal Group responses.
- Individual workout visibility remains governed by trust policy and connection/activity-post rules, not Group membership alone.

## Migration And Rollout

The project policy permits a destructive data reset. Prefer a clean cutover over a permanent compatibility layer.

The destructive cutover is implemented. `backend/prisma/schema.prisma` is the replacement schema; `cd backend && npm run db:rebuild` resets and reseeds a disposable database, while `docs/backend-deploy.md` documents the equivalent Cloud Run schema job. The deployed clients use the unified Group contracts, clear account-scoped legacy caches by using the new Group cache namespaces, and expose no compatibility routers or adapters.

Verification is build-only for this release: backend TypeScript, iOS phone and Watch targets, Android phone variants, and Wear OS variants. Organization verification operations and owner recovery remain deferred below. Weekly recurrence and membership review are implemented; focused UI and API verification is recorded in `docs/social-qa.md`.

### Recurrence And Membership Rollout

Deploy the backend schema and server before distributing either updated client. The schema adds the series table/relations, invitation approval flag/status, source-invitation relation on requests, and owner-controlled invitation policy. Existing Groups default to requiring review for newly sent member invitations; existing manager invitations remain pre-approved. No user-data reset is needed for this additive change:

The membership simplification adds `memberInvitesAllowed` with a default of `true`. Deploy the schema and server before the clients. Community Groups with a stored `invite_only` policy become request-to-join groups through the API; saving the new approval switch stores `request` or `open`. No database reset is required for this additive column.

```sh
cd backend
npm run db:generate
npm run build
npm run db:push
```

Use `npm run db:rebuild` only for an explicitly disposable local database. Mobile cache resets above are automatic; no Android Room migration is added.

## Acceptance Criteria

- Social presents one Groups destination and no Circle destination.
- A person can create either template without learning a second entity name.
- Motivation-template Groups preserve weekly themes, optional commitments, qualifying contributions, authorized workout context, preset Cheers, and post-activity acknowledgement without adding a Group container to Today.
- Organize-activities Groups start public and open-to-join, with notices, member administration, and Group-owned activity events across supported activity types. Owners can later choose unlisted visibility or a request-to-join policy.
- Duplicate display names work throughout creation, search, invitations, membership, event attribution, rename, and deep linking because stable IDs and opaque tokens provide identity.
- Public discovery returns only community Groups.
- No community response or aggregate links an ordinary member workout or exposes workout, route, health, plan, or companion data.
- Server validation rejects every invalid trust-policy, visibility, join-policy, and capability combination.
- Featured and verified states never change authorization.
- Notice unread state uses a member watermark; informational notice pushes do not create per-recipient durable inbox rows.
- Ownership transfer, leave, remove, mute, archive, report, and block work and return canonical state.
- All new user-facing strings are localized and all behavior changes use the bounded analytics contract.
- Backend, iOS, and Android build-only verification succeeds for the slices each implementation changes.

## Deferred

- Trust-policy conversion between private and community audiences.
- Group chat, direct messages, and notice comments.
- General member activity feeds for community Groups.
- Leaderboards, rankings, points, levels, and streak punishment.
- Capacity limits and waitlists for Group activities.
- Public web pages and SEO.
- Dues, sponsorships, treasury, or other money movement.
- Organization verification operations, waiver capture, affiliation lookup, and liability records.
- Automated moderation classification and a full operator console.
- Ownerless self-service recovery.

## Invitation Preview Before Joining

- Both iOS and Android open an invitation card or its inbox review action into the same preview: Group name, Private/Community badge, active member count, organizer, optional About text, inviter, and Accept/Decline actions.
- `GET /v1/social/groups/:id` returns `invitationPreview: true` and the viewer's `pendingInvitation` for an eligible non-member with a pending, unexpired direct invitation. Invitation entry points send `invitationId` as a query parameter so revoked public-Group invitations cannot fall through to ordinary public detail. An already-active member receives full detail.
- The preview has a separate explicit database selection. It never queries or returns the member directory, workouts, commitments, weekly progress, Cheers, history, notices, or scheduled activities. Sender eligibility and Group block checks still apply. Archived Groups cannot be previewed or joined through an invitation.
- Both clients show a loading state while validating access. Network failures offer Try again; expired, cancelled, blocked, disconnected, or otherwise inaccessible invitations show the localized unavailable state. Accept/Decline are disabled while responding. A failed decision gives transient feedback and revalidates access.
- Acceptance replaces the preview with full Group detail in place; declining returns to the previous screen. iOS holds previews separately from its membership/detail cache so previewing does not add a Group to the viewer's joined Groups.
- All preview copy is localized in English, Spanish, and Simplified Chinese. Both clients emit `feature_exposed` with `feature = group_invitation_preview`; decision events retain `group_invitation_accepted` / `group_invitation_declined` with `entry_source = group_invitation_preview` and only a coarse member-count bucket on acceptance. Failed decisions use `group_operation_failed` with the bounded source and `api_unavailable` category. No Group, invitation, person identifiers, names, descriptions, or invitation contents enter analytics.
- No schema migration or database rebuild is required. Deploy the backend change before distributing either updated client.

## Recording Participation And Attribution

- RSVP is planning intent. Eligible members can start a scheduled activity on its day or while active without an RSVP; direct events retain invitation/connection authorization. Public discovery alone grants no participation rights.
- `POST /v1/social/activity-events/:id/start` records idempotent actual participation using `ActivityEventParticipant.startedAt`. A non-RSVP starter has `status = participating`; existing RSVP intent remains unchanged.
- Starting never opts into location sharing. All event live maps and invite-link sessions use the shared participant strip and map pins on iOS and Android. Explicitly departed participants have no pin.
- Event rosters distinguish not started, recording, and finished. Results and companion attribution use actual starters, including finished recordings that were discarded. Events do not complete early before their scheduled end, preserving late starts.
- Offline starts and discarded-recording outcomes use an account-scoped durable client queues, retried on foreground and Social refresh. Offline saved-activity upload also reconciles authorized participation and its personal activity link. RSVP changes preserve recorded participation and results.
- iOS and Android feed and saved details show a Group activity indicator, authorized Group/event name, and sport-specific companion wording. Unknown/remote attendance uses neutral participation wording. Offline detail falls back to the local Group activity indicator. Attribution opens the shared event.
- Existing activity-start/save analytics count event-linked recordings as group activity even without location sharing. No names, event IDs, or coordinates are added to analytics.
- Schema rollout: from `backend/`, run `npm run db:generate`, `npm run build`, then `npm run db:push` before deploying the server. Existing events have no actual-start timestamp until a new start or saved upload reconciles them; no historical backfill is required.
- Android uses the same server capability, actual-start timestamp, expiring recording presence, attribution/privacy contract, and localized phrases as iOS. Missing capability in older cached responses falls back to known owner/RSVP authorization; explicit server denial wins.

## iOS non-owner leave (iteration 1)

- Group detail’s overflow menu offers **Leave group** to members and admins, with confirmation. Owners do not see it. Success returns to Groups with the existing toast and refreshes Social.
- The backend transaction rechecks the active non-owner membership, withdraws going RSVPs for group events that have not started, ends the caller’s event-linked live-map memberships, and clears their server location snapshots. Other participants and personal recordings remain intact.
- Existing `group_member_left` analytics retain only the participant-count bucket. Android UI is unchanged.

## Run Together Now

- New adhoc rooms persist the canonical title **Run together**, independent of the personal workout title supplied by older clients. Reusing an open room preserves its saved title; scheduled activity titles are unchanged.
- Today’s ad hoc setup starts with **Share location** unchecked. Select it and choose **Start now** to share when recording for that room. Opening setup, creating a room with sharing unchecked, or restoring a room keeps sharing off unless there is a current server-confirmed opt-in. Turning off sharing affects the caller’s map participation.
- On iOS, Today’s **Run together now** opens **Run together** setup with compact **Start now** and **Plan for later** actions below the group-run explanation. Opening/dismissing alone never creates a room. Start now ensures one open private `ActivityEvent(kind=adhoc)` per organizer and shows its reusable QR inline. The setup toolbar provides native Close, compact **Invite** (system sharing of the same link/message), and host **End** with the existing confirmation. Generic Run headings are omitted and their expandable roster is labeled Participants; named event titles remain visible. Coach view appears only for the exact creator of an open, unexpired event, independently of room management capabilities. Start now failures appear once in a wrapping setup toast, with Start now available for explicit retry. No form or extra QR tap is required. Direct setup applies the explicit Start now location choice; Start now never starts personal recording. The existing **Share live map with attendees** action explicitly opts in. The separate manual lobby retains its existing host sharing behavior. **Plan for later** opens the existing scheduled activity composer (Running by default); cancelling returns to setup without creating an adhoc event. Setup-choice analytics follow `product-analytics.md`. The QR uses `https://plainstride.ai/invite/activity/{token}`. Generic QR tokens support multiple authenticated scanners and stable redisplay; targeted invitations remain hash-only.
- Reopening retained context restores the same group and QR without restoring GPS consent; explicit Start now applies the checked location choice even when the server reuses its open group. Android mirrors the compact setup actions, native Close/Invite/End toolbar, Participants navigation, named-event titles, and location consent. Plan for later opens the scheduled composer; success opens the event detail with Invite actions, while Cancel returns to setup. Missing read-only invitation lookup offers explicit Retry; explicit Invite can prepare a missing link. End/Leave stay closed for that opening. Scheduled Stop sharing keeps the event and invitation open.
- Android membership recovery stores only the account-scoped event ID, reads authorized detail for joined members, and uses `GET /v1/social/activity-events/open-room` to recover an organizer's existing QR. It never issues an invitation or opts into location. Terminal event reads invalidate only that event's selection/metadata; transient failures retain recoverable state. Bearer invitation links are not persisted.
- Activity options **Join group run** opens a join-only paste/scan page on both platforms. Android reuses its camera/permission scanner and a shared activity-invitation parser; Review invite opens the same explicit consent as incoming links. Opening, cancelling or scanning does not create a group or accept membership. Today's Run together rail and open-group card retain the hosting/setup entry.
- On iOS, activity links, scans, and pasted invites open the run details page in invitation review after authenticated startup. The review is account-scoped. Changing accounts dismisses it and discards stale results. Duplicate deliveries preserve the current review, and another invitation can wait for dismissal. **Join** accepts the activity invitation and reveals joined controls on the same page. Sharing starts off for newly joined runners and requires a separate confirmation. An idle runner can use the joined ad hoc event for their next workout. An active recording keeps its existing event selection.
- `GET /v1/social/invitations/token/:token?review=true` returns a private, read-only preview. It includes the inviter, organizer when different, run title, sport, schedule, effective expiry and aggregate participant count. A Group city and planned workout options can provide additional context. A forwardable link provides only the count for the attendance section, even for existing members. A recipient-specific link can include the organizer’s note and meetup label, and up to three participant display names under `rosterPreview` when the recipient has roster access. Blocked and departed attendees are excluded from the count and names. The response omits full roster records, routes, and coordinates. The routing-only call still returns `kind`.
- `ActivityEvent` owns organizer, membership, invitations, closure and results. `LiveGroupSession` has one required unique event parent and owns only opt-in location, transport lifetime and lease. Host ownership comes from the event even if another attendee opens its map first. Transport expiry can renew on explicit opt-in only while the event is open. Scheduled timing/outcomes do not prevent the existing late map opt-in.
- Host **End group run** first presents a native confirmation explaining that the room and everyone’s location sharing end while personal workout recordings continue and each runner can finish and save independently. Android’s Safety room controls use the same confirmation and wording. Cancel leaves room, sharing and workout state intact. Confirming explicitly closes the event to joins, invites and map renewal without stopping personal recordings or preventing their result saves. Each runner finishes recording independently. Stop sharing/Leave affect only that attendee. End/Leave never automatically create or join another event on the open page. Room context and management remain available when the runner’s own sharing is off. Nearby discovery remains deferred.

### Adhoc event schema cutover

- `POST /v1/social/activity-events/adhoc` accepts `{title, activityType}` and ensures the organizer’s open private starts-now event, returning `createdForAdhocRequest` along with the event detail. `POST /v1/social/activity-events/:id/close` closes it. Existing event invitations, RSVP, participation and results are shared with scheduled events. The standalone `POST /v1/live/group-runs`, `/join` and transport `/:id/end` paths are removed; event-backed map opt-in/read/location/stop-sharing remain.
- Preserve the exact currently serving backend archive and runtime configuration before staging. Apply `backend/scripts/adhoc-events-expand.sql` with an explicit deployment database URL before promoting the candidate; it adds fields and relaxes obsolete required live columns while the old server remains compatible. Do not use `db:push`, seed or a database reset for production cutover.
- After promoting event-owned code and draining old traffic, apply `backend/scripts/adhoc-events-contract.sql`. Its only delete is parentless ephemeral `LiveGroupSession` rows (dependent transport participants cascade); it preserves event-backed sessions and all personal activities, plans, events and results. Both SQL phases are transactional and repeatable.
- Example operator command per phase: `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f backend/scripts/adhoc-events-expand.sql` (then the contract file after promotion). Supply credentials privately through the deployment job; never echo its URL. Rehearse both phases against a disposable local database first.
- Roll back to the preserved revision only before the contract phase and before event-owned transport rows exist, or prepare a reviewed reverse migration that repopulates obsolete required metadata and handles adhoc events. After contract, roll forward to corrected event-owned code; blindly restoring an old binary would reference removed columns. No production DDL belongs in a diagnostic job.

- The lobby retains the full server participant roster, including departed and finished runners. Map pins remain independently filtered through `visibleParticipants`; departure never creates a map pin.
- QR-domain correction revision `3fde39ae` passed the signed iOS build and installed on Bruce main (sequence `3196`); automatic launch was blocked by the locked phone. A synthetic retained legacy URL passed through the actual `PlainstrideLinks` helper and unchanged `QRCodeRenderer`, then Vision decoded `plainstride.ai` with the token unchanged. This Mac Catalyst verification used no simulator. Independent source QA found no issues and remains **Incomplete** because phone QR/share/Universal Link behavior, rendering, accessibility and multi-device flows were not exercised. No test suite ran. The corresponding backend group-invitation correction is deployed; Apple CDN/device app-handoff behavior remains unverified.

### iOS invitation link recovery

- Adhoc and scheduled invitations share the canonical `https://plainstride.ai/invite/activity/{token}` app link. Standalone live-group links and their AASA/landing authority are removed. This app-associated host is independent of `PUBLIC_WEB_BASE_URL`; unrelated safety follow and web URLs retain their own configuration.

- The backend serves the modern AASA `appIDs` array with `components` for app, connection, referral, activity-event invitation paths. Do not mix legacy `appID` with modern `components`. Associated-domain entitlements must match `WT54K7D7VH.plainstride.outbound`.
- Installed iOS apps open directly through the OS Universal Link handoff. Public invitation HTML never forces an App Store redirect: Safari’s Smart App Banner provides **OPEN** for an installed app or **VIEW** to get the app. Store buttons remain available on the fallback page. Responses use `Cache-Control: no-store` and `Vary: User-Agent`; formal Group preview/consume JSON APIs and referral click tracking are unchanged.
- Invitation HTML includes Safari’s Smart App Banner with App Store ID `6800191455` and the canonical invitation as `app-argument`. Its **OPEN** action recovers an installed app when a link reaches Safari instead of opening directly. Safari-specific instructions appear only for recognized mobile Apple Safari requests; Android, desktop and other browsers receive neutral invitation instructions. Plainstride has no registered invitation custom URL scheme; its Firebase authentication scheme is not an invitation fallback.
- Universal links normally open the installed app before requesting HTML. Safari same-domain navigation, embedded browsers, user preference and cached association data can still reach the website even with the app installed; the server cannot override that browser choice. Apple’s CDN and on-device association caches can delay an AASA correction, so deployment does not guarantee an immediate handoff fix. The browser cannot reliably detect installation, and an App Store install does not carry an invitation into the first launch; reopen the original invitation after installing.

## Organizer coach map API

`GET /v1/live/group-runs/activity-events/:eventId/coach-view` is a private, `no-store`, organizer-only snapshot. Every request revalidates event lifecycle, active group membership, archive state and blocks; unauthorized viewers receive `404`, authorized viewers of closed/cancelled/expired events receive `410`. Opening never starts a workout, opts into location sharing, creates a map session, or extends any lifetime.

Response: `{ activityEventId, title, sport, status, serverTime, accessExpiresAt, sessionId, route, participants }`. `sport` is nullable. `route` is currently null in the Coach response; attached event routes are exposed separately by authorized event detail. Dates are ISO-8601. The scheduled watch window ends at event `startsAt + 8h`, even if no runner starts; ad hoc access ends at `endsAt`. A future/open event with no map session returns `sessionId: null` and a waiting roster.

Each participant has `id` (event-participant ID, otherwise live-participant ID), `userId`, `displayName`, `sharingParticipationId` (`liveParticipant.id:joinedAt`), `locationState` (`sharing`, `off`, `finished`), `voiceState` (`available`, `unavailable`), `lastLocationAt`, `lastLocation` and `lastActivitySnapshot`. Location and voice eligibility are independent. Revoked, terminal or expired consent suppresses the location and activity snapshot on the next read. Fix age and accuracy remain factual. Missing updates alone do not end the recording.

The iOS and Android coach maps replace personal recording controls with a native bottom sheet: Group overview starts collapsed, expands to a full-height roster and voice controls, and keeps Fit group and an expand/collapse action visible. Collapsing exposes the existing external Back to workout/Close; there is no close button in the sheet. Minimize reduces it to a 64pt restore footer, releases the map reservation, and preserves the current camera, selected runner and voice draft; restoring returns to the overview. Collapsing restores map interaction; opening or closing Coach view never pauses or finishes the workout. Accessibility text sizes start expanded and can collapse to a taller map-interactive detent. Personal recording controls return only after Back to workout.

Foreground Coach reads coalesce at a five-second cadence on both platforms. Android standalone Coach is entered from setup or event detail; recording uses a full-screen overlay with the recorder and its voice owner retained. Continue coaching after saving replaces the completed-workout destination without another save. Entry checks the exact event creator, open lifetime and fresh Coach authorization, including again on tap. Group voice has separate Voice to group and eligible Reply to coach actions. Coach holds the first successful group feed for tap-to-play, independent of device clock; newly arriving messages autoplay when Voice is enabled. Leaving the in-workout Coach overlay restores normal recording playback through the same voice owner.

iOS and Android send GPS for the matching recording through authenticated `PATCH /v1/live/group-runs/:id/participants/me/location` on a five-second cadence. Each explicit join renews the required `sharingStartedAt` generation to match the returned `joinedAt`. Preserve fractional seconds. The server checks the generation, current consent, session, event and measured `recordedAt`. Delayed same-generation points are successful no-ops. Leave and Finish win over delayed writes. The server rejects measurements more than two minutes old or five seconds ahead. Group maps and Coach views receive coordinates through authenticated snapshots.

## Scheduled activity route attachments

- iOS event forms and joined-event Today route choices reuse the same compact Find/Create screen as Social and the solo dock. Find Use changes only the owning form/event draft; explicit authored Save is a separate private-library action. Social route Use opens standalone normal setup and temporarily excludes the selected event from that launch, preserving durable join/RSVP preferences and existing recordings. Today card/chip/Join and sharing eligibility derive the effective current-setup event from the same launch context as Start, so a solo Social launch offers Join even when an earlier durable choice remains. Explicit Join reenables event ownership in that same launch.

- The event and recurring series own an optional canonical route snapshot, including its original point order and `direction`. Create/update save the attachment atomically with the event; no library publication is required.
- `route` omitted on PATCH preserves the attachment; explicit `null` removes it. Changing the activity away from running clears it in the selected recurrence scope. Attachments require a scheduled run; linking a Group is optional. Ad hoc rooms and other sports remain ineligible.
- Exact route snapshots appear only in authorized event detail responses, under the same participant/invitation/Group membership access as the meetup coordinates. List and public discovery summaries omit route geometry.
- Schema setup for a development database: `cd backend && npm run db:generate && npm run db:push`. This adds nullable JSON fields to `ActivityEvent` and `GroupActivitySeries`; no data reset is needed. Production deployment is a separate operation.
- Focused contract check: `cd backend && npm run build && node scripts/check-activity-event-route.mjs`.
- iOS uses the same Plan Activity form and copy for standalone and Group-linked activities. Organizer create/edit reuses the Today Route picker with an event-owned draft. A selected meetup seeds both Generate and Nearby; absent a resolved meetup, the existing location fallback applies. Reopening an attachment restores its canonical geometry and direction. Choosing/removing/reversing a route stays local until the existing event Save; cancel leaves the event unchanged.
- Standalone creation retains its existing invitation step; Group creation retains membership authorization and Group-only recurrence. Android reuses the existing composer for Group creation and standalone/Group organizer editing, with no additional standalone creation entry.
- Both platforms keep the event picker independent of Today route selection and workout goals. Android organizer create/edit uses an isolated planner/library draft seeded from the meetup, saves only through the event Save, and reports route analytics only after a successful change. Participants see the saved route preview from authorized event detail; list responses never supply geometry.
- Isolated regression: `GroupImprovementsUITests/testScheduledGroupRouteDraftCancelDirectionAndRemoval` covers existing direction, picker Cancel, save, and explicit removal using a loopback HTTP fixture. It does not establish physical GPS, production persistence, or cross-device delivery.
- iOS shows Choose route directly for running activities opened from either Social or Group Plan an activity, or organizer Edit. Route authoring does not depend on a server capability or readiness request; existing Group access and event edit permissions still apply.

### Today route selection

- Checking Join reads the selected scheduled Group run's authorized event detail. With no chosen prepared/named route, a usable attached route is selected automatically. An existing choice remains selected. Today’s Route dock offers **Use group route** in its anchored popover when the event route differs in identity, canonical geometry or direction, alongside **Choose route**. Selected event geometry is labeled **Group route: [name]**. Removing it is deliberate: the empty route slot stays empty until the runner restores it from the same Route menu.
- The event selection is reversible: unchecking Join or switching events restores the exact prior solo route choice. Event choices and manual route edits made while joined do not overwrite account-local solo route preferences. Workout/goal edits and existing sharing controls retain their own ownership.
- Reads are fenced by account, selected event and request generation. Unjoining cancels pending work. Only Today with an eligible joined event and no existing route briefly waits before Start. A three-second deadline or failed read preserves the current route and enables normal fallback. Existing route choices never wait for an optional alternative, and non-Today launches do not wait.
- On iOS, the Route dock has no loading spinner and opens the selector directly while the optional read is pending or failed, or after a successful detail without usable geometry. Its choice popover is reserved for a distinct usable event route. Loading remains available in the control’s accessibility value. A successful route-less detail is empty coverage, never a failure.
- Failed iOS reads offer Retry with a failure explanation on the matching scheduled event card, including that card in the participation sheet. Retry revalidates the card’s event id, selected event and idle recording state. It reuses `activity_configuration_changed` with bounded `change_type=today_group_route|today_activity_route` and `selection_type=retry`; no event or route data is emitted.
- Android uses `TodayRouteSelectionStore` as the owner of account/event fencing, the three-second optional read, prior solo route restoration, explicit removal and retry eligibility. The Route dock menu exposes Use group route, Choose route and Retry, with loading/failure accessibility state. Personal workout targets remain independent.
- Android focused fixtures: `todayGroupRoutePreservesSoloAndRestoresAfterUnjoin`, `todayGroupRouteRetryAutoSelectsButManualRemovalStaysEmpty`, and `activityOptionsJoinGroupRunDoesNotCreateBeforeConsent`.
- iOS named focused checks: `TodayGroupRouteSelectionTests`, `GroupRecoveryUITests/testTodayGroupRouteAutoSelectAndUnjoinDuringFetch`, `GroupRecoveryUITests/testTodayGroupRouteExplicitChoiceRestoreAndRetry`, `GroupRecoveryUITests/testTodayRouteWithoutGeometryOpensSelectorDirectly`, `GroupRecoveryUITests/testTodayPendingAndFailedRouteOpenSelectorWithRetryOnEventCard`, and the existing `testTodayJoinAndIndependentLocationSharing`.

### Today activity context card

- Today reuses its scheduled activity card for scheduled runs with or without a linked social group and an open Run together room. The joined direct room takes visual priority without changing scheduled participation, route, goal, or recording state. Standalone setup retains its compact room chip.
- A scheduled event's local completion comes from a durably saved account activity with that event ID, not merely finishing recording. Review, failed saves and discard do not create local completion; legacy Finish-before-Save markers are ignored for scheduled events. Server outcomes still govern confirmed participation, and ad hoc room suppression is unchanged.
- The card shows a linked group only when present, attendee count and up to three available attendee avatars. Scheduled cards retain details, Join, location sharing and route controls. The direct-room card reopens the existing lobby; authorized Invite opens its QR/invitation surface without creating a room or opting into location sharing.
- Android retains planned-card coexistence and uses an independent minimize/restore action, with a safe visibility analytics event. The open-group card navigates back to setup and preserves separate Join and Share location choices.
- Bounded iOS synthetic check: `LaunchControlUITests/testTodayActivityCardThreeContexts` captures all three Today states and checks details/lobby navigation and unchanged Start availability.
- `LaunchControlUITests/testTodayStandaloneScheduledRunWithPausedPlan` uses network fixture responses for a later-today standalone event with a legacy local Finish marker and a paused personal plan; it checks visibility, details, an independent distance goal and return from Social.

## iOS invitation QR codes

- The existing Invite connections picker offers Show QR code for an active Group for owners/admins and for an upcoming scheduled Social activity created by the viewer. Future recurring occurrences retain a direct Show QR code action when the existing targeted picker is unavailable. The activity code targets that occurrence; personal training workouts are not invitation targets.
- QR presentation includes the Group/activity title, scheduled date/time when applicable, and explicit copy/share actions. Group activity codes remain limited to existing Group members under the server's current eligibility rules.
- Each QR presentation requests a link and keeps it for copy and share until the screen closes. The server issues a new Group link on each request and reuses eligible activity links. Existing expiry and revocation rules apply.
- New QR/copy/share links use the `/review` suffix to require explicit Join confirmation on iOS before membership or attendance changes. The receiver needs a version of the iOS app that supports these review links.

### Precise location notice (iOS and Android)

- Explicitly enabling an existing run’s live location from Today, activity detail, recording, or the lobby shows the shared “Share live location?” confirmation. Its **Do not show again** checkbox starts unchecked; only a valid explicit confirmation saves that preference for the signed-in account on this device. Cancel, outside dismissal, stale context and account changes do not save it. Later explicit On taps skip only the notice, preserving membership, event, permission and server-authorization checks. Cancel keeps sharing off; confirmation uses the existing opt-in. Stopping stays immediate, and restored consent does not prompt.
- Invitation review explains that location sharing is a choice after joining. The joined room’s separate sharing switch opens the same privacy notice before opt-in. New direct-host setup keeps sharing off initially and shows the notice beside its checkbox before Start now.
- iOS and Android fail closed when a successful HTTP response lacks the current location-authorization contract; a safe diagnostic and temporary failure feedback expose the rejected activation instead of silently leaving the switch off. Server rollout must include `locationAuthorizationVersion=1`.
- The compact confirmation explains that participants and the organizer can see location, pace and distance and sharing can stop at any time. The longer disclosure beside setup controls is unchanged. Exposure reuses `feature_exposed(feature=run_together_consent, result=opened)` without personal data.

## Unified activity invitations and weekly guest RSVPs

- Shareable activities use the canonical `Invitation` capability and HTTPS `/invite/activity/:token` (optional `/review` suffix). Occurrence invitations keep their existing targeted/generic expiry, Group admission, QR review and session contracts. Generic protected browser landings reveal no event, Group, sender, meetup or roster details; public standalone activities may show title, date and sport. Opening a link never accepts attendance or location sharing.
- **Share activity** reuses native invitation sharing. Eligible recurring runs additionally offer **This run** and **Weekly series**. Only confirming weekly sharing enables weekly guest RSVPs. Captains see authorized names for the selected occurrence in one expandable list. App, browser and verified email guests share the same attendance totals. Guest identity remains separate from native User, Group membership and recording state.
- `Invitation.seriesFamilyId` is the explicit series scope; these non-targeted reusable invitations have a hashed token and organizer-only retained `shareToken`, and remain valid until revoked. `WeeklyRunLink` is removed from the unapplied pilot migration. Active occurrence invitation rows/tokens are unchanged. Re-enabling a revoked series issues a fresh capability; old links stay revoked.
- Guest-eligible Groups are active community Groups with public/unlisted visibility, open joining and scheduled activities enabled; the creator must remain an active member. Private and approval-only Groups fail closed. Native weekly review additionally requires active Group membership and existing block checks. It resolves the canonical timezone/DST/exception-aware recurrence family to one occurrence, returns `scope=series`, and accepts only the reviewed event ID and start instant. Admission rechecks invitation status, membership, creator and Group policy under the Group lock.
- Eligible series and occurrence invitations open the [browser run board](wechat-rsvp.md#browser-run-board). Guests can sign up without installing the app or joining the Group. The explicit native browser handoff uses `/runs/:token` outside app association paths. Weekly email signups remain available at `/runs/:token?email=1`. Verification and management pages stay under `/runs`.
- Email verification forms bind the event ID and exact start instant. Request/confirmation recheck eligibility under the Group row lock. Reschedule, cancellation, closure, expiry and revocation cannot silently register a different date. Verification email GETs are read-only; confirmation and withdrawal require explicit POSTs. Retries never resurrect a withdrawn RSVP. Confirmed guests retain withdrawal after public-link revocation or a later Group privacy change; meetup disclosure fails closed when eligibility changes.
- Guest verification tokens are hashed; guest names/emails stay in private attempt/attendance storage. For verified email guests, captains receive only count and names for the selected date, never emails or verification tokens. Names are escaped in HTML. The provider request has durable per-email cooldown/limits and bounded IP rate limits; ambiguous delivery failures retain cooldown. Expired attempts are removed opportunistically and old attendance has 30-day retention.
- API: `POST /v1/social/activity-events/:id/invitations` accepts optional `scope=occurrence|series`; targeted recipients cannot use series scope. Authenticated event detail adds nullable `weeklyGuests: { invitationURL, seriesEligible, guestCount, guests: [{ id, name }] }`; existing `POST`/`DELETE .../:id/guest-link` explicitly enable/revoke guest access using that same Invitation. Series token acceptance requires `eventId` and `startsAt`; occurrence acceptance preserves its existing optional body contract.
- Analytics and diagnostics never contain guest identity, email, dates, URL/token, Group/event identifiers, meetup or route content. See `docs/product-analytics.md`.

### Rollout and focused verification

- The browser run board uses the additive weekly guest migration at `backend/prisma/migrations/20261215050000_weekly_run_guests/migration.sql`: it adds `Invitation.seriesFamilyId` and its lookup index plus the two guest tables and event/guest foreign keys. It preserves existing Invitation rows. Apply the [run board migration](wechat-rsvp.md#browser-run-board) after it.
- Generate/build with `cd backend && npm run db:generate && npm run build`. Configure `RESEND_API_KEY`, verified `GUEST_RSVP_EMAIL_FROM` (or `FEEDBACK_EMAIL_FROM`) for private email links. App links use `https://plainstride.ai` and browser signup and verification links use `https://run.plainstride.ai`.
- Focused synthetic regressions: `cd backend && node scripts/test-weekly-run-guests.mjs && node scripts/test-activity-invitation-review.mjs`. These use isolated embedded PostgreSQL and intercepted email only. If install scripts were disabled on Apple Silicon, first run `npm rebuild @embedded-postgres/darwin-arm64` to hydrate PostgreSQL library symlinks. Native/browser runtime evidence and device installation are reported separately from build/source verification.

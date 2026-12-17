# Social Groups — Implementation Record

Read `docs/run-groups.md` for the canonical product and technical contract. This record describes the completed destructive consolidation and is not a second source of product rules.

## Decision

- Consolidate Circle and Group into one user-facing **Group** product, one Social destination, one API family, and one persistence model.
- Preserve two server-enforced trust policies: `trusted_private` may share detailed workout context among accepted connections; `community` may include strangers and never exposes ordinary member workout data.
- Creation offers two editable templates: `Stay motivated together` and `Organize activities`. Templates choose safe defaults but do not authorize actions or become permanent entity types.
- Weekly Theme, workout contributions, preset Cheers, notices, and scheduled activities are capabilities on a Group.
- The product is activity-generic; running, walking, hiking, cycling, swimming, strength, and open/mixed activities use the same Group event model.
- Today never shows a Group container. Only an activity event the viewer is participating in may surface there alongside their own planned workout and existing recording/start affordances.
- Display names are non-unique. Stable IDs identify Groups, and revocable opaque tokens identify invitation links.
- Remove Circle as a destination and noun during the destructive cutover; do not maintain Circle and Club compatibility layers unless explicitly requested.

## Why

- The two current products duplicate container, membership, invitation, event, notification, management, analytics, and cache behavior.
- Social currently exposes separate Circle and Groups destinations for overlapping collections of people.
- A UI-only merge would hide two authorization systems behind one screen and make the product harder to maintain.
- A completely uniform access policy would be unsafe. The trust-policy boundary keeps private workout sharing out of community queries by construction.

## Implemented State

- One `SocialGroup` persistence model, typed membership/invitation/request/link/notice/motivation relations, and `ActivityEvent.groupId` are the only Group storage contract.
- `/v1/social/groups` owns mine/discovery/detail, creation templates, membership, administration, notices, motivation capabilities, activity attribution, and opaque invite links. `/v1/groups`, `/clubs`, and legacy adapters are removed.
- Trusted-private and community reads are separate projections. Community responses never select member workout fields.
- iOS and Android use Group stores/repositories, Group notification destinations, account-scoped offline state, and localized Group terminology.
- Rebuilds are intentionally destructive before release; legacy rows, caches, and seed identities are not migrated.

## Rebuild / Verification

1. Run `cd backend && npm run db:rebuild` locally, or run the documented Cloud Run schema job against a disposable database.
2. Run the seed command after the rebuild to create system-managed public Groups.
3. Run backend, iOS, Android phone, and Wear build-only verification; do not run the test suite unless explicitly requested.

The implementation keeps private and community projections separate. Community queries do not select member workout fields, and community membership never attaches unrelated personal activity. This file is retained as an implementation record; `docs/run-groups.md` remains the only product contract.

## Organizer setup task brief

- Outcome — A captain creates a run club through the shared Group model, chooses discovery and approval before saving, and can schedule and share the first run. The generic community setup uses the same profile and policy controls. The private accountability flow keeps its existing trust policy.
- UX sketch — Create Group → Create a run club or Organize activities → Group profile and access → Plan first run or Share Group. The run preset opens the existing running composer with weekly repetition offered. Recipients see a limited Group and next-event preview, then explicitly join or request membership.
- Ownership — Backend validates create-time access, owns share-link scope and existing membership admission, and returns a limited preview. iOS and Android use the same contract. The Group owns profile data, and the series and event own run details. Keep pre-approved invitations distinct from share links.
- Verification — Target policy persistence, open and approval-required joins, limited previews, repeat defaults, and preserved private setup. Compile both clients, inspect an isolated UI path, and coordinate independent UX review and device installation.

## Guided Group creation task brief

- Start from one Create Group action. Ask whether the group organizes activities or supports trusted friends. Use the existing Group choice styles and the readable pinned Create button.
- Organizer sketch — Purpose → Activities → Group details → Who can find and join → Created. Running as the sole activity leads to Plan first run. The other selections lead to Plan an activity. Keep the existing composer and sharing actions.
- Trusted group sketch — Purpose → Group details → Invite people → Created. Preserve invite-only privacy, the optional name, and the accepted-connection requirement.
- Keep the draft across Back and failed saves. Keep optional organizer photos, invitation selections, and retry keys scoped to their purpose. Save only on Create using the existing API. Verify the running, mixed-activity, and trusted paths, with a focused look at draft recovery and the in-form Back control.

## Full-screen Group setup brief

- Social opens one full-screen setup and restores its selected tab on close. The top row shows Back when available, centered progress, and Close on the right. Use the native shared icon buttons and a compact, centered filled footer action.
- Sketch: `‹   2 of 3   ×` above `Who can join?`; `Continue` below. Activity → Who can join → Group details. The last footer says Create. Activity is optional. Community access asks how to join and whether the Group is listed. The private choice explains workout sharing, and its details require an accepted connection.
- Back keeps the draft. Close works on all steps and confirms discard after entering details, selecting a photo, or picking invitees. A required answer gets specific feedback when the user taps the footer. Keep the existing creation APIs, purpose-specific retry keys, and post-create actions.
- Verify the Social return path, compact controls, validation, clean and edited dismissals, Running setup, private invites, and save retry with focused fixtures and independent review.

## Key Pointers

- `docs/run-groups.md` — canonical consolidated product, UX, privacy, data, API, client, analytics, rollout, and acceptance contract.
- `docs/your-circle.md` — archived pre-consolidation behavior reference; not a runtime or product contract.
- `docs/social.md` — current Social and activity-event behavior plus App Review obligations.
- `docs/notifications.md` — durable notification and routing contract.
- `docs/product-analytics.md` — typed provider-neutral analytics rules.
- `docs/backend-deploy.md` — deployed schema job for the destructive cutover.

## Shared Plan Activity route support — task brief

- Outcome: reuse the existing Plan Activity form and event-owned route picker for scheduled runs with or without a linked Group. Group linkage remains optional context; keep Group authorization, recurrence capability, and standalone invitations unchanged.
- Owners: shared iOS/Android composers and existing Social event API; canonical route snapshot persists atomically with event Save. Picker cancel and composer dismissal retain prior persisted state and Today preferences.
- UX reference: existing Group Plan an activity form → Choose route → preview/reverse/remove → Save; standalone uses the same fields/copy and route controls, with its existing invitation step.
- Verification: focused route eligibility/serialization/privacy regressions, backend compile, affected mobile compile, isolated named composer route UI checks when available. Independent deep UX review and connected-phone installation coordinated by the root agent.

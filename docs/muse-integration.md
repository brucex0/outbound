# Plainstride assistant integration, starting with Muse

Design proposal. The contracts below belong to Plainstride. Muse’s tool transport, account linking, rendering, and app handoff capabilities still need confirmation.

## Ownership

| Surface | Existing Plainstride contract | Proposed integration |
| --- | --- | --- |
| Identity and actions | Plainstride owns account identity. The first-party companion already validates typed candidates before executing permitted actions. | Add a small integration adapter with separate grants and a fixed list of tools. Translate Muse requests at this boundary if Muse supports an authorized tool transport. Reuse the backend services, with the adapter’s stricter permissions, inside the existing Hono service. |
| Workouts and analytics | The activity repository owns local save and sync. Backend statistics own canonical account periods, metrics, and revisions. Direct Garmin records and their derived data have a separate AI policy. | Return a narrow projection of the caller’s consented, eligible synced activity. Apply eligibility before selecting rows or computing aggregates. |
| Routes | Find resolves catalog access and race revisions. Generate validates supported sports, start, required waypoints, geometry, and distance. Private local routes remain in the mobile library. | Return catalog or generated candidate summaries and short-lived references. Resolve the selected route again for native review. |
| Recording | iOS and Android own setup, permission checks, countdown, live session, recovery, review, and durable local save. Sync and exact workout completion already have canonical identities. | Open native setup with a draft. Start, pause, finish, save, and share remain explicit native actions. |

Existing contracts are documented in [Backend architecture](backend-architecture.md), [Activity repositories](activity-repository.md), [Account statistics](account-statistics.md), [Find routes API](route-finder-api.md), [Route planning](route-planning.md), and [Activity launch](activity-launch-live-ux.md).

## Proposed tools

The examples define a versioned logical schema. One authenticated integration entry point can dispatch these operations inside Plainstride. A Muse adapter would translate tool requests and supply text responses and HTTPS links. A richer renderer could use the same summary data if Muse supports one.

```ts
type Coordinate = { latitude: number; longitude: number };
type OutdoorSport = "running" | "walking" | "hiking";
type RecordingGoal =
  | { kind: "free" }
  | { kind: "distance"; distanceM: number }
  | { kind: "time"; durationS: number };

type ToolV1 =
  | { op: "list_workouts"; limit?: number; cursor?: string }
  | { op: "summarize_running"; period: "this_week" | "last_week" }
  | { op: "find_routes"; query: string; sport: OutdoorSport }
  | { op: "generate_loop"; sport: OutdoorSport; start: Coordinate;
      targetDistanceM: number; requestKey: string }
  | { op: "prepare_recording"; sport: OutdoorSport; routeRef?: string;
      goal?: RecordingGoal; requestKey: string };
```

Each request carries `version: 1` and one typed operation. Distances are meters and durations seconds. The adapter validates the full shape, rejects unknown operations and fields, and caps list pages at 20.

| Tool | Required grant | Result |
| --- | --- | --- |
| `list_workouts` | `workouts:read` | `{workouts: [{sport, localDate, distanceM, durationS}], nextCursor, coverage}`. Missing metrics are null. The cursor binds the account, grant generation and request filters. |
| `summarize_running` | `workouts:read` | `{periodStart, periodEndExclusive, timeZone, asOf, runCount, distanceM, durationS, coverage}`. Use the account’s Monday week and the canonical activity totals for the eligible subset. Count each saved run once within that period through `asOf`. |
| `find_routes` | `routes:plan` | Up to three public catalog candidates, each with `{routeRef, name, sport, distanceM, elevationGainM, source, sourceUrl, attribution, access, hasGeometry}`. Keep official source links for link-only race courses. Race-day access and current publication remain separate from geometry availability. |
| `generate_loop` | `routes:plan` | Up to three candidates in the same shape and an outcome of `complete`, `partial`, or `no_match`. Require a user-selected start for the request. Use existing planner validation and the ±10% distance tolerance. The pilot generates loops without waypoints. |
| `prepare_recording` | `recording:prepare` plus `routes:plan` when a route is supplied | `{action: {type: "open_recording_setup", url, expiresAt}}`. The server validates the optional route reference and transfers a draft for review. A route’s actual distance stays separate from the workout goal. |

Label workout coverage `plainstride_recorded_synced`. A complete empty eligible set returns zero. Unavailable reads return an error, and local unsynced recordings are outside the period totals. Pilot workout data requires verified first-party recording provenance. Apply that filter to source rows and derived facts before aggregation or pagination. Exclude deleted records, GPS tracks, workout routes, sensor samples, health fields, notes, photos, and social data. Apply the same data policy to free-text summaries and any future cache.

## Connect and authorize

**Implementation gate:** the current backend architecture still records that authenticated identity is not enforced consistently and some routes trust client-supplied IDs. Do not expose personal integration tools until verified access-token subjects map to the account server-side and each integration call is authorized against that identity. The design below is a target contract, not a description of current auth behavior.

- The user signs in on a Plainstride-owned screen and grants the listed permissions individually. Use registered OAuth authorization-code flow with PKCE and a fixed redirect if Muse can support it. Bind the authorization transaction to the intended client and enforce state, expiry, and single use. A grant has its own client, subject, audience, scopes, expiry, and revocation generation. The adapter receives an integration credential restricted to the tool surface. Native sessions keep their existing first-party credentials.
- Derive the account from the verified grant. Check scope, rollout, source eligibility, and resource ownership on the server for every tool call. Treat tool arguments and catalog text as untrusted data. Restrict outbound calls to existing service adapters and allowlisted navigation actions. Public catalog selection applies the visibility restriction before pagination.
- Explain which data goes to Muse and for what purpose before enabling personal reads or location-assisted planning. Confirm Muse’s retention, deletion, and model-training terms before sending real account data. Only use a user-selected start for generation, preferably a public landmark. If Muse cannot collect or confirm that start, let Plainstride’s native finder collect it. Disconnect invalidates credentials, unresolved drafts and references, and blocks stale responses. Account deletion clears Plainstride’s integration state. Muse-side deletion and retention need platform verification.

## Native recording handoff

1. The proposed verified iOS Universal Link and Android App Link carry only an opaque, expiring draft reference, for example `https://plainstride.ai/recording-setup/<draftRef>`. The generic web fallback offers installation or reopening. Suppress referrers, caching, and path-level logging for these links and draft reads. Existing Plainstride links establish an association pattern. Verify the proposed path, installed and absent app states, and Muse’s in-app browser behavior.
2. Opening the link makes no product-state change. A first-party authenticated resolve request returns `{sport, goal?, route?, expiresAt}` after the server checks the signed-in account, live grant generation, expiry, supported sport, and current access to the route. Generated drafts reference the exact accepted geometry and attribution in a private expiring store. Public routes must still be usable at resolution, including the exact offered race revision. Link-only, withdrawn, and race-day-only courses are excluded from recording handoff.
3. Pass the draft to the existing setup and route owners (`ActivityFlowStore` on iOS, the Today setup and `TodayRouteSelectionStore` on Android). Start flows through the existing `ActivityLaunchCoordinator` and `RecordingViewModel` respectively. If a workout is active or unfinished, return to it. Cancel, account switch, or a stale response leaves the previous setup intact. Applying the draft changes only the fields the user reviews and accepts. Native Start runs the existing permissions, location and countdown flow.
4. An unresolved link needs connectivity. Once a route has been accepted into native setup, existing native launch, session journal, local save, recovery, and sync rules apply. Planned workout receipt creation and completion stay in the existing planning flow. Muse can read an eligible result after normal sync via a later request.

## Retries and pilot

- Return bounded errors such as `invalid_input`, `link_required`, `scope_required`, `not_available`, `handoff_expired`, `request_conflict`, `rate_limited`, and `temporarily_unavailable`. A completed read or route search can return an empty result. Respect provider budgets and propagate cancellation where possible. A short Muse tool deadline can fall back to native planning. Discard late responses after cancellation or a grant change.
- Scope `requestKey` to the account, client, grant generation, and operation. Reserve it with a bounded lease across server instances. Duplicate keys with the same normalized inputs reuse the completed result or wait for the in-flight call within the request budget. After a timeout, retry with the same key and publish only from the current lease. A changed input gets a conflict. Keep private drafts and replayable results only for a short TTL, proposed at 15 minutes. Recheck the live grant on replay. Resolve a draft idempotently into a preview and deduplicate native delivery. On expiry, ask for a fresh draft.
- Record integration operation, bounded outcome, HTTP status/error category, and coarse latency. Omit prompts, coordinates, exact metrics, IDs, links, credentials, and payloads. Keep native Start and Save as the authoritative product events. Follow the existing [product analytics contract](product-analytics.md).
- Prove the tool and handoff contracts with fixture data first. Verify the exact Muse product and developer access, callable tools, OAuth and revocation behavior, response/time limits, allowed links and fallback behavior, and privacy terms. Then use one opted-in test account to link, read recent runs and a weekly summary, find or generate a run loop, and open native setup on iOS and Android. Check wrong account, expiry, duplicate delivery, unfinished session, offline open, disconnect during a request, and one normal recording that appears only after sync. Keep the pilot gated to the test account. If Muse lacks authenticated tools, validate the same Plainstride contract with the fixture adapter and keep personal data in Plainstride.

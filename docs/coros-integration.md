# COROS integration proposal

Open when evaluating COROS connectivity, workout export, activity import, or provider authorization. Status: **proposal; no production integration implemented or enabled**. Evidence checked 2026-11-28.

## Recommended first release

- Use self-service COROS MCP for an explicit export of **one road-running workout to the COROS workout library**. Do not wait for Partner API approval merely to investigate MCP.
- Export only a reviewed, server-owned executable prescription that maps without changing its meaning. Start with timed warm-up, work, recovery and cool-down sections; add distance sections, repetitions and target ranges only after their exact vendor representation is verified. Unsupported targets or steps block export rather than being silently simplified.
- Keep calendar scheduling, whole-plan synchronization, route export, completed-activity import and recovery/health-data ingestion out of the first release. They are separate decisions with additional reconciliation and privacy requirements.
- A library save is not a calendar assignment, delivery to a watch, or workout completion. Product feedback must state the confirmed boundary. COROS app/watch validation remains necessary before promising device availability.

This slice avoids automatic writes during plan adaptation and avoids creating a second completion authority. It is a recommendation, not an enabled feature or a claim that the available public documentation is sufficient to implement it.

## Provider evidence and unresolved contracts

| Source | Established publicly | Limit of evidence |
| --- | --- | --- |
| [Build on COROS MCP](https://support.coros.com/hc/en-us/articles/53181619102996-Build-on-COROS-MCP) | Self-service OAuth; no application approval; training reads and writes | September help page excludes webhooks, GPX and two-way activity sync; newer tool guide differs on routes |
| [Official MCP tool guide](https://github.com/coroslab/COROS-MCP/blob/main/docs/en/tools.md) | Library workout creation/update, scheduling, plans, activity queries, FIT downloads and route upload | Public guide describes coarse objects and some text responses; authenticated schemas and actual behavior remain unverified |
| [Partner API access](https://support.coros.com/hc/en-us/articles/53181766856724-Partner-API-Access), [official Partner API repository](https://github.com/coroslab/coros-open-api) | Application and company/user-base requirements; issued credentials; webhook/FIT/route integration path | Public API documentation does not grant access; this is separate from MCP OAuth and its endpoints |

The tool guide currently describes `createSingleWorkout(course)` as a library save, and `updateWorkoutDetails(workoutId, course)` as a library edit that does not update scheduled copies. Its nested `course` schema is not specified in sufficient detail for a safe mapper. Library deletion is through the COROS app. Capture authenticated `tools/list` and successful read-back examples before defining production DTOs; do not invent nested fields or parse conversational success text as authoritative acceptance.

Deferred capabilities must be evaluated against the current authenticated contract:

- Scheduling has both `scheduleWorkout` for an existing library ID and `createScheduledWorkout` for a new dated workout. The former documents same-workout/same-date deduplication and a today-through-90-days window in COROS account time. Moving/removing calendar entries requires the COROS app. This does not establish general create idempotency.
- Whole-plan creation documents 4–16 calendar weeks and a required start date within 14 days; the older help page describes start dates differently. Updates can skip completed dates. Do not force Plainstride plans into these constraints or equate successful partial updates with complete synchronization.
- `uploadRouteFile` now documents GPX XML upload, contradicting the help page's exclusion. Acceptance is asynchronous; duplicate files can be refused; watch sync is separate. Investigate MCP routes before concluding Partner access is required.
- Activity list/detail and FIT tools make an import investigation plausible. Public examples include formatted text and in-progress activities; a stable complete-record schema, units, pagination/completeness, deletion semantics, permission and finished-state signal remain enablement blockers. FIT availability does not establish an installed FIT parser in Plainstride.

### Read-only endpoint discovery

Unauthenticated discovery observed on 2026-11-28:

- `https://mcp.coros.com/.well-known/oauth-protected-resource/mcp` advertises resource `https://mcpus.coros.com/mcp`, issuer `https://mcpus.coros.com`, and scopes `openid`, `mcp.tools`, `offline_access`.
- `https://mcp.coros.com/.well-known/oauth-authorization-server` advertises authorization, token and revocation endpoints under the US issuer, S256 PKCE and `/connect/register`.
- A request to `/mcp` returned a Bearer 401 with discovery metadata.

This establishes discovery only. No client was registered, no token exchanged, no authenticated tool list captured, no user data accessed and no device behavior validated. Dynamic registration being advertised does not establish accepted client type, redirect rules, production terms, region handling or durable token behavior. Never borrow a public CLI's hard-coded client identity. Partner `/oauth2/accesstoken` documentation is not the MCP token contract.

## Existing Plainstride boundaries

Use the current owning source when implementing; the introductory gaps in `backend-architecture.md` still include stale claims about unenforced authentication.

| Concern | Current owner and implication |
| --- | --- |
| Account authorization | `backend/src/middleware/auth.ts`, `services/currentUser.ts`, `routes/auth.ts`: verified Plainstride session resolves the internal account; legacy Firebase acceptance is opt-in. Provider account connection must belong to that authenticated account, never a body-supplied user ID or email match. |
| Executable prescription | Prisma `PlannedWorkout`, ordered `WorkoutBlock` and `WorkoutStep`; `services/planning/workoutIssuance.ts` owns immutable `WorkoutPrescriptionRevision` snapshots. Map the effective issued recipe, including an accepted edit/Today variant, rather than reconstructing from a title or total minutes. |
| Completion | `services/planning/workoutCompletion.ts` and [performed-workout-sync.md](performed-workout-sync.md) own exact receipts and explicit manual associations. An export receipt proves a remote write only. |
| Canonical activity identity | `routes/activities.ts` and `services/statistics/facts.ts`: account-scoped client ID, import-source key, HealthKit external identity and recording-session identity have distinct roles. The import allowlist currently has no COROS source. |
| Client durability | [activity-repository.md](activity-repository.md): account-fenced durable repositories, canonical identity adoption, mutation generations and planning/statistics acknowledgement watermarks. Preserve these guarantees when adding provider history. |
| Existing file import | [strava-import.md](strava-import.md): explicit review/selection and source attribution; GPX/TCX parsing exists, FIT parsing does not. Do not relabel COROS data as Strava or infer unknown units. |

## Proposed architecture and authorization

Backend owns provider tokens, the deterministic mapper and durable remote-write ledger. Native clients initiate connection/export, render persisted status and forward explicit user intent. Provider transport DTOs stay inside a COROS adapter; domain prescription and activity models remain vendor-neutral. MCP calls are allowlisted and deterministic, without an LLM selecting tools or supplying workout content.

- Begin connection through an authenticated first-party endpoint. Bind a short-lived, one-use OAuth state, PKCE verifier and fixed allowed redirect to the account and connection attempt; validate state, issuer, resource/audience and callback before exchanging a code. Use the system authorization session on native clients; send no Plainstride credentials to COROS. Confirm provider-supported client registration and client authentication first.
- Discover only trusted HTTPS issuer/resource locations with an explicit regional allowlist; reject arbitrary metadata/token URLs. Verify the authorized COROS account's stable subject by the supported authenticated mechanism. Do not link by email, display name or a subject guessed from a response.
- Keep client secrets in the existing secret-management boundary. Encrypt provider access and refresh tokens at rest using a managed key; unlike first-party hashed refresh tokens, provider refresh tokens must be recoverable for exchange. Keep encryption key versions, expiry/scopes and connection generation; never place provider credentials in preferences, analytics, app bundles or logs.
- Serialize refresh per connection, atomically persist rotation, and fence every job/publication against account and connection generation. A transient network error preserves the connection; a proven revoked/invalid grant stops jobs and requests reconnection. Do not replay an uncertain write merely because authorization refreshed.
- Disconnect immediately prevents new calls, cancels queued work and removes usable local credentials. Revoke authorization with the verified provider contract. If remote revocation fails, retain only a bounded encrypted revocation job until its documented deadline, report that revocation is unconfirmed, and then destroy credentials; retained activity history is a separate user decision.
- Extend account deletion's existing authenticated reauthorization flow to stop provider work, revoke COROS, and delete connection/ledger data. Do not rely solely on a relational cascade for remote revocation. A durable revocation job, if needed, must survive account deletion without retaining the account profile and must have a bounded expiry. Disconnect/deletion must not delete remote workouts without a separate supported and authorized action.

## Export command, ledger and retry policy

1. User reviews one eligible workout and requests export. Server authenticates ownership, validates the current issued prescription and displays any relevant limitation before confirmation. Snapshot the exact immutable prescription and mapper version; a later local edit never silently changes an accepted request.
2. Persist an account-owned export operation before contacting COROS. Its unique logical key includes connection generation, issued revision, destination (`library`) and mapper version. Repeated taps for that same export return its existing operation. A deliberate new copy requires a separate explicit action.
3. A durable worker claims the operation with a lease, bounded attempts and deadlines. Check connection generation immediately before dispatch. Call only the validated creation tool. Persist the remote workout ID, payload fingerprint, issued-revision association and acknowledgement atomically after validating the response and read-back where supported.
4. Expose states `queued`, `sending`, `confirmed`, `outcome_unknown`, `failed` and `cancelled`. A lease expiring after dispatch is an unknown outcome, not permission to recreate. Process restarts and disconnect races must preserve that distinction.

Use bounded backoff for proven pre-dispatch failures and documented retryable responses, honoring provider limits. A timeout, broken connection, malformed response or 5xx after dispatch can mean the workout exists: stop automatic creation and reconcile through a supported stable remote identifier or idempotency token. Public guide material does not establish either for creation. Matching titles/content or an incomplete library list is insufficient proof of absence. If no safe reconciliation exists, keep `outcome_unknown`, ask the runner to check COROS, and explain duplicate risk before any explicit new attempt. No exactly-once guarantee is claimed.

An exported revision remains an historical receipt after a plan edit, move, skip, replacement or deletion; show that it may be outdated. Do not automatically rewrite or delete COROS copies. Export, library read-back and eventual watch execution never set `performedAsIssued=true` or complete a Plainstride slot. Future automatic attribution requires a proven remote execution-to-export binding and reconciliation through the existing receipt owner; otherwise use the existing explicit manual linking flow without unchanged-prescription credit.

## Deferred completed-activity import

For an iPhone runner, an existing HealthKit bridge is worth checking before building direct import. COROS documents [Apple Health connection](https://support.coros.com/hc/en-us/articles/360041549551-Connecting-Apple-Health-with-COROS-App) under Profile → Settings → 3rd Party Apps → Data Sync → Apple Health, and lists Apple Health among [newly recorded workout sync destinations](https://support.coros.com/hc/en-us/articles/360043975752-Exporting-Workout-Data-and-Uploading-to-3rd-Party-Apps). The dedicated connection page's metric list does not explicitly promise `HKWorkout` records. Validate an actual completed run in Apple Health and Plainstride before recommending this as working; route, metric and historical coverage are unverified. Generic COROS GPX files are not a clean current alternative because the existing file-import flow attributes them to Strava.

- Establish permitted storage/use, complete machine-readable records, stable account-scoped activity IDs, sport codes, metric units, start-time/zone semantics, finality and update/deletion signals first. Never scrape display text or infer completion from a list entry. No health/recovery tools are needed for workout import.
- Add a first-class COROS source across domain/transport/persistence and backend allowlists in a separate implementation. Canonical identity must use the stable provider activity ID within the connected provider account; reconnects must reuse it, while connecting a different COROS account must not collide. Keep credentials and connection IDs separate from history identity.
- Start with explicit bounded history selection and preview, no automatic backfill or Social posts. Reject invalid/ambiguous units; preserve optional metrics as unknown. Normalize through the canonical activity transaction and return planning/statistics reconciliation watermarks; clients adopt the canonical record through their existing repositories.
- Replayed imports and concurrent devices must converge on one canonical activity under existing planning-user/import locks. Add durable provider alias identities where needed instead of manufacturing recording-session IDs.
- COROS-to-Apple-Health and COROS-to-file/other-provider copies can describe the same run with unrelated IDs. Same-source deduplication does not solve this. Merge only with verified shared provider/HealthKit metadata or explicit user reconciliation; similarity is a review candidate, never sufficient evidence for automatic merging, deletion or plan credit. If reliable cross-source identity is unavailable, require the runner to choose one import channel and flag possible duplicates before inclusion in statistics.
- Preserve original local media and pending edits during canonical adoption. Provider corrections must invalidate/rebuild statistics through the owning transaction, not append client deltas. Disconnect does not automatically erase already accepted history; account deletion follows the account-wide deletion contract.

## Product feedback, analytics and diagnostics

Implementation must follow the design system, localization and independent UX QA contracts. Keep transient success/failure in toasts; use persistent operation status only for actionable queued/unknown outcomes. Do not promise watch delivery, instantaneous sync or automatic completion.

Proposed canonical events, to add to [product-analytics.md](product-analytics.md) and native allowlists when implementing: `coros_connection_completed` (`result=connected|cancelled|failed`), `coros_export_requested` (`destination=library`), `coros_export_completed` (`result=confirmed|failed|unknown`, bounded error category), and `coros_disconnected` (`result=revoked|unconfirmed`). Emit a final operation transition once; a retry does not duplicate success. Exclude provider/user/workout/operation IDs, hashes, dates, exact metrics, scopes/tokens, workout names/contents, request/response bodies, route data and URLs.

Handled failures need safe operational diagnostics: operation kind, bounded error category, HTTP/MCP code, attempt bucket and a non-personal internal correlation handle with a bounded retention policy. Redact authorization headers, OAuth callbacks/query strings, signed download URLs, raw MCP messages and health/workout content. Cancellation and duplicate-tap reuse are normal control flow.

## Enablement and acceptance checklist

- [ ] Confirm owned MCP client registration, redirect/region rules, terms, consent scopes, account identity, token refresh/rotation/revocation and data-storage permission using an authorized test account. Discovery alone does not satisfy this.
- [ ] Capture authenticated tool schemas and bounded redacted fixtures for workout creation/read-back, error responses and remote IDs. Validate exact section/target units, repeats, open targets, limits and unsupported constructs. Keep private fixtures outside public docs.
- [ ] Resolve uncertain-write recovery; prove restart/duplicate-tap/concurrent-worker behavior without claiming provider idempotency absent a contract. If reconciliation is impossible, retain actionable unknown status.
- [ ] Verify deterministic mapping of representative easy and interval runs, including accepted edits/Today variants, without losing warm-up/recovery, changing totals or inventing pace/heart-rate targets. Reject unsupported modalities and prescriptions.
- [ ] Verify account/connection fencing, expiry, denied consent, revoked grants, reconnect, signout/account switch, disconnect and account deletion; ensure no tokens or private payloads enter logs/analytics.
- [ ] With explicit authorized device checks, confirm a single library export and its content in COROS, then app-to-watch availability and execution behavior. Distinguish these results from a successful API response/build.
- [ ] Verify export does not change completion, programme dose, history or statistics. Native status/toasts must recover after process death and distinguish unknown outcomes; obtain independent UX QA for the implementation.
- [ ] Ship behind a disabled-by-default backend capability flag until the above checks pass; add kill switch, bounded queue/rate limits and documented operations. No live writes are part of this proposal.

Current blocker is an authorized end-to-end OAuth/tool contract and validation, **not a demonstrated Partner approval requirement for MCP**. The exact next step is authorized registration/configuration of a Plainstride OAuth client and its redirect, plus a consenting COROS athlete account, followed by authenticated `tools/list` and workout read-back validation. No registration, application, acceptance of terms or email was performed in this investigation. This proposal does not approve every implementation detail. Partner access remains an alternative if durable event-driven import or stronger supported synchronization contracts become necessary.

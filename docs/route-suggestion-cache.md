# iOS route suggestion cache

Open when changing private generated-route reuse, storage, or planner request ownership. Provider/generation behavior remains in `route-planning.md`.

## Reuse contract

- Keep at most 30 individual successful generated routes per authenticated account, expiring seven days after generation. Empty responses and provider failures do not replace good entries. Community lookup results are not persisted here.
- Automatic GPS, address, and map confirmations can reuse routes whose **actual first point, snapped start, and closing point** are all within 50 meters of the new start. Proximity to the previous requested point alone never qualifies a route. New cache writes also require the first point within 50 m of the original request; the common comparison intent guard rejects mismatched start/closure/via geometry from every source before display and again before attachment.
- Activity, climbing preference, shape intent, hybrid-repetition-utility-v5 policy, and explicit required-place coordinate must match. Required places are never approximated. Canonical route distance must satisfy the new target's ±10% interval; deviation is recomputed for that target.
- Preserve canonical geometry, distance, elevation, source, and attribution. Never add straight connectors or alter a workout target. Existing route details show the routed start offset.
- A matching fresh cache result is displayed immediately, then saved/community lookup participates in the same comparison. Automatic generation fills fewer than three diverse choices; a full reusable comparison avoids provider generation. **More routes** consumes the server’s account/intent-bound validated continuation when hybrid is enabled; exhausted choices require changing intent rather than repeating deterministic page1. ORS-only mode retains provider refresh; valid matching cached routes remain available after failure, with a localized temporary fallback notice.

## Ownership and privacy

- `LoopPlanningCache` is the feature port; `DiskLoopPlanningCache` is its actor-based disk adapter. `LoopPlanningSession` owns input revision, cancellation, and published results. Late lookups and writes cannot mark newer inputs current or revive a dismissed presentation.
- Files live under Application Support `LoopSuggestions-v2`, use a SHA-256 account filename and account owner envelope, are excluded from backup, and use atomic protected writes. Disk IO runs on the adapter actor. Only schema2 is read; obsolete v1 suggestions are intentionally removed and never migrated. The stored intent includes hybrid-repetition-utility-v5 policy and route-shape allowance. Full quality/provenance and actual geometry shape are retained. Corrupt, mismatched, expired, or invalid entries are discarded. No migration or server publication occurs.
- Account-context epochs reject late reads/writes after logout or switching accounts. Logout/account deletion schedules removal of the departing account's file. A delayed purge does not erase the same account's newly signed-in copy. Other accounts' files are isolated.
- Cache diagnostics include only operation and bounded category. Existing `feature_exposed` analytics uses `feature=loop_planner_cache` and `result=hit|miss|expired|bypass|error`; never coordinates, queries, filenames, account/route IDs, provider payloads, or exact targets.

## Focused verification

- `OutboundTests/LoopPlanningCacheTests`: actual-start boundary/barrier, activity/target/via/preferences, TTL, 30-route bound, empty-write retention, disk reopen, logout, and stale-account isolation.
- `OutboundTests/LoopPlanningSessionTests`: reuse without API calls, adjusted target deviation, explicit refresh and failed-refresh retention, late cache/input/cancel ownership, and existing planner input contracts.
- Run only these targeted checks when authorized; a compile does not establish runtime or map rendering. Runtime UI evidence and phone installation are reported separately.

## Hybrid provenance and explicit adoption

- Shared quality policy orders explicit climbing and supported mapped crossings first, then basis-point utility `4P + 4G + 3N - 4R - D` (path, provider greenery, named-run path evidence, repetition, absolute distance deviation), recommendation ordinal, repetition and distance. Finite fractions are clamped to 0...1 and rounded to basis points; missing bonuses are zero and provider greenery/named-run bonuses require Trail Router provenance. Numeric evidence/ordinal survive decoding, filtering, assessment and reuse. Earlier automatic suggestion policies reset; saved explicit routes remain intact. Canonical attribution/association and direction-independent crossings survive reuse/reversal; directed elevation is recomputed from altitude geometry.
- Nearby canonical trail sections are separate from From-here candidates. Adopt start + distance explicitly changes route intent and previews canonical geometry, including open point-to-point routes, without changing the workout goal. These explicit selections persist through the existing canonical route stores, rather than being inserted into the strict closed-loop suggestion cache.
- Capability discovery gates hybrid shape/continuation separately from enrichment controls and assessment uploads. Missing enrichment capability defaults off. Provider-only ranking strips OSM crossing/surface evidence and excludes automatic OSM/Waymarked-derived suggestions without changing saved explicit attachments or My Routes. Earlier automatic suggestion policies are discarded. Until backend activation, default loop generation omits new optional fields and remains usable against the deployed ORS endpoint. Hybrid continuation errors retain matching cached suggestions and use temporary feedback.

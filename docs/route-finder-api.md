# Find routes API

Open for Find/Create mobile integration. Backend owns this contract. Existing route generation, community detail/bookmark APIs and Nearby public-trail adapter remain available. Private imports and generated snapshots are client overlays; no new user-facing Collections model exists.

## Authentication and requests

All endpoints require the existing Plainstride bearer authentication. Responses use `Cache-Control: private, no-store`. Unauthenticated requests return 401; invalid input/cursor 400; inaccessible/unpublished/withdrawn detail or bookmark target 404; persistence failures 503. Request bodies are limited to 8 KiB.

`POST /v1/routes/find`:

```json
{"q":"Vancouver 2026 half marathon","activityType":"running","savedOnly":false,"raceOnly":false,"limit":30}
```

Optional `near: {latitude, longitude, radiusKm}` explicitly constrains proximity by route start (radius >0 and <=500 km). Empty query plus near browses proximity; query without near searches globally. Coordinates cover poles and the antimeridian. Query maximum 200 characters; limit defaults to 30, range 1–100. Omit unused fields; unknown fields are rejected. The server never infers caller location.

Response: `{routes: RouteSummary[], nextCursor: string|null}`. Submit `cursor` with the identical request, including limit, for another page. Cursors bind caller and request filters, including the exact trimmed query, expire after 30 minutes, and use a shared server signing secret. A 400 requires restarting search.

Filters apply before unified pagination. Order is spherical start distance (with near), then source/id in byte order; global order is source/id. Cursor keyset pagination excludes newly created community routes and newly published race revisions or year associations after page one. Concurrent edits, visibility changes, bookmark changes and withdrawals are reflected immediately; this is not a frozen search snapshot. Restart after mutations for a complete fresh result.

`Saved` includes accessible owned community routes, community bookmarks, and pinned race bookmarks. Community `isSaved` is true for ownership or an explicit bookmark. Race `isSaved` consistently indicates a valid caller-owned published, unwithdrawn pin for that public course/year view, including when viewing a different revision for the same year. A bookmark never overrides community visibility. Public or caller-owned active community routes are accessible. Race results use source `race_course`; `public_trail` is reserved and never emitted until its typed detail adapter exists.

## Summary

```typescript
type RouteSummary = {
  id: string; // community id or stable opaque course/year view id
  source: "community" | "race_course" | "public_trail";
  name: string;
  activityType: string;
  distanceM: number | null;
  elevationGainM?: number | null;
  start?: { latitude: number; longitude: number; altitude?: number } | null;
  isSaved: boolean;
  distanceFromSearchM?: number;
  routeShape?: string;
  race?: {
    year: number;
    courseId?: string; // additive stable event+distance identity; not a detail/bookmark URL id
    distanceCategory: "marathon" | "half_marathon";
    city: string;
    revisionId: string; // immutable content revision
    sourceUrl: string;
    attribution?: string | null;
    access: "verified_public" | "race_day_only" | "unknown";
    hasGeometry: boolean;
  };
};
```

Search is case/diacritic insensitive token matching across community names/descriptions and race names, city, explicit aliases and year. Race distance phrases `half marathon`, `half-marathon`, `21.1km`, `13.1 miles` constrain half-marathon; `marathon`, `42.2km`, `26.2 miles` constrain marathon. Half takes precedence; marathon never includes half-marathon race rows. This does not infer a distance class for community routes. Standalone race year tokens (1896–2200) filter the exact applicability year, independently of years embedded in revision names/aliases. Community year tokens keep ordinary text semantics. Exact names/cities and inventory aliases are supported; fuzzy geocoding and unlisted spellings are not inferred.

## Detail and saving

- Community: reuse `GET /v1/routes/{id}` and `PUT|DELETE /v1/routes/{id}/bookmark` (existing community DTO remains unchanged).
- Race: `GET /v1/routes/race-courses/{id}?revisionId=...` returns RouteSummary plus optional `points: [{latitude,longitude,altitude?}]`. Omitted revision uses current publication. A requested historical revision must have an explicitly published, unwithdrawn applicability association for this exact year, and its revision/year/course must remain unwithdrawn. Publishing that revision for another year grants no access. One immutable revision may serve multiple independently verified years; year association does not create/copy geometry. Points retain canonical race order; no endpoint reversal or street snapping occurs. Link-only details omit points, and `hasGeometry` is false. Missing/corrupt/unsupported stored geometry fails with 503; it never becomes a successful empty route. No object keys, bucket URLs or original artifacts are returned. Distance/start may be unknown.
- `PUT /v1/routes/race-courses/{id}/bookmark` with `{revisionId:string}` pins exactly that published revision for the caller. Repeating it retains the exact valid year-applicability association already pinned, even when another association for that revision is published. An invalid/withdrawn pin may be replaced by another valid matching association; saving a different revision explicitly replaces the pin. Returns `{ok:true}`.
- `DELETE /v1/routes/race-courses/{id}/bookmark` clears that caller's pin for this year view, including after withdrawal, and returns `{ok:true}`.

Saved finder rows return the pinned revision even when a newer current revision exists. Year applicability withdrawal hides only that year/mapping; revision withdrawal revokes every year referencing it; whole-course withdrawal revokes all years. Withdrawal hides affected pins/results/detail; existing client copies must be refreshed before acquiring or exporting geometry. Everyday access is independent of race authenticity and geometry availability; a verified race course is not permission to use closed roads.

## Deployment dependency

The backend and additive schema were deployed on 2026-12-17; see the exact image and bounded runtime checks in [the deployment record](backend-deploy.md#race-catalog-and-unified-finder--2026-12-17). The race catalog is empty, and collection/publication remains separately authorized. The operator setup and publication controls are in [race catalog operations](race-course-catalog.md).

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

Filters apply before unified pagination. Order is spherical start distance (with near), then source/id in byte order; global order is source/id. Cursor keyset pagination excludes newly created community routes and newly published race revisions after page one. Concurrent edits, visibility changes, bookmark changes and withdrawals are reflected immediately; this is not a frozen search snapshot. Restart after mutations for a complete fresh result.

`Saved` includes accessible owned community routes, community bookmarks, and pinned race bookmarks. Community `isSaved` is true for ownership or an explicit bookmark. Race `isSaved` consistently indicates a valid caller-owned published, unwithdrawn pin for that course, including when viewing a different revision. A bookmark never overrides community visibility. Public or caller-owned active community routes are accessible. Race results use source `race_course`; `public_trail` is reserved and never emitted until its typed detail adapter exists.

## Summary

```typescript
type RouteSummary = {
  id: string; // community id or stable course-edition id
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

Search is case/diacritic insensitive token matching across community names/descriptions and race names, city, explicit aliases and year. Race distance phrases `half marathon`, `half-marathon`, `21.1km`, `13.1 miles` constrain half-marathon; `marathon`, `42.2km`, `26.2 miles` constrain marathon. Half takes precedence; marathon never includes half-marathon race rows. This does not infer a distance class for community routes. Exact names/cities and inventory aliases are supported; fuzzy geocoding and unlisted spellings are not inferred.

## Detail and saving

- Community: reuse `GET /v1/routes/{id}` and `PUT|DELETE /v1/routes/{id}/bookmark` (existing community DTO remains unchanged).
- Race: `GET /v1/routes/race-courses/{id}?revisionId=...` returns RouteSummary plus optional `points: [{latitude,longitude,altitude?}]`. Omitted revision uses current publication. A requested historical revision must have been published and remain unwithdrawn. Points retain canonical race order; no endpoint reversal or street snapping occurs. Link-only details omit points, and `hasGeometry` is false. Distance/start may be unknown.
- `PUT /v1/routes/race-courses/{id}/bookmark` with `{revisionId:string}` pins exactly that published revision for the caller. Repeating it is idempotent; saving a newer revision explicitly replaces the pin. Returns `{ok:true}`.
- `DELETE /v1/routes/race-courses/{id}/bookmark` clears that caller's pin, including after withdrawal, and returns `{ok:true}`.

Saved finder rows return the pinned revision even when a newer current revision exists. Withdrawal hides affected pins/results/detail; existing client copies must be refreshed before acquiring or exporting geometry. Everyday access is independent of race authenticity and geometry availability; a verified race course is not permission to use closed roads.

## Deployment dependency

Backend must be built, schema applied and explicitly authorized for deployment before clients rely on these endpoints. The operator setup and publication controls are in [race catalog operations](race-course-catalog.md). No deployed availability is established by source integration or tests.

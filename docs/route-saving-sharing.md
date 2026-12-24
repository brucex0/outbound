# Community Route Library

Open this when implementing saved routes, route discovery, route import/export, route privacy, or route-guided recording.

## Product Contract

- Routes are a first-class community object available from Today, activity setup, Social, and Me.
- Every route published by the current product is public and discoverable. The data model retains `public`, `unlisted`, and `private` visibility values for future use, but the UI does not offer visibility controls yet.
- `Save Route` appears in activity detail on both platforms only for the signed-in runner's own saved activity with a recorded track. A runner cannot republish somebody else's activity as their route.
- Saving a community route creates an independent canonical route. Deleting the source activity does not silently delete the published route.
- Owned routes use a confirmed `Remove Published Route` action that removes the public route from the community and My Routes without deleting the source activity. `Remove from My Routes` is reserved for bookmarks of another runner's route.
- Saving another runner's route creates a bookmark; it does not copy geometry or transfer ownership.
- GPX and GeoJSON import creates a prepared route for planning and recording. Imported routes persist on the device, appear above server-backed routes in the route library, and remain available until the runner explicitly deletes them. Deletion from the preview requires confirmation, shows progress, and returns to the updated library after the device-local write succeeds. Imported geometry cannot be published directly. After the runner records and saves their own activity, that activity becomes eligible for `Save Route`.
- `Route Guidance` is deterministic, on-device progress guidance along the exact selected polyline. It is not guaranteed turn-by-turn navigation: it does not name roads or trails, infer left/right maneuvers, reroute, or call a paid routing provider.

## Discovery UX

- Today exposes `Explore routes` beside the primary workout and Quick Start actions.
- Activity setup opens the route picker directly so a route can be combined with a freestyle or planned workout. The picker and Social's embedded Routes tab start with the same community list. Each route-library scope permits at most one automatic initial load per app session: discovery requests the community list and My Routes requests the saved list. SwiftUI reconstruction never starts another request. Pull to refresh, search, and `Find routes near me` are explicit refresh actions. The picker supports direct row selection, lets the selected row be tapped again to remove the route, keeps the choice pending until confirmation, and closes after applying the choice. `Close` leaves the activity unchanged.
- iOS route preparation shows progress only on the requested row and keeps other rows interactive. Tapping the pending row cancels that choice; choosing another route supersedes it. Only the latest request may change the selection, and a failed detail load preserves the previous choice. Confirmation stays disabled while preparation is pending; selection analytics remain emitted when the choice is applied.
- Android keeps the pending row selection while its canonical geometry loads; detail-loading transitions must not reset the picker to its initial selection. Confirmation stays disabled until the requested detail finishes loading.
- Debug builds on iOS and Android offer an explicit `Test Mode` switch on the Routes page, off by default. When enabled, starting any selected community or imported route simulates GPS along that route in the selected direction. Redmond is no longer injected into discovery or used as an implicit simulation trigger. Release builds omit the switch and cannot start simulation. iOS retains the debug preference; Android resets it when the app process restarts. Android still requires location permission for its foreground recording service. Existing dedicated debug demo/setup fixtures remain available.
- Social's community menu links to route discovery and Social may show nearby/popular route cards.
- Social's embedded Routes tab and standalone route discovery use the same list, search, nearby, import, and detail UI on each platform. Android presents standalone discovery in a full-screen modal titled `Routes`. Search sits above the list in both presentations. Its filter icon opens `My routes` and `Clear`; the icon indicates when My routes is active. `Clear` returns to the default discovery list, including after a nearby search. The route results have no redundant section heading; imported routes retain their own heading when present. The filter shows routes owned or bookmarked by the runner; Me opens the same library with that filter selected. Android uses a filled search field and the keyboard's Search action rather than a separate arrow button; pulling down refreshes the current list without a standing refresh icon. Submitting a query searches the community list, while search within My Routes filters the loaded list. Clearing the field immediately restores the unfiltered list. After `Find routes near me`, `Show all routes` returns to community discovery. Route actions visibly respond to touch.
- Discovery supports nearby results, text/location search, current map area, distance, elevation, activity type, and route shape as the dataset grows.
- Route detail shows the map, distance, elevation, shape, creator, saves, completions, and a route-selection action (`Use route` on Android).
- In iOS Find, the route preview’s top-trailing trash button opens removal confirmation for your published route. A crossed-out bookmark button opens `Remove from Saved` confirmation for another runner’s bookmarked route. Private routes offer `Rename` and `Delete` in `Manage Route`.
- Android route-detail `Use route` opens Today with the selected community or imported route drawn on the map, retaining the chosen direction. Today offers Change/Remove and starts recording through its existing launch controls; route detail does not open a standalone activity setup page. Selection emits the existing privacy-safe `route_selected` event, and choosing reverse also records the bounded route-direction configuration event.
- Activity setup keeps route direction lightweight: the runner can use the saved order or reverse it. Loop routes support both directions without inventing a start maneuver.
- Starting from route detail preserves the route's activity type. Running, cycling, walking, hiking, and swimming routes are recorded and exported with their canonical type.

## Canonical Data

- A route is an ordered list of valid longitude/latitude pairs with optional altitude.
- Activity timestamps, pauses, photos, and other private activity metadata never enter the community-route response.
- The server owns public route geometry, summary metrics, ownership, lifecycle, visibility, and aggregate popularity.
- Local iOS state is a cache plus durable device-local imported-route state, not the source of truth for published routes.
- GPX and GeoJSON are generated or parsed at the boundary; verbose export text is not the canonical stored form. Activity exports preserve pause/resume gaps as multiple GPX track segments or GeoJSON `MultiLineString` members.
- Canonical imported and community geometry is never simplified in storage. Bounded display and navigation working copies may be simplified after preparation, with endpoints preserved.

## Privacy And Safety

- Publication requires an explicit confirmation that the route will be visible to everyone.
- Before publication, the server removes timestamps and trims approximately 150 meters from each end of routes longer than 600 meters.
- The client previews the public geometry returned by the server rather than assuming the complete private activity track was published.
- Community APIs expose creator profile attribution but not the source activity ID.
- Route discovery must not imply that a creator is currently present on the route.
- Configurable home/work privacy zones remain required before offering more precise public sharing controls.

## Backend Model

- `Route` owns public geometry, owner, source activity, activity type, visibility, status, bounds, distance, elevation, shape, and aggregate counts.
- `RouteBookmark` associates one user with one canonical route.
- `Activity.followedRouteId` associates a saved activity with the community route it followed. `RouteCompletion` is unique by activity ID, so offline retries cannot increment `completionCount` twice.
- `sourceActivityId` is unique and owner-verified at publication time.
- Visibility supports `public`, `unlisted`, or `private`; current creation always writes `public`.
- Status supports soft removal so bookmarks can disappear without corrupting historical activity data.

Primary API:

```text
POST   /v1/routes/from-activity/:activityId
GET    /v1/routes/nearby?latitude=&longitude=&radiusKm=
GET    /v1/routes/search?q=
GET    /v1/routes/mine
GET    /v1/routes/:id
PATCH  /v1/routes/:id
DELETE /v1/routes/:id
PUT    /v1/routes/:id/bookmark
DELETE /v1/routes/:id/bookmark
```

`nearby`, `search`, and `mine` return at most 100 lightweight summaries and omit geometry. The client requests `GET /v1/routes/:id` only for preview, selection, or launch. Publication and detail responses include canonical geometry.

Nearby search initially uses indexed start coordinates and a bounded latitude/longitude window, then sorts by exact haversine distance. PostGIS is the scale-up path.

## iOS Boundaries

- `CommunityRouteStore` owns discovery, owned/bookmarked routes, publishing, bookmarking, and offline display state.
- `CommunityRoute` is the share-safe API contract and contains no activity timestamp data.
- `PreparedRoute` represents a selected community route or locally imported GPX/GeoJSON route.
- `PreparedRoute` retains source/ID, canonical geometry, activity type, route shape, and intended direction. Reversing a route changes only navigation order.
- `SessionIntent` carries optional prepared route geometry independently from `ActivityRecorder.trackPoints` and preserves a route-specific activity type through goal edits.
- `LiveMapView` draws the planned route behind the actual recorded trail. The recorder never treats planned geometry as completed activity data.
- `RouteGuidanceEngine` preprocesses map points, segments, cumulative distance, bearings, endpoints, and a bounded spatial index once. A constant-pass radial simplifier produces error-bounded display/navigation working copies; routes that cannot fit the navigation cap without exceeding the error bound or retaining meaningful route length are rejected while canonical geometry remains unchanged. Reverse guidance uses the same validated working line in reverse order. Accepted GPS fixes are projected through bounded candidates plus a local progress window; directed-start acquisition, prior progress, and reliable course prevent false completion or jumps at crossings, loops, and out-and-back overlaps.
- While iOS guidance is acquiring the route start, tapping its status card opens Apple Maps driving directions from the current location to the directed start endpoint, including reversed routes. Other guidance states remain informational. Recording remains active. Failures show a temporary toast and safe diagnostic; `route_start_directions_opened` records only success/failure.
- Guidance exposes progress, remaining distance, sustained deviation/rejoin, sustained wrong-way, and arrival. Hysteresis avoids alert flapping. Arrival requires meaningful route progress, including on loops.
- `ActivityRecorder` owns live engine ingestion so camera-only and background recording still update guidance. `LiveMapView` is presentation only and keeps the selected line separate from the recorded trail.
- The active-session journal checkpoints compact metadata and navigation progress. The immutable prepared-route snapshot is written once to a separate atomic file, while newly accepted recorded locations are appended in bounded chunks instead of repeatedly encoding the full growing trail. A cold launch restores the route, direction, activity type, paused progress, and actual trail.
- The shared `VirtualGuide` speech path gives sustained deviation and wrong-way alerts priority, waits for a quiet moment to announce rejoin, speaks arrival once, and reserves a normal coaching gap afterward.
- Saving attaches local `FollowedRouteMetadata`. Community route IDs are sent only in the authenticated activity contract; imported-route associations stay local. The server records arrival-qualified community completion idempotently.

## Android Live Guidance

- The live map shows a Route Guidance card above the compact recording dashboard. It uses the existing on-device engine for acquiring, on-route, off-route, wrong-way, arrival, remaining distance, and progress. Accepted recorded fixes are replayed when the surface is restored, then consumed once; expanding the dashboard or switching to camera hides the card.
- While acquiring, tapping the card opens Google Maps driving directions from the current location to the directed start endpoint. Reversed routes use the last canonical point. If Google Maps is absent, the directions URL opens through an available browser/handler. Recording remains active.
- A failed handoff shows a temporary toast and safe diagnostics. Card presentation emits `feature_exposed` with `feature=route_guidance` and `source_type=live_map`. The shared `route_start_directions_opened` event contains only success/failure. Coordinates stay out of logs and analytics.
- Manual checks: forward/reverse routes, no GPS yet, on-route/arrival informational states, map/camera and dashboard transitions, recovery, metric/imperial, all three locales, Google Maps installed/absent, and no URL handler. Build-only verification does not establish these device behaviors.

## iPhone Maps Share Arrival

- After Save in the Apple Maps or Google Maps share extension, Route ready explains how to see the route in Plainstride. Done closes the extension. On the next eligible foreground, Plainstride saves the route locally and opens its saved detail. Close returns to the current screen. Use opens the normal workout setup for that route.
- The local route write also records a replay receipt and the latest pending Maps arrival for the active share scope. This survives relaunch and queue acknowledgement retries. A newly applied batch keeps every route that saved successfully and offers its latest saved route once. Account changes, route deletion, and replayed receipts cannot supply a new arrival. An unfinished session or presented sheet defers opening. Queued GPX and older Google link previews retain priority.
- Plainstride completes delivery when the sheet appears. An interrupted presentation leaves the saved route eligible for the next opening. Inbox cleanup retries independently of the saved detail. The saved detail includes a dismissible Share faster next time tip on the first opening per installation.

## Android Share Arrival

- Android shares open the same route preview over the current screen, including Find Routes in the loop planner. Close or Back returns to that screen with its search intact. **Save route** writes to the private device route library. **Use** opens ordinary workout setup after Save.
- Accept single content-URI GPX and GeoJSON attachments and typed file opening. Google Maps and Apple Maps text shares accept ordered walking and cycling directions. Driving directions rebuild for walking with a notice. A place or a directions link without an origin asks for a start address, place, or coordinates. Transit is unsupported. Apple place identifiers need coordinates, an address, or a place name Android can resolve.
- Short URLs use bounded provider-only redirects. Apple uses GET. A full URL is parsed locally. Android resolves named stops with its platform geocoder and sends only resolved coordinates and walking/cycling mode to authenticated `POST /v1/routes/rebuild`. Geometry comes from the routing provider. The preview gives its attribution, explains that the rebuilt path may differ, and offers retry for temporary failure. The deployed app API must serve `/v1/routes/rebuild` for Maps previews to work.
- The receiving activity queues shares in arrival order while it holds their file permissions. Earlier Google link previews keep their place ahead of later deliveries. Presentation waits for navigation, invitation review, or an unfinished recording. Identical pending shares coalesce. Session changes discard the previous account’s queue. The **Share faster next time** pin tip appears once per installation after a Maps route saves and can be dismissed.
- Analytics report bounded `shared_route_preview` and `share_sheet` outcomes and source values `google_maps|apple_maps|gpx|geojson|unknown`. URLs, share text, filenames, route IDs, coordinates, and names are excluded.

## Import Validation

- Accept GPX track/route points and GeoJSON `LineString` or `MultiLineString` geometry. Prepared guidance remains one ordered route, so imported multi-line members are consumed in file order.
- Reject invalid coordinates, unsupported geometry, and files with fewer than two valid points.
- Reject files larger than 12 MiB or routes with more than 50,000 canonical points before unbounded parsing or rendering.
- Keep at most 100 imported routes and 250,000 imported canonical points on one device. A new import is rejected with actionable feedback when that aggregate budget is full; existing imports are never silently evicted.
- Preserve point order and altitude when present.
- Derive distance/elevation summaries locally for preview.
- Imported routes stay device-local until represented by the user's own completed activity.

## Analytics And Privacy

- Route Guidance events use only route source, intended direction, coarse distance/progress buckets, and outcome.
- Explicit pull to refresh emits only the bounded route-library source (`discovery`, `nearby`, `search`, or `mine`) and success/failure; it never includes a query, route identity, or location.
- Start, 25/50/75/100% progress, deviation/rejoin, wrong-way, arrival, recovery, and saved completion are typed product events.
- Debug Test Mode uses the existing `activity_configuration_changed` event with `change_type=route_test_mode` and bounded enabled/disabled selection; simulation starts use `source_type=selected_route` and coarse distance/speed buckets.
- Route IDs, names, coordinates, geometry, and exact progress distances never enter general product analytics.

## Database Update

```sh
cd backend
npm run db:generate
npm run db:push -- --accept-data-loss
```

Run `npm run db:generate` before the backend build after pulling the `Activity.followedRouteId` and `RouteCompletion` schema changes.

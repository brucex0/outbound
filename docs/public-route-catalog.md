# Public routes

Today → Find a route → Nearby → Public routes lists whole established mapped routes around the current Nearby location for running, walking, and hiking. A route shows its mapped length and source. Opening a preview and going back leave the current attachment alone. **Use** attaches the previewed geometry through the existing route-selection path and preserves the workout target. Cycling and route-name search keep their existing behavior.

With the independent [Map-first route finder](route-planning.md#map-first-route-finder) enabled, eligible whole public routes appear directly alongside saved and community routes on the Nearby map and swipeable card. The Public routes capability still controls catalog discovery. Existing routes stay in Nearby when Generate opens its own results.

## Source investigation

The Nov 26–28 hybrid routing investigation evaluated public datasets, route APIs and web harvests. Waymarked Trails was the strongest reusable established-route service in that comparison. Its geographic listing and full-detail API work over OpenStreetMap route relations, and its backend can be self-hosted. The earlier replay found usable Sammamish River Trail geometry. The hosted service has a separate usage policy. See the retained provider setup and evidence. [Route planning](route-planning.md#regional-topology-import-and-container-setup) · [Waymarked Trails API](https://github.com/waymarkedtrails/waymarkedtrails-api)

| Source | Finding |
| --- | --- |
| OpenStreetMap regional extracts | Public, attributable route relation topology. Batch imports preserve original geometry and avoid sending device locations to a source provider. Coverage depends on the regions imported and trails mapped. [Data and license](https://www.openstreetmap.org/copyright) |
| Outdooractive, RouteYou | Documented nearby or route search and geometry access. Both use a project or commercial agreement. Compatible licensed collections can supplement OSM after a coverage and geometry evaluation. [Outdooractive Data API](https://developers.outdooractive.com/API-Reference/Data-API.v1.html) · [RouteYou Route Web Service](https://help.routeyou.com/en/topic/view/330/route-web-service-2-0) |
| Strava, Komoot, Wikiloc and consumer sites | Strava documents athlete route access and segment exploration. Komoot provides selected partner integrations, and Wikiloc documents its API availability separately. A public viewing page or third-party scraper is weaker evidence of stable, complete route geometry than a documented data feed. [Strava API](https://developers.strava.com/docs/reference/) · [Komoot partner API](https://support.komoot.com/hc/en-us/articles/10805168381210-komoot-API-for-partners) · [Wikiloc developer API](https://help.wikiloc.com/article/102-api-for-developers) |
| Trail Router and openrouteservice | Generate routes from a start and constraints. They serve the separate Generate tab. [Planner and provider contract](route-planning.md) |

The catalog uses OpenStreetMap foot, walking, and hiking relations as its first source. Use versioned regional extracts to broaden coverage and retain the source attribution. Preserve the ODbL availability and attribution for any published derivative database. [OpenStreetMap attribution guidelines](https://osmfoundation.org/wiki/Licence/Attribution_Guidelines)

## Build and serve the catalog

Collect complete, dated regional snapshots. BBBike offers prepared metro PBF extracts with coverage polygons. Geofabrik provides country and region extracts. Choose a rectangular coverage box entirely inside the extract and split large inputs into smaller areas before catalog generation. [BBBike downloads](https://download.bbbike.org/) · [Geofabrik downloads](https://download.geofabrik.de/)

```sh
cd backend
python3 -m venv /path/route-import-venv
/path/route-import-venv/bin/pip install osmium==4.3.2
/path/route-import-venv/bin/python scripts/import-public-route-pbf.py \
  /path/region.osm.pbf /path/normalized/region.json \
  --bounds=west,south,east,north --version=osm-YYYY-MM-DD-area
```

For an operator-run bounded Overpass export, the route-only query below obtains relation members and their nodes. Use an instance suitable for the volume. A successful query covering the declared box is required before describing that box as available. A timeout or partial export cannot establish coverage.

```text
[out:json][timeout:120];
relation[type=route][route~"^(foot|walking|hiking)$"](south,west,north,east);
(._;>>;);out body;
```

```sh
cd backend
npm run build
node scripts/import-route-osm.mjs /path/raw.json /path/normalized west,south,east,north osm-YYYY-MM-DD-area
node scripts/build-public-route-catalog.mjs /path/new-catalog /path/normalized/*.json
node --test scripts/check-public-route-catalog.mjs
```

The builder takes one or more normalized snapshots, writes a regional index and route files in a new versioned directory, and excludes unnamed and unresolved routes. Fully connected geometry keeps its source route identity. Disconnected or branched topology yields explicitly labeled sections where the existing topology validator can establish them. Known prohibited or directional pedestrian segments are excluded. Results show distance along the adopted geometry. Open routes start from the closer mapped endpoint. Closed loops may start at a nearer mapped vertex. Nearby Public routes excludes all section records and lists only whole mapped routes. Imported section geometry remains in the catalog for possible future Generate ideas; it is not currently used there. The server looks within 25 km of whole-route starts, ranks by straight-line proximity with stable route-ID ties, deduplicates overlapping imports, and returns up to 24 routes. A covered area with no eligible whole route returns available coverage with an empty list. Runtime loads relevant region files and retains a bounded region cache.

Mount the complete catalog read-only and set `PUBLIC_ROUTE_CATALOG_DIR` to its absolute directory. The Cloud Run helper forwards this setting. A catalog can live alongside topology in the existing route-data mount without enabling enrichment. Build into a new directory, publish all files as one version, and point the runtime at that version on restart. Keep full downloads and compiled files outside Git. The previously retained Eastside and Stanley Park validation data is a regional bootstrap. Offer broader coverage by importing additional regions before enabling the rollout for a wider audience. [Regional data and mount procedure](route-planning.md#regional-topology-import-and-container-setup) · [Cloud Run setup](backend-deploy.md#gcs-mount-permission-check)

The December 3 pilot imports four BBBike metro extracts covering Seattle and the Eastside, Vancouver, San Francisco, and New York, plus retained regional snapshots. Across 15 input snapshots it contains 469 distinct trail or section records before request-time filtering and ranking; this historical import count is not a count of browseable whole routes. Public test points in all four metro areas returned results in the original pilot, which included sections. A Chicago test point returned unavailable coverage. Coverage represents imported route relations, so some popular paths, including the Stanley Park seawall in this pilot, may be absent.

## Rollout and requests

- **Feature controls → Public routes** owns the default-off rollout. A verified admin supplies a reason to enable or disable it. The change is audited. Prepare and verify the catalog before enabling. [Admin portal](rewards-admin-portal.md)
- For a server-only account preview while the global control remains off, set `PUBLIC_ROUTE_PREVIEW_USER_IDS` to a comma-separated list of exact internal `User.id` values. Whitespace around entries and empty entries are ignored; matching is case-sensitive, with no wildcards, email, provider subject, or client-supplied override. Missing or empty settings grant no preview. Both authenticated capabilities and catalog requests use this same policy. Remove the setting to end preview access; deployment/restart is required. The admin portal continues to show and audit only the global control, which enables discovery for everyone when on.
- Preview accounts bypass the feature-control read, so a feature-control lookup failure does not revoke their preview; authentication and user resolution still must succeed. Other accounts fail closed on feature-control lookup failure: capabilities advertise false and discovery returns HTTP 503 `public_routes_unavailable`. A global off/missing row with no preview returns HTTP 404 `public_routes_disabled`. No entitlement or account data is changed by the preview setting. Configure it through the guarded deployment environment; never expose account identifiers in client telemetry or logs.
- The authenticated capabilities endpoint advertises `publicRoutesEnabled`. Missing and failed capability reads keep the entry hidden. The authenticated `POST /v1/routes/public-routes` accepts a Nearby coordinate and activity type. The endpoint checks the effective global-or-account-preview policy before any catalog read, returns `public_routes_disabled` with HTTP 404 when off, and distinguishes available-but-empty from unavailable coverage. Temporary catalog failures show Retry. The control gates discovery, and routes already explicitly saved remain available. Route generation, community route sharing, and crossing assessment keep their own controls.
- Discovery requests contain a coordinate for that lookup. They are private and non-cacheable. Client telemetry records fixed public-route outcomes without coordinates, route names, or IDs. Public browsing and preview create no account route record. The existing selection path handles routes explicitly accepted with Use.

### Production preview rollout — 2026-12-03

- `outbound-api-publicroutes-8060c3d1` serves all production traffic. Cloud Build `ac26c858-36a5-4ffd-8022-8bfb575cced2` built the serving-source archive with a scoped Public Routes overlay. The December 3 pilot catalog is bundled at `/app/public-route-catalog-2026-12-03`. The runtime reads it through `PUBLIC_ROUTE_CATALOG_DIR` without a new volume.
- The global control remains off. The deployment grants one preview to a verified operator account. The final-image probe confirmed preview access for that account, denied a synthetic non-preview account, and matched all 16 catalog files to the pilot. Coverage probes returned results in Seattle, the Eastside, Vancouver, San Francisco, and New York. The Chicago point returned unavailable coverage.
- Production health returned HTTP 200. Capabilities, discovery, and admin controls rejected unauthenticated access with HTTP 401. The Cloud Run rollout preserved prior service settings and traffic tags, with the reviewed image and two public-route settings added. No schema or production data changes ran. The rollback revision is `outbound-api-elevation-975b889c`.

### Whole-route discovery rollout — 2026-12-03

- `outbound-api-publicwhole-3bb42bd7` serves all production traffic. Cloud Build `7bbd374b-8603-4015-a814-e793f1dda0aa` applied the discovery filter and its regression test to the exact previous serving source. The existing 16 catalog files matched by hash. The final-image probe searched from all 480 catalog row starts and found 147 distinct whole routes with zero section results.
- The production global control was already enabled when checked. The rollout used the existing control and account preview settings without database writes. Roll back to `outbound-api-publicroutes-8060c3d1` if needed.

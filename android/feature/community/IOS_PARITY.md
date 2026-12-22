# Community iOS parity

## Route finder and import

- iOS reference: `Routes/RouteFinderModeControl.swift`, `Routes/RouteFileImport.swift`, `Routes/RouteImportPreview.swift` and `RouteLinkSharing`. Android counterparts: `planning/RoutePlannerScreen.kt`, `FindRoutesSheet.kt`, `RouteImportSheet.kt` and `RouteImportViewModel.kt`.
- Find and Create keep their current inputs while Import opens a bottom sheet. The alternative Find list and My Routes open the same sheet. Android uses a compact menu at narrow widths or large text sizes. Labels, instructions, field errors and the AI prompt use localized Android resources.
- Android resolves Google Maps and Apple Maps links, expands short links only within the same provider, and uses `POST /v1/routes/rebuild` with ordered coordinates and walking/cycling mode. Android Geocoder resolves readable place descriptions. Apple place ID only links need a name, address or coordinate Android can resolve. Routing and geocoding providers differ from the iOS MapKit implementation.
- Link and file drafts support preview, explicit private Save and GPX export. Back before save leaves the library and existing route attachment unchanged. The existing Android GPX/GeoJSON parser and My Routes store retain the same format and limits.
- Both platforms emit bounded `external_route_planning` open/copy events and link results. Android retains its document picker analytics. Inputs, links, filenames and geometry stay out of telemetry.
- Reference checks: `NavigationInteractionTest#mapFirstImportRebuildsDirectionsAndPreservesCreate` and `#plannedActivityRouteImportPreviewsBeforeSaveAndAttachesOnlyOnUse`. These use synthetic route data and a fixture response. Live provider, real picker and physical device behavior require separate checks.

See [route planning](../../../docs/route-planning.md) for planner and rebuild contracts.

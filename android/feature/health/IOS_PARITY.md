# iOS parity for the private weight journal

## Authority and counterparts

- iOS authority is `Progress/WeighIns/TodayWeighInSheet.swift`, `WeighInView.swift`, `WeighInEditor.swift`, and `WeighInStore.swift`. Android counterparts live in `feature:health/weight`, `core:data/WeighInRepository.kt`, and `core:network/WeighInApi.kt`. The Today and Progress modules expose the entry points through the app shell.

## States and transitions

- Today opens Add weigh-in using the account calendar and measurement preference. Progress provides cached and refreshing history, 30/90-day charts, pagination, entry editing, and recovery for calendar, network, duplicate-date and revision conflicts.
- Android uses CameraX and bundled ML Kit for local camera capture and recognition. Explicit acceptance, manual entry, and optional private photo retention follow the [shared contract](../../../docs/weight-tracking.md).

## Shared resources, accessibility, and analytics

- English and Simplified Chinese copy is generated from the shared catalog. The entry points and editor use localized action names and the shared scale glyph. Analytics use the bounded actions in the shared contract.

## Reference scenarios

- Manual save from Today, history refresh with cached rows, paging, duplicate-date replacement, stale edit/delete, scale suggestion with known/unknown units, declined photo retention, and attached photo view/removal.

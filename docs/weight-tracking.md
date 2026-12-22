# Private weight tracking and measurement photos

Open when changing the iOS weight journal or its shared backend photo transport. Journal entries are private account records. They do not populate training-profile weight, planning, statistics, or Social. The device owns scale text recognition and user confirmation. The server has no scale recognition endpoint.

## Weigh-ins

All paths require account authentication and return `Cache-Control: private, no-store`.

| Method and path | Request and result |
| --- | --- |
| `GET /v1/weigh-ins` | Optional `from`, `to`, `before` in `YYYY-MM-DD`, `limit` 1–100 (default 100). Returns `{entries,nextBefore}`. `from` is inclusive. `to` and `before` are exclusive. Dates sort newest first. `nextBefore` is the last returned date when older results exist, or `null`. |
| `POST /v1/weigh-ins` | `{id,measuredOn,weightGrams,photoUploadId?}` with client UUID. Returns the saved entry with 201, or the existing entry with 200 on an unchanged retry. Returns 409 `weigh_in_create_conflict` if the existing entry differs. |
| `GET /v1/weigh-ins/:id` | Returns the current entry and ETag for recovery after an uncertain save. |
| `PATCH /v1/weigh-ins/:id` | One or more of `{measuredOn,weightGrams,photoUploadId}` with `If-Match: "<revision>"`. Returns the updated entry with 200. An omitted upload ID keeps the photo. An explicit `null` removes it. |
| `DELETE /v1/weigh-ins/:id` | `If-Match: "<revision>"`. Returns 204. |
| `GET /v1/weigh-ins/:id/photo` | Returns the attached owner's JPEG with 200, or 404. |

An entry has `{id,measuredOn,weightGrams,revision,hasPhoto}`. `measuredOn` is the selected date in the account calendar. The server stores a date value and applies no UTC or timezone conversion to the user's label. Each account has at most one entry per date. Grams are whole numbers between 1 and 1,000,000 inclusive. `revision` starts at 1 and advances on each successful edit. Mutations return 409 `day_conflict` for an occupied date, 412 `weigh_in_stale_revision` for a stale revision, 428 `weigh_in_revision_required` for a missing `If-Match`, and 404 `weigh_in_not_found` for a missing or deleted entry. An unavailable or inapplicable photo returns 404 `measurement_photo_not_found` and leaves the entry and any prior photo as they were. After deletion, a technical tombstone retains the account and operation ID to prevent a delayed create retry from restoring the measurement. The date, weight and photo are removed in the same transaction.

## Upload and attach photos

- `POST /v1/media/measurement-photos` takes `{clientPhotoId,purpose,base64}` and returns `{photoId}` with 200. `clientPhotoId` is a client UUID and `purpose` is `scale_reading` or `equipment_display`. Use standard padded base64. The server accepts up to 4 MiB of decoded JPEG, validates actual format and pixels (64–8192 per side and up to 16 million pixels), applies orientation and mirror metadata to pixels, and re-encodes without the original metadata with the long side at most 2,048 pixels. Identity upload throttling allows 30 requests per minute per server instance.
- Stage only after an explicit decision to retain the photo. Repeating a UUID and equivalent normalized JPEG for the same purpose returns the same ID without modifying attached content. A different purpose or image under that UUID returns 409 `measurement_photo_id_conflict`. A staged upload is eligible for attachment for 24 hours. Upload it again if staging expired. Only its owner can attach it, once, to the matching kind of record.
- Equipment evidence uses `PUT /v1/media/equipment-display/:activityId` with `{photoUploadId}` and returns 204. Use `null` to remove. Call after saving the activity. An attachment requires a valid indoor treadmill or stationary bike correction snapshot. The same route accepts `GET` for the owner's attached JPEG. It supports either the canonical activity ID or its client ID for the owning account. An unavailable image returns 404 and an ineligible activity returns 409 `equipment_photo_ineligible`. The existing equipment scanning flow extracts totals separately. Evidence never enters activity Photos or a Social representation.
- JPEGs live in a dedicated account-owned Postgres table following the existing bounded private dog photo pattern. Staging has no read endpoint. Attachment, replacement, and removal are transactional. Activity deletion removes its evidence in the tombstone transaction, and hard activity/account deletion cascades. Reads serve private, non-cacheable JPEGs directly and use no signed links. Later uploads and the recurring `planning:maintenance` command sweep up to 100 expired staged rows per run. Until the sweep deletes them, expired rows are ineligible for attachment and cannot be read.
- Backend mutation analytics emits `weigh_in_mutated` with schema version and only `operation=create|update|delete` for successful non-replayed operations. Diagnostics use bounded operation, status, and error code. Application logs and analytics exclude weights, images, dates, entry and photo IDs, and account identifiers. Equipment evidence attachment and scanning remain independent of activity sharing and workout statistics.

## Migration and verification

Apply the additive `20261221180000_private_weight_tracking` migration before serving the new routes. It adds two tables with account and attachment foreign keys. No reset or backfill is required. Use `npm run db:generate` and `npm run build` from `backend/`. Run `node --test dist/routes/measurements.postgres.test.js` from the same directory to apply the committed migration to disposable Postgres and exercise account isolation, revision/date conflicts, photo binding and cleanup.

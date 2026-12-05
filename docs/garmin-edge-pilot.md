# Garmin App Engine edge pilot

Open to deploy or verify the **disposable delivery probe**, never to enable production imports.

## Boundary and ownership

- Dedicated project: `plainstride-garmin-pilot`; App Engine region `us-central`, Cloud Run region `us-central1`. Production `outbound-494602` is excluded. The coordinator observed production App Engine creation failing with HTTP 409: the `us-central` App Engine location requires Firestore `nam5`, conflicting with the existing regional `us-central1` default Firestore database. Do not migrate/delete production Firestore or retry app creation there for this pilot.
- `backend/garmin-edge-pilot`: independent Node 22 App Engine standard `default` service, F1, minimum 0 / maximum 1 instance. Project firewall must deny by default and allow only the seven Garmin CIDRs exported by `server.mjs`. Firewall applies to the **whole App Engine project**, hence isolation. No special internal, Cron or local bypass.
- `backend/garmin-origin-pilot`: independent Node 22 private Cloud Run `garmin-webhook-pilot`. Only `garmin-edge-pilot` service account receives service-level `roles/run.invoker`. No `allUsers` / `allAuthenticatedUsers` invocation. Keep Cloud Run's invoker IAM check enabled.
- Edge account reads only pinned `garmin-pilot-ingress-v1` secret; origin account `garmin-origin-pilot` reads that same secret through a Cloud Run secret binding. Neither runtime needs database, production resources, OAuth client secrets or Garmin account tokens.
- Origin defaults to an in-memory discard probe: no durable storage, callbacks, import module, retries, AI, app linkage or plan completion. An explicit short-lived capture mode below permits one filtered summary batch to be pulled into the isolated local iOS fixture. A successful response proves only receipt and minimal JSON-envelope validation. Production import remains off; Android is deferred.

## Exact request contract

- HTTPS `POST /webhooks/garmin/activities` only; reject alternate method, query, suffix, content type or encoding. Accept JSON with optional UTF-8 charset, maximum 1 MiB. Oversize gives 413; invalid envelope gives 400. No compressed payloads.
- Trust only the **penultimate** App Engine `X-Forwarded-For` entry, Google Front End's appended connecting client, after checking the last entry is an IP. Earlier entries are arbitrary caller input. IPv4 must match Garmin Activity API v2.1 §4 Push Service's official ranges: `204.77.162.0/23`, `204.77.163.0/24`, `98.199.124.0/23`, `185.132.79.0/24`, `208.65.206.0/23`, `185.207.94.0/23`, `198.233.176.0/24`. IPv6 clients fail closed. Never authorize by User-Agent, Garmin client ID, a client-supplied XFF prefix or shared header.
- The gateway starts only in App Engine standard. The source-check contract depends on GFE ingress; this is not a general-purpose reverse proxy. A developer cannot validate it by locally pretending XFF came from Google.
- Outbound target is one configured HTTPS `*.run.app` URL with the exact same path, no credentials, query, fragment or port. Redirects disabled. Caller headers are discarded. Gateway sets only JSON content type, metadata-issued IAM bearer token (audience = exact service origin) and `x-plainstride-pilot-ingress` with the Secret Manager value.
- Origin verifies that shared header with equal-size SHA-256 digests and `timingSafeEqual`, after Cloud Run IAM. Secret must be 32 random bytes encoded base64url (43 characters); it is not a Garmin webhook signature.
- Origin checks a single `activities` array containing 1–1000 objects with nonempty string `userId` and `summaryId`. It never inspects fitness metrics, timestamps or health fields. Unknown activity fields are discarded. Other feeds are outside this pilot.
- Only exact origin HTTP 200 becomes edge 200; origin 202/redirect/rejection/network failures become 502. No response bodies are propagated. Garmin's documented push window is 30 seconds; outbound calls have 3-second metadata and 10-second forwarding deadlines. This is not a production durable acknowledgement implementation. Successful probe data is intentionally discarded and will not later appear in activity history.
- Operational events contain only `event`, `schema_version`, bounded `result`, HTTP `status`, and accepted activity `count` at the probe. No bodies, credentials, identifiers, metrics or payload dates/times enter application logs. Platform request logs may contain infrastructure metadata; do not add request/header tracing or use a payload in a URL/query.

## Deployment inputs and commands

These are operator commands, not an automatic deployment script. Explicitly select the dedicated project on **every** command. Root coordinator owns project creation/billing, service identities, firewall and portal changes. A free-tier-eligible configuration is not a zero-cost guarantee: Cloud Build/Artifact Registry, Secret Manager, egress and excess usage can bill. No paid load balancer or Cloud Armor is needed.

1. Before exposing App Engine, create its project-wide deny-default firewall with allow rules for exactly the seven CIDRs above. Inspect all rules and ensure no earlier broad allow rule wins. Create the two dedicated runtime service accounts. Generate the random ingress secret without printing it and store version 1 in Secret Manager. Grant each account accessor **on this one secret**, not project-wide. Do not commit a generated secret or real sample.
2. Deploy the private origin from the standalone directory (it has its own Dockerfile; this never uses the production backend image):

```sh
gcloud run deploy garmin-webhook-pilot \
  --project plainstride-garmin-pilot --region us-central1 \
  --source backend/garmin-origin-pilot --no-allow-unauthenticated \
  --service-account garmin-origin-pilot@plainstride-garmin-pilot.iam.gserviceaccount.com \
  --set-secrets PILOT_INGRESS_SECRET=garmin-pilot-ingress-v1:1 \
  --min-instances 0 --max-instances 1 --memory 256Mi --cpu 1 \
  --concurrency 10 --timeout 20s

gcloud run services add-iam-policy-binding garmin-webhook-pilot \
  --project plainstride-garmin-pilot --region us-central1 \
  --member serviceAccount:garmin-edge-pilot@plainstride-garmin-pilot.iam.gserviceaccount.com \
  --role roles/run.invoker

gcloud run services describe garmin-webhook-pilot \
  --project plainstride-garmin-pilot --region us-central1 --format='value(status.url)'
```

3. In `backend/garmin-edge-pilot/app.yaml`, replace `PILOT_ORIGIN_URL` with that exact service URL plus `/webhooks/garmin/activities`. Keep `PILOT_SECRET_VERSION` pinned to `projects/plainstride-garmin-pilot/secrets/garmin-pilot-ingress-v1/versions/1`. No secret value goes into YAML. Identity-token audience is derived from the configured service origin. Gateway reads the secret at startup using its metadata OAuth token and Secret Manager REST; no credential files/keys are required.

```sh
gcloud app deploy backend/garmin-edge-pilot/app.yaml \
  --project plainstride-garmin-pilot --version garmin-pilot-v1

gcloud run services get-iam-policy garmin-webhook-pilot \
  --project plainstride-garmin-pilot --region us-central1

gcloud app firewall-rules list --project plainstride-garmin-pilot
```

First App Engine deployment uses the project's `default` service. Do not change the production backend config, production environment, auth/import flags or Garmin production delivery endpoints. For secret rotation, deploy both services with the same new pinned version; startup caches the old gateway secret until a new version starts.

## Bounded verification and cleanup

```sh
node --test backend/garmin-edge-pilot/pilot.test.mjs
node --test backend/garmin-origin-pilot/capture.test.mjs
```

Focused synthetic checks cover penultimate source selection and official range boundaries; caller-prefix/ingress/IAM/header spoof attempts; HTTP/method/path/content/size rejection; independently denied direct-origin shared-header requests; mocked IAM/secret forwarding into the probe; upstream non-200 and metadata errors; pinned Secret Manager metadata access; and result-only log content. Local handlers do not prove live GFE/firewall/IAM behavior.

After deployment, the operator must record separately:

- Unauthenticated direct-origin POST with synthetic JSON is denied by Cloud Run IAM; adding spoofed XFF or ingress headers cannot change that result.
- Edge POST from an ordinary internet client is denied by the project firewall, including one with a forged Garmin XFF prefix. HTTP requests must not reach the probe.
- Garmin **Data Generator** configured only to the dedicated App Engine endpoint reaches the probe and returns 200, with a result/count-only event. Keep real payloads and portal credentials out of Git, chat and logs. Confirm real GFE appended header behavior without logging raw headers. No Data Generator success means live delivery is still unverified.
- Cloud Run invoker policy names only the edge runtime identity (besides administrative principals); gateway secret accessor scope and absence of DB roles are checked. Production import flags remain off.

To stop: remove/hold the Garmin test notification endpoint first, set App Engine firewall to deny all, stop serving/delete pilot App Engine versions as supported, then delete the isolated Run service and secret after retaining only nonpersonal result evidence. The App Engine default service's final serving version may require deleting the dedicated project to remove completely. Do not delete or modify production resources. Never reuse this discard probe as a production importer.

## Optional one-shot iOS history canary

- Engineering brief: verified Garmin edge -> IAM/private origin -> one exact provider identity's bounded in-memory RUNNING summaries -> authenticated one-shot local file -> existing canonical local importer -> existing isolated iOS history test. Preserve source authentication, result-only diagnostics and production flags. No new iOS history store or upload route. This verifies isolated history rendering, not Bruce's production account history or the full production no-AI boundary.
- Configure **only the private origin** with `PILOT_CAPTURE_ENABLED=true`, `PILOT_CAPTURE_PROVIDER_SHA256` (lowercase SHA-256 of the exact UTF-8 linked Garmin `userId`, computed privately), `PILOT_CAPTURE_PULL_SECRET` (independent random base64url, 43–128 characters, Secret Manager binding), and `PILOT_CAPTURE_EXPIRES_AT` (absolute ISO8601 UTC timestamp). Expiry must be after startup and at most one hour away. Disabled mode with partial capture configuration, reused ingress secret, malformed digest, or expired/overlong window fails startup. Retain the existing ingress secret and all IAM/source restrictions.
- Optional exact synthetic test-name filter: set `PILOT_CAPTURE_ACTIVITY_NAME_SHA256` to lowercase SHA-256 of the exact UTF-8 `activityName`. Missing or differing names are discarded when configured; no fallback weakens the filter. This field also requires explicit capture enablement and valid digest syntax. If the manual feed omits the name, leave this optional filter unset only after reviewing the account-only capture scope; the provider digest is always mandatory.
- The existing exact webhook path accepts official `manuallyUpdatedActivities` envelopes **only when bounded capture is configured** (Activity API 2.1 §§4.1/6.2). These represent activities manually created or updated in Connect, separate from ordinary recorded `activities`. A request must contain exactly one supported list key; details/files and mixed envelopes remain rejected. Pull normalizes either supported summary category to `{activities:[…]}` for the existing isolated importer, retaining only its scalar field allowlist. This does not implement production manual-update reconciliation or change production feed configuration. Discard-only mode continues accepting only `activities`.
- Capture the first matching RUNNING batch only, at most 100 summaries and within the existing 1 MiB request cap. Other identities and sports are discarded. Only scalar fields consumed by the canonical summary importer are retained; unknown fields, nested values, routes and samples are discarded. Replay cannot overwrite the held batch. Absolute expiry clears it; restart loses it. This is a disposable sample, never a durable acknowledgment or production importer.
- The operator calls exact `POST /pilot/sample` directly on the private Cloud Run origin, with both its Cloud Run IAM `Authorization: Bearer …` and separate `x-plainstride-pilot-pull` header. The edge does not expose or forward this route. Wrong pull secret gives 403; no matching sample yet gives 409; disabled/expired/already-consumed capture gives 404. Successful 200 returns `{activities:[…]}` with `Cache-Control: no-store`, clears memory and permanently consumes capture for that process. All HTTP 200 responses to webhook pushes still mean probe receipt only. Use one origin instance, one active revision and a timely pull; multiple processes/revisions do not share memory or consumption state.
- Read identity and secret values from private local files or Secret Manager; never place them in chat, URLs, shell arguments, Git, logs or screenshot evidence. Store the pulled JSON in a private mode-0600 file outside the repository. A successful pull is destructive: do not print its response; write it directly to that file. Clear the capture config and retire the capturing revision after the pull or expiry.
- Feed that exact private file into `node backend/scripts/garmin-activity-local.mjs /private/path/live-pilot-sample.json` after `npm run build --prefix backend`. This creates an ephemeral loopback PostgreSQL and API; it has no production credentials or AI orchestration. Follow `docs/garmin-integration.md` local iOS fixture instructions and run only `GarminActivityImportUITests/testCanonicalGarminImportAppearsInHistoryAndDetailAfterRelaunch` on an isolated simulator, setting the private fixture token through the existing test mechanism and `OUTBOUND_GARMIN_UI_TITLE` to the captured activity name (or `Garmin Run` when absent). No sample identity/summary transformations are needed. Retain result-only evidence and delete the private JSON when no longer needed.
- Do not enable `GARMIN_AI_BOUNDARY_VERIFIED`, production import, scheduler, or broad account rollout based on this canary. Real production history still requires the downstream privacy audit and rollout checks in `docs/garmin-integration.md`.

## Production canary forwarding

This is an explicit production importer mode, separate from the disposable probe/capture. It requires Bruce's owner-only authorization and the [production canary contract](garmin-integration.md#owner-only-production-canary-exception-december-2026). The capture origin must never receive production DB access or become the importer.

- Deploy the reviewed edge source with `GARMIN_PRODUCTION_GATEWAY_ENABLED=true`, `GARMIN_PRODUCTION_ORIGIN_URL=https://<private-receiver>.run.app/webhooks/garmin/activities`, and `GARMIN_PRODUCTION_SECRET_VERSION=projects/<project>/secrets/<production-ingress-secret>/versions/<pinned-number>`. Use the existing dedicated App Engine project/firewall because production Firestore prevents creating a compatible App Engine app in the production project. Production-prefixed config without explicit enablement fails startup; probe defaults remain unchanged.
- Origin is the new **private production backend receiver**, not `garmin-webhook-pilot`. Grant only the edge runtime service account service-level `roles/run.invoker`; bind the same pinned secret on receiver as `GARMIN_INGRESS_SECRET`. Cross-project invoker grants are permitted; do not grant the edge database/OAuth access or broad project permissions. Secret accessor grants remain restricted to that secret.
- Production mode forwards only exact HTTPS POST `/webhooks/garmin/activities`, `/webhooks/garmin/deregistrations`, `/webhooks/garmin/user-permissions` to the same configured service origin. Garmin portal categories map to these routes. Caller headers are discarded; fresh metadata IAM token plus `x-plainstride-garmin-ingress` replace all caller authorization/ingress values. No `/process`, account OAuth, capture-pull, query, suffix, arbitrary origin or redirect is forwarded. Existing penultimate-GFE source checks, seven official ranges, uncompressed JSON/size caps and forwarding deadlines remain unchanged.
- Keep production and probe secrets separate. Deploy the private receiver and verify source/IAM rejection before switching portal destinations or edge traffic. Retire the capture configuration/version after its bounded work. Scheduler invokes a restricted Cloud Run drain Job through Google APIs, never the source-filtered Garmin edge; see the integration contract.
- Local focused tests include production path/header forwarding and rejection, but cannot prove live GFE, IAM, firewall, provider delivery or production persistence. Record those outcomes separately; source alone does not complete the canary.

## Primary references

- [App Engine request headers](https://docs.cloud.google.com/appengine/docs/standard/reference/request-headers): GFE appends client and forwarding-rule IPs; earlier XFF entries are unverified; HTTPS protocol header semantics.
- [App Engine firewall](https://cloud.google.com/appengine/docs/standard/creating-firewalls): project firewall and priority/default rules.
- [App Engine Node app.yaml](https://cloud.google.com/appengine/docs/standard/nodejs/config/appref): F1, runtime identity and automatic scaling settings.
- [Cloud Run service authentication](https://docs.cloud.google.com/run/docs/authenticating/service-to-service): service-level invoker identity and metadata ID-token audience.
- [Secret Manager version access](https://docs.cloud.google.com/secret-manager/docs/access-secret-version): REST access and secret-scoped accessor role.
- Garmin Activity API v2.1, approved partner PDF, §4 (Push Service, official source ranges, retry/timeout) and §4.1 (activities envelope). Partner content stays outside Git; obtain the current approved document from the Garmin developer portal before changing the ranges. Public overview: [Garmin Activity API](https://developer.garmin.com/gc-developer-program/activity-api/).

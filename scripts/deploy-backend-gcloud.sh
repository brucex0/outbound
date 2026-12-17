#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  cat <<'USAGE'
Usage: ./scripts/deploy-backend-gcloud.sh [extra gcloud run deploy flags]

Deploys backend/ to Cloud Run using the Outbound defaults.

Environment overrides:
  PROJECT_ID              default: outbound-494602
  GCLOUD_ACCOUNT          default: bruce.xia74@gmail.com
  REGION                  default: us-central1
  SERVICE                 default: outbound-api
  RUNTIME_SERVICE_ACCOUNT default: outbound-api-runtime@PROJECT_ID.iam.gserviceaccount.com
  APPLE_CLIENT_ID         default: plainstride.outbound
  APPLE_TEAM_ID           default: WT54K7D7VH
  APPLE_KEY_ID            default: 8Z4P665DD3
  AUTH_ACCESS_KEY_ID      default: production-v1
  GOOGLE_AUTH_CLIENT_IDS  default: production Google OAuth client
  REWARDS_ADMIN_EMAILS    verified account allowlist; defaults to GCLOUD_ACCOUNT in production
  REWARDS_ADMIN_GOOGLE_CLIENT_ID OAuth web client used by the same-origin admin portal; production default is Plainstride's web/server client
  IOS_APP_STORE_URL       default: Plainstride's direct App Store listing
  ANDROID_PACKAGE_NAME    default: com.plainstride.outbound
  ANDROID_SHA256_CERT_FINGERPRINTS comma-separated App Link signing fingerprints
  CLOUD_SQL_INSTANCE      default: PROJECT_ID:REGION:outbound-db
  CLOUD_RUN_CONCURRENCY   default: 100
  CLOUD_RUN_MIN_INSTANCES default: 1 for production; 0 otherwise
  CLOUD_RUN_MAX_INSTANCES default: 3 for production; 1 otherwise
  GROUP_MEMBER_LIMIT      default: 6; snapshotted on newly created Groups (2-100)
  LIVE_COACH_SERVER_AUDIO_MODE default: dynamic for production; disabled otherwise
  LIVE_COACH_ACCESS_MODE       default: founding_trial for production; open_beta otherwise
  LIVE_COACH_CONFIG_VERSION    default: 2 for production; 1 otherwise
  LIVE_COACH_CATALOG_VERSION   default: 2026-10-22.1
  LIVE_COACH_ENABLED_LOCALES   default: en,zh-Hans
  LIVE_COACH_ENABLED_PERSONAS  default: supportive,focused product IDs
  LIVE_COACH_ENABLED_VOICE_PROFILES default: one female and one male product voice ID
  LIVE_COACH_DYNAMIC_ROLLOUT_PERCENT default: 100 for production; 0 otherwise
  LIVE_COACH_FOUNDING_USER_LIMIT default: 1000
  LIVE_COACH_TRIAL_RUN_LIMIT      default: 3
  LIVE_COACH_PAID_MODE_READY      default: false; set true only after RevenueCat launch setup
  LIVE_COACH_CUE_VALIDITY_MILLISECONDS default: 5000
  LIVE_COACH_PROVIDER_DEADLINE_MILLISECONDS default: 1500
  LIVE_COACH_PLANNER_ENABLED  default: true for production; false otherwise
  APP_AI_MODEL                 default: gpt-6-luna for production; gemini-3.8-flash otherwise
  GEMINI_LIVE_COACH_PLANNER_MODEL default: gpt-6-luna for production; gemini-3.8-flash otherwise
  GEMINI_VERTEX_PROJECT_ID    default: PROJECT_ID
  GEMINI_VERTEX_LOCATION      default: global
  AI_PLANNING_ENABLED         default: true for production; false otherwise (kill switch)
  AI_FALLBACK_VALIDATED       default: false; enable only after workload validation
  OPENAI_API_KEY_SECRET       default: outbound-openai-api-key for production; required for configured GPT models
  ROUTE_FINDER_CURSOR_SECRET_NAME default: outbound-route-finder-cursor-secret; stable >=32 character Secret Manager value required
  RACE_CATALOG_STORAGE_BUCKET optional dedicated PRIVATE immutable catalog object bucket; omitted preserves existing binding
  ORS_API_KEY_SECRET          optional Secret Manager secret name; preserves the existing binding when omitted
  ORS_API_BASE_URL            optional provider URL; preserves the existing value when omitted
  ROUTE_HYBRID_ENABLED        optional true/false; omitted preserves existing configuration
  ROUTE_ENRICHMENT_ENABLED    optional true/false for established trails/OSM evidence; default false
  TRAIL_ROUTER_BASE_URL       optional origin (adapter appends /ors/experimentalroutes)
  WAYMARKED_API_BASE_URL      optional approved API root; empty explicitly disables it
  ROUTE_OSM_STORE_DIR         optional mounted/container regional topology directory
  PUBLIC_ROUTE_CATALOG_DIR   optional mounted/container compiled public route catalog directory
  PUBLIC_ROUTE_PREVIEW_USER_IDS optional comma-separated internal account IDs; empty removes preview access
  MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS optional independent map-first preview IDs; empty removes preview access
  ROUTE_OSM_GCS_BUCKET        optional topology bucket to mount read-only at ROUTE_OSM_STORE_DIR
  ROUTE_OSM_GCS_PREFIX        optional prefix inside topology bucket (no leading/trailing slash)
  AI_FALLBACK_MODEL           default: gemini-3.6-flash (inactive until validated)
  AI_PLANNING_MODEL           default: gemini-3.8-flash
  AI_PLANNING_DEADLINE_MILLISECONDS default: 20000
  GEMINI_LIVE_COACH_PLANNER_DEADLINE_MILLISECONDS default: 45000
  LIVE_COACH_AUDIO_PACK_PUBLISHED default: true for production; false otherwise
  LIVE_COACH_AUDIO_MANIFEST_URL defaults to the approved production pack in production
  LIVE_COACH_AUDIO_ASSET_BASE_URL defaults to the approved production pack in production
  GOOGLE_CLOUD_TTS_ENABLED     default: true
  GOOGLE_CLOUD_TTS_API_ENDPOINT default: us-texttospeech.googleapis.com
  GOOGLE_CLOUD_TTS_ENDPOINT_KEY default: google-cloud-tts-us
  GOOGLE_CLOUD_TTS_DEPLOYMENT_REGION default: us
  GOOGLE_CLOUD_TTS_MODEL       optional override; default: chirp3-hd
  GOOGLE_CLOUD_TTS_VOICE_MAP   optional override; default: approved female/male Chirp 3 HD map
  ALIBABA_AI_ENABLED           default: false
  AI_ROUTE_POLICY_VERSION      default: 2 for production; 1 otherwise
  ALIBABA_AI_ENDPOINT_KEY      default: alibaba-sg-ws-i638drcm5lthrc29
  ALIBABA_AI_DEPLOYMENT_REGION default: ap-southeast-1
  ALIBABA_AI_BASE_URL          default: approved Singapore workspace compatible-mode/v1 URL
  ALIBABA_LIVE_COACH_MODEL     optional override; default: qwen3-omni-flash-2025-12-01
  ALIBABA_TTS_BASE_URL         optional override; defaults to the workspace api/v1 URL
  ALIBABA_FIXED_AUDIO_MODEL    optional override; default: qwen3-tts-instruct-flash-2026-01-26
  ALIBABA_LIVE_COACH_VOICE_MAP optional legacy override; default: approved female/male locale map
  ALIBABA_AI_API_KEY_SECRET    used only when ALIBABA_AI_ENABLED=true
  SOURCE_DIR              default: backend
  GCLOUD_BIN              default: $HOME/google-cloud-sdk/bin/gcloud, then PATH
  NPM_BIN                 optional npm path
  NODE_BIN                optional node path for TypeScript fallback
  RUN_LOCAL_BUILD=0       skip local build before deploy
  RUN_SCHEMA_SYNC=0       skip pinning and executing the production schema job
  SCHEMA_JOB              default: outbound-db-push
  RUN_HEALTH_CHECK=0      skip /health check after deploy
  HEALTH_CHECK_RETRIES    default: 5 retries after the first attempt
  HEALTH_CHECK_RETRY_DELAY_SECONDS default: 5
  ALLOW_DIRTY_BACKEND=1   allow deploy with uncommitted backend changes
  QUIET=0                 allow interactive gcloud prompts

Examples:
  ./scripts/deploy-backend-gcloud.sh
  RUN_LOCAL_BUILD=0 ./scripts/deploy-backend-gcloud.sh
  ./scripts/deploy-backend-gcloud.sh --revision-suffix=manual-test
USAGE
  exit 0
fi

PROJECT_ID="${PROJECT_ID:-outbound-494602}"
GCLOUD_ACCOUNT="${GCLOUD_ACCOUNT:-bruce.xia74@gmail.com}"
REGION="${REGION:-us-central1}"
SERVICE="${SERVICE:-outbound-api}"
if [[ "$PROJECT_ID" == "outbound-494602" && "$SERVICE" == "outbound-api" ]]; then
  production_profile=1
else
  production_profile=0
fi
if [[ "$production_profile" == "1" ]]; then
  default_min_instances=1
  default_max_instances=3
  default_live_coach_mode=dynamic
  default_live_coach_access=founding_trial
  default_live_coach_config_version=2
  default_live_coach_rollout_percent=100
  default_live_coach_planner_enabled=true
  default_app_ai_model=gpt-6-luna
  default_coach_ai_model=gpt-6-luna
  default_openai_secret=outbound-openai-api-key
  default_ai_planning_enabled=true
  default_live_coach_pack_published=true
  default_live_coach_manifest_url="https://storage.googleapis.com/outbound-494602-live-coach-audio/live-coach/2026-10-22.1/manifest.json"
  default_live_coach_asset_base_url="https://storage.googleapis.com/outbound-494602-live-coach-audio/live-coach/2026-10-22.1/assets"
  default_ai_route_policy_version=2
  default_rewards_admin_emails="$GCLOUD_ACCOUNT"
  default_rewards_admin_google_client_id="186140050970-9modifn0lqrpgvm62udhnjap2m1pk7cm.apps.googleusercontent.com"
else
  default_min_instances=0
  default_max_instances=1
  default_live_coach_mode=disabled
  default_live_coach_access=open_beta
  default_live_coach_config_version=1
  default_live_coach_rollout_percent=0
  default_live_coach_planner_enabled=false
  default_app_ai_model=gemini-3.8-flash
  default_coach_ai_model=gemini-3.8-flash
  default_openai_secret=""
  default_ai_planning_enabled=false
  default_live_coach_pack_published=false
  default_live_coach_manifest_url=""
  default_live_coach_asset_base_url=""
  default_ai_route_policy_version=1
  default_rewards_admin_emails=""
  default_rewards_admin_google_client_id=""
fi
RUNTIME_SERVICE_ACCOUNT="${RUNTIME_SERVICE_ACCOUNT:-outbound-api-runtime@$PROJECT_ID.iam.gserviceaccount.com}"
APPLE_CLIENT_ID="${APPLE_CLIENT_ID:-plainstride.outbound}"
APPLE_TEAM_ID="${APPLE_TEAM_ID:-WT54K7D7VH}"
APPLE_KEY_ID="${APPLE_KEY_ID:-8Z4P665DD3}"
AUTH_ACCESS_KEY_ID="${AUTH_ACCESS_KEY_ID:-production-v1}"
GOOGLE_AUTH_CLIENT_IDS="${GOOGLE_AUTH_CLIENT_IDS:-186140050970-8ft54ba43tqp5pvha14o1uu8tlvg274k.apps.googleusercontent.com,186140050970-9modifn0lqrpgvm62udhnjap2m1pk7cm.apps.googleusercontent.com}"
REWARDS_ADMIN_EMAILS="${REWARDS_ADMIN_EMAILS-$default_rewards_admin_emails}"
REWARDS_ADMIN_GOOGLE_CLIENT_ID="${REWARDS_ADMIN_GOOGLE_CLIENT_ID-$default_rewards_admin_google_client_id}"
IOS_APP_STORE_URL="${IOS_APP_STORE_URL:-https://apps.apple.com/us/app/plainstride/id6800191455}"
ANDROID_PACKAGE_NAME="${ANDROID_PACKAGE_NAME:-com.plainstride.outbound}"
ANDROID_SHA256_CERT_FINGERPRINTS="${ANDROID_SHA256_CERT_FINGERPRINTS:-}"
CLOUD_SQL_INSTANCE="${CLOUD_SQL_INSTANCE:-$PROJECT_ID:$REGION:outbound-db}"
CLOUD_RUN_CONCURRENCY="${CLOUD_RUN_CONCURRENCY:-100}"
CLOUD_RUN_MIN_INSTANCES="${CLOUD_RUN_MIN_INSTANCES:-$default_min_instances}"
CLOUD_RUN_MAX_INSTANCES="${CLOUD_RUN_MAX_INSTANCES:-$default_max_instances}"
GROUP_MEMBER_LIMIT="${GROUP_MEMBER_LIMIT:-6}"
LIVE_COACH_SERVER_AUDIO_MODE="${LIVE_COACH_SERVER_AUDIO_MODE:-$default_live_coach_mode}"
LIVE_COACH_ACCESS_MODE="${LIVE_COACH_ACCESS_MODE:-$default_live_coach_access}"
LIVE_COACH_CONFIG_VERSION="${LIVE_COACH_CONFIG_VERSION:-$default_live_coach_config_version}"
LIVE_COACH_CATALOG_VERSION="${LIVE_COACH_CATALOG_VERSION:-2026-10-22.1}"
LIVE_COACH_ENABLED_LOCALES="${LIVE_COACH_ENABLED_LOCALES:-en,zh-Hans}"
LIVE_COACH_ENABLED_PERSONAS="${LIVE_COACH_ENABLED_PERSONAS:-plainstride_supportive_v1,plainstride_focused_v1}"
LIVE_COACH_ENABLED_VOICE_PROFILES="${LIVE_COACH_ENABLED_VOICE_PROFILES:-plainstride_warm_1,plainstride_clear_1}"
LIVE_COACH_DYNAMIC_ROLLOUT_PERCENT="${LIVE_COACH_DYNAMIC_ROLLOUT_PERCENT:-$default_live_coach_rollout_percent}"
LIVE_COACH_FOUNDING_USER_LIMIT="${LIVE_COACH_FOUNDING_USER_LIMIT:-1000}"
LIVE_COACH_TRIAL_RUN_LIMIT="${LIVE_COACH_TRIAL_RUN_LIMIT:-3}"
LIVE_COACH_PAID_MODE_READY="${LIVE_COACH_PAID_MODE_READY:-false}"
LIVE_COACH_CUE_VALIDITY_MILLISECONDS="${LIVE_COACH_CUE_VALIDITY_MILLISECONDS:-5000}"
LIVE_COACH_PROVIDER_DEADLINE_MILLISECONDS="${LIVE_COACH_PROVIDER_DEADLINE_MILLISECONDS:-1500}"
LIVE_COACH_PLANNER_ENABLED="${LIVE_COACH_PLANNER_ENABLED:-$default_live_coach_planner_enabled}"
GEMINI_LIVE_COACH_PLANNER_MODEL="${GEMINI_LIVE_COACH_PLANNER_MODEL:-$default_coach_ai_model}"
GEMINI_VERTEX_PROJECT_ID="${GEMINI_VERTEX_PROJECT_ID:-$PROJECT_ID}"
GEMINI_VERTEX_LOCATION="${GEMINI_VERTEX_LOCATION:-global}"
AI_PLANNING_ENABLED="${AI_PLANNING_ENABLED:-$default_ai_planning_enabled}"
APP_AI_MODEL="${APP_AI_MODEL:-$default_app_ai_model}"
AI_FALLBACK_VALIDATED="${AI_FALLBACK_VALIDATED:-false}"
AI_FALLBACK_MODEL="${AI_FALLBACK_MODEL:-gemini-3.6-flash}"
OPENAI_API_KEY_SECRET="${OPENAI_API_KEY_SECRET:-$default_openai_secret}"
ORS_API_KEY_SECRET="${ORS_API_KEY_SECRET:-}"
ORS_API_BASE_URL="${ORS_API_BASE_URL:-}"
AI_PLANNING_MODEL="${AI_PLANNING_MODEL:-gemini-3.8-flash}"
AI_PLANNING_DEADLINE_MILLISECONDS="${AI_PLANNING_DEADLINE_MILLISECONDS:-20000}"
GEMINI_LIVE_COACH_PLANNER_DEADLINE_MILLISECONDS="${GEMINI_LIVE_COACH_PLANNER_DEADLINE_MILLISECONDS:-45000}"
LIVE_COACH_AUDIO_PACK_PUBLISHED="${LIVE_COACH_AUDIO_PACK_PUBLISHED:-$default_live_coach_pack_published}"
LIVE_COACH_AUDIO_MANIFEST_URL="${LIVE_COACH_AUDIO_MANIFEST_URL:-$default_live_coach_manifest_url}"
LIVE_COACH_AUDIO_ASSET_BASE_URL="${LIVE_COACH_AUDIO_ASSET_BASE_URL:-$default_live_coach_asset_base_url}"
GOOGLE_CLOUD_TTS_ENABLED="${GOOGLE_CLOUD_TTS_ENABLED:-true}"
GOOGLE_CLOUD_TTS_API_ENDPOINT="${GOOGLE_CLOUD_TTS_API_ENDPOINT:-us-texttospeech.googleapis.com}"
GOOGLE_CLOUD_TTS_ENDPOINT_KEY="${GOOGLE_CLOUD_TTS_ENDPOINT_KEY:-google-cloud-tts-us}"
GOOGLE_CLOUD_TTS_DEPLOYMENT_REGION="${GOOGLE_CLOUD_TTS_DEPLOYMENT_REGION:-us}"
GOOGLE_CLOUD_TTS_MODEL="${GOOGLE_CLOUD_TTS_MODEL:-}"
GOOGLE_CLOUD_TTS_VOICE_MAP="${GOOGLE_CLOUD_TTS_VOICE_MAP:-}"
ALIBABA_AI_ENABLED="${ALIBABA_AI_ENABLED:-false}"
AI_ROUTE_POLICY_VERSION="${AI_ROUTE_POLICY_VERSION:-$default_ai_route_policy_version}"
ALIBABA_AI_ENDPOINT_KEY="${ALIBABA_AI_ENDPOINT_KEY:-alibaba-sg-ws-i638drcm5lthrc29}"
ALIBABA_AI_DEPLOYMENT_REGION="${ALIBABA_AI_DEPLOYMENT_REGION:-ap-southeast-1}"
ALIBABA_AI_BASE_URL="${ALIBABA_AI_BASE_URL:-https://ws-i638drcm5lthrc29.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1}"
ALIBABA_LIVE_COACH_MODEL="${ALIBABA_LIVE_COACH_MODEL:-}"
ALIBABA_TTS_BASE_URL="${ALIBABA_TTS_BASE_URL:-}"
ALIBABA_FIXED_AUDIO_MODEL="${ALIBABA_FIXED_AUDIO_MODEL:-}"
ALIBABA_LIVE_COACH_VOICE_MAP="${ALIBABA_LIVE_COACH_VOICE_MAP:-}"
ALIBABA_AI_API_KEY_SECRET="${ALIBABA_AI_API_KEY_SECRET:-outbound-alibaba-ai-api-key}"
SOURCE_DIR="${SOURCE_DIR:-backend}"
GCLOUD_BIN="${GCLOUD_BIN:-$HOME/google-cloud-sdk/bin/gcloud}"
NPM_BIN="${NPM_BIN:-}"
NODE_BIN="${NODE_BIN:-}"
RUN_LOCAL_BUILD="${RUN_LOCAL_BUILD:-1}"
RUN_SCHEMA_SYNC="${RUN_SCHEMA_SYNC:-$production_profile}"
SCHEMA_JOB="${SCHEMA_JOB:-outbound-db-push}"
RUN_HEALTH_CHECK="${RUN_HEALTH_CHECK:-1}"
HEALTH_CHECK_RETRIES="${HEALTH_CHECK_RETRIES:-5}"
HEALTH_CHECK_RETRY_DELAY_SECONDS="${HEALTH_CHECK_RETRY_DELAY_SECONDS:-5}"
ALLOW_DIRTY_BACKEND="${ALLOW_DIRTY_BACKEND:-0}"
QUIET="${QUIET:-1}"

if [[ ! -x "$GCLOUD_BIN" ]]; then
  if command -v gcloud >/dev/null 2>&1; then
    GCLOUD_BIN="$(command -v gcloud)"
  else
    echo "gcloud was not found. Set GCLOUD_BIN=/path/to/gcloud or install the Google Cloud SDK." >&2
    exit 1
  fi
fi

if [[ ! -d "$SOURCE_DIR" ]]; then
  echo "Source directory '$SOURCE_DIR' does not exist." >&2
  exit 1
fi

if [[ "$ALLOW_DIRTY_BACKEND" != "1" ]] && [[ -n "$(git status --short -- "$SOURCE_DIR")" ]]; then
  echo "Backend has uncommitted changes. Commit them, or rerun with ALLOW_DIRTY_BACKEND=1." >&2
  git status --short -- "$SOURCE_DIR" >&2
  exit 1
fi

if [[ "$RUN_LOCAL_BUILD" != "0" ]]; then
  pushd "$SOURCE_DIR" >/dev/null
  if [[ -z "$NPM_BIN" ]] && command -v npm >/dev/null 2>&1; then
    NPM_BIN="$(command -v npm)"
  fi
  if [[ -n "$NPM_BIN" ]]; then
    if [[ ! -d node_modules ]]; then
      "$NPM_BIN" ci
    fi
    "$NPM_BIN" run build
  else
    if [[ -z "$NODE_BIN" ]] && command -v node >/dev/null 2>&1; then
      NODE_BIN="$(command -v node)"
    fi
    if [[ -z "$NODE_BIN" || ! -x node_modules/typescript/bin/tsc ]]; then
      echo "npm was not found, and the local TypeScript fallback is unavailable." >&2
      echo "Install dependencies with npm ci, set NPM_BIN, or rerun with RUN_LOCAL_BUILD=0." >&2
      exit 1
    fi
    "$NODE_BIN" node_modules/typescript/bin/tsc -p tsconfig.json
  fi
  popd >/dev/null
fi

secret_bindings=(
  "ROUTE_FINDER_CURSOR_SECRET=${ROUTE_FINDER_CURSOR_SECRET_NAME:-outbound-route-finder-cursor-secret}:latest"
  "DATABASE_URL=outbound-database-url:latest"
  "APP_AI_KEY=outbound-app-ai-key:latest"
  "RESEND_API_KEY=outbound-resend-api-key:latest"
  "APPLE_PRIVATE_KEY=outbound-apple-private-key:latest"
  "AUTH_ACCESS_PRIVATE_KEY=outbound-auth-access-private-key:latest"
  "AUTH_ACCESS_PUBLIC_KEYS=outbound-auth-access-public-keys:latest"
)
if [[ "$ALIBABA_AI_ENABLED" == "true" && -n "$ALIBABA_AI_API_KEY_SECRET" ]]; then
  secret_bindings+=("ALIBABA_AI_API_KEY=$ALIBABA_AI_API_KEY_SECRET:latest")
fi
if [[ -n "$ORS_API_KEY_SECRET" ]]; then
  secret_bindings+=("ORS_API_KEY=$ORS_API_KEY_SECRET:latest")
fi
uses_openai=0
for configured_model in "$APP_AI_MODEL" "$GEMINI_LIVE_COACH_PLANNER_MODEL" "$AI_PLANNING_MODEL"; do
  if [[ "$configured_model" == gpt-* ]]; then uses_openai=1; fi
done
if [[ "$AI_FALLBACK_VALIDATED" == "true" && "$AI_FALLBACK_MODEL" == gpt-* ]]; then uses_openai=1; fi
if [[ "$uses_openai" == "1" ]]; then
  if [[ -z "$OPENAI_API_KEY_SECRET" ]]; then
    echo "Configured GPT models require OPENAI_API_KEY_SECRET (a Secret Manager reference)." >&2
    exit 1
  fi
  secret_bindings+=("OPENAI_API_KEY=$OPENAI_API_KEY_SECRET:latest")
fi
secret_vars="$(IFS=,; echo "${secret_bindings[*]}")"

environment_bindings=(
  "FEEDBACK_EMAIL_FROM=Plainstride <info@plainstride.com>"
  "APPLE_CLIENT_ID=$APPLE_CLIENT_ID"
  "APPLE_TEAM_ID=$APPLE_TEAM_ID"
  "APPLE_KEY_ID=$APPLE_KEY_ID"
  "AUTH_ACCESS_KEY_ID=$AUTH_ACCESS_KEY_ID"
  "GOOGLE_AUTH_CLIENT_IDS=$GOOGLE_AUTH_CLIENT_IDS"
  "REWARDS_ADMIN_EMAILS=$REWARDS_ADMIN_EMAILS"
  "REWARDS_ADMIN_GOOGLE_CLIENT_ID=$REWARDS_ADMIN_GOOGLE_CLIENT_ID"
  "AUTH_ACCEPT_LEGACY_FIREBASE=true"
  "IOS_APP_STORE_URL=$IOS_APP_STORE_URL"
  "GROUP_MEMBER_LIMIT=$GROUP_MEMBER_LIMIT"
  "LIVE_COACH_SERVER_AUDIO_MODE=$LIVE_COACH_SERVER_AUDIO_MODE"
  "LIVE_COACH_ACCESS_MODE=$LIVE_COACH_ACCESS_MODE"
  "LIVE_COACH_CONFIG_VERSION=$LIVE_COACH_CONFIG_VERSION"
  "LIVE_COACH_CATALOG_VERSION=$LIVE_COACH_CATALOG_VERSION"
  "LIVE_COACH_ENABLED_LOCALES=$LIVE_COACH_ENABLED_LOCALES"
  "LIVE_COACH_ENABLED_PERSONAS=$LIVE_COACH_ENABLED_PERSONAS"
  "LIVE_COACH_ENABLED_VOICE_PROFILES=$LIVE_COACH_ENABLED_VOICE_PROFILES"
  "LIVE_COACH_DYNAMIC_ROLLOUT_PERCENT=$LIVE_COACH_DYNAMIC_ROLLOUT_PERCENT"
  "LIVE_COACH_FOUNDING_USER_LIMIT=$LIVE_COACH_FOUNDING_USER_LIMIT"
  "LIVE_COACH_TRIAL_RUN_LIMIT=$LIVE_COACH_TRIAL_RUN_LIMIT"
  "LIVE_COACH_PAID_MODE_READY=$LIVE_COACH_PAID_MODE_READY"
  "LIVE_COACH_CUE_VALIDITY_MILLISECONDS=$LIVE_COACH_CUE_VALIDITY_MILLISECONDS"
  "LIVE_COACH_PROVIDER_DEADLINE_MILLISECONDS=$LIVE_COACH_PROVIDER_DEADLINE_MILLISECONDS"
  "LIVE_COACH_PLANNER_ENABLED=$LIVE_COACH_PLANNER_ENABLED"
  "GEMINI_LIVE_COACH_PLANNER_MODEL=$GEMINI_LIVE_COACH_PLANNER_MODEL"
  "GEMINI_VERTEX_PROJECT_ID=$GEMINI_VERTEX_PROJECT_ID"
  "GEMINI_VERTEX_LOCATION=$GEMINI_VERTEX_LOCATION"
  "AI_PLANNING_ENABLED=$AI_PLANNING_ENABLED"
  "APP_AI_MODEL=$APP_AI_MODEL"
  "AI_FALLBACK_VALIDATED=$AI_FALLBACK_VALIDATED"
  "AI_FALLBACK_MODEL=$AI_FALLBACK_MODEL"
  "AI_PLANNING_MODEL=$AI_PLANNING_MODEL"
  "AI_PLANNING_DEADLINE_MILLISECONDS=$AI_PLANNING_DEADLINE_MILLISECONDS"
  "GEMINI_LIVE_COACH_PLANNER_DEADLINE_MILLISECONDS=$GEMINI_LIVE_COACH_PLANNER_DEADLINE_MILLISECONDS"
  "LIVE_COACH_AUDIO_PACK_PUBLISHED=$LIVE_COACH_AUDIO_PACK_PUBLISHED"
  "GOOGLE_CLOUD_TTS_ENABLED=$GOOGLE_CLOUD_TTS_ENABLED"
  "GOOGLE_CLOUD_TTS_API_ENDPOINT=$GOOGLE_CLOUD_TTS_API_ENDPOINT"
  "GOOGLE_CLOUD_TTS_ENDPOINT_KEY=$GOOGLE_CLOUD_TTS_ENDPOINT_KEY"
  "GOOGLE_CLOUD_TTS_DEPLOYMENT_REGION=$GOOGLE_CLOUD_TTS_DEPLOYMENT_REGION"
  "ALIBABA_AI_ENABLED=$ALIBABA_AI_ENABLED"
  "AI_ROUTE_POLICY_VERSION=$AI_ROUTE_POLICY_VERSION"
  "ALIBABA_AI_ENDPOINT_KEY=$ALIBABA_AI_ENDPOINT_KEY"
  "ALIBABA_AI_DEPLOYMENT_REGION=$ALIBABA_AI_DEPLOYMENT_REGION"
)
if [[ -n "$ANDROID_SHA256_CERT_FINGERPRINTS" ]]; then
  environment_bindings+=(
    "ANDROID_PACKAGE_NAME=$ANDROID_PACKAGE_NAME"
    "ANDROID_SHA256_CERT_FINGERPRINTS=$ANDROID_SHA256_CERT_FINGERPRINTS"
  )
fi
if [[ -n "$ORS_API_BASE_URL" ]]; then
  environment_bindings+=("ORS_API_BASE_URL=$ORS_API_BASE_URL")
fi
# Hybrid settings are opt-in; unset values preserve the deployed configuration.
# An explicitly empty endpoint disables that optional source.
for routing_name in RACE_CATALOG_STORAGE_BUCKET ROUTE_HYBRID_ENABLED ROUTE_ENRICHMENT_ENABLED TRAIL_ROUTER_BASE_URL WAYMARKED_API_BASE_URL ROUTE_OSM_STORE_DIR PUBLIC_ROUTE_CATALOG_DIR PUBLIC_ROUTE_PREVIEW_USER_IDS MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS; do
  if [[ -n "${!routing_name+x}" ]]; then
    routing_value="${!routing_name}"
    if [[ "$routing_value" == *'|'* || "$routing_value" == *$'\n'* ]]; then
      echo "Invalid delimiter in $routing_name." >&2
      exit 1
    fi
    if [[ "$routing_name" == RACE_CATALOG_STORAGE_BUCKET && -n "$routing_value" && ! "$routing_value" =~ ^[a-z0-9][a-z0-9._-]{1,220}[a-z0-9]$ ]]; then
      echo "Invalid RACE_CATALOG_STORAGE_BUCKET." >&2
      exit 1
    fi
    if [[ ( "$routing_name" == ROUTE_HYBRID_ENABLED || "$routing_name" == ROUTE_ENRICHMENT_ENABLED ) && "$routing_value" != true && "$routing_value" != false ]]; then
      echo "$routing_name must be true or false." >&2
      exit 1
    fi
    environment_bindings+=("$routing_name=$routing_value")
  fi
done
if [[ -n "$LIVE_COACH_AUDIO_MANIFEST_URL" ]]; then
  environment_bindings+=("LIVE_COACH_AUDIO_MANIFEST_URL=$LIVE_COACH_AUDIO_MANIFEST_URL")
fi
if [[ -n "$LIVE_COACH_AUDIO_ASSET_BASE_URL" ]]; then
  environment_bindings+=("LIVE_COACH_AUDIO_ASSET_BASE_URL=$LIVE_COACH_AUDIO_ASSET_BASE_URL")
fi
if [[ -n "$GOOGLE_CLOUD_TTS_MODEL" ]]; then
  environment_bindings+=("GOOGLE_CLOUD_TTS_MODEL=$GOOGLE_CLOUD_TTS_MODEL")
fi
if [[ -n "$GOOGLE_CLOUD_TTS_VOICE_MAP" ]]; then
  environment_bindings+=("GOOGLE_CLOUD_TTS_VOICE_MAP=$GOOGLE_CLOUD_TTS_VOICE_MAP")
fi
if [[ -n "$ALIBABA_AI_BASE_URL" ]]; then
  environment_bindings+=("ALIBABA_AI_BASE_URL=$ALIBABA_AI_BASE_URL")
fi
if [[ -n "$ALIBABA_LIVE_COACH_MODEL" ]]; then
  environment_bindings+=("ALIBABA_LIVE_COACH_MODEL=$ALIBABA_LIVE_COACH_MODEL")
fi
if [[ -n "$ALIBABA_TTS_BASE_URL" ]]; then
  environment_bindings+=("ALIBABA_TTS_BASE_URL=$ALIBABA_TTS_BASE_URL")
fi
if [[ -n "$ALIBABA_FIXED_AUDIO_MODEL" ]]; then
  environment_bindings+=("ALIBABA_FIXED_AUDIO_MODEL=$ALIBABA_FIXED_AUDIO_MODEL")
fi
if [[ -n "$ALIBABA_LIVE_COACH_VOICE_MAP" ]]; then
  environment_bindings+=("ALIBABA_LIVE_COACH_VOICE_MAP=$ALIBABA_LIVE_COACH_VOICE_MAP")
fi
environment_vars="^|^$(IFS='|'; echo "${environment_bindings[*]}")"

deploy_without_traffic=0
for extra_arg in "$@"; do
  if [[ "$extra_arg" == "--no-traffic" ]]; then
    deploy_without_traffic=1
    break
  fi
done

deploy_args=(
  run deploy "$SERVICE"
  "--project=$PROJECT_ID"
  "--account=$GCLOUD_ACCOUNT"
  "--region=$REGION"
  "--source=$SOURCE_DIR"
  --allow-unauthenticated
  "--service-account=$RUNTIME_SERVICE_ACCOUNT"
  "--set-cloudsql-instances=$CLOUD_SQL_INSTANCE"
  "--network=default"
  "--subnet=default"
  "--vpc-egress=private-ranges-only"
  "--concurrency=$CLOUD_RUN_CONCURRENCY"
  "--min=$CLOUD_RUN_MIN_INSTANCES"
  "--max=$CLOUD_RUN_MAX_INSTANCES"
  "--max-instances=$CLOUD_RUN_MAX_INSTANCES"
  "--update-secrets=$secret_vars"
  "--update-env-vars=$environment_vars"
)

if [[ -n "${ROUTE_OSM_GCS_BUCKET:-}" ]]; then
  if [[ "${ROUTE_OSM_STORE_DIR:-}" != /* || "$ROUTE_OSM_STORE_DIR" == / ]]; then
    echo "ROUTE_OSM_GCS_BUCKET requires an absolute non-root ROUTE_OSM_STORE_DIR." >&2
    exit 1
  fi
  if [[ ! "$ROUTE_OSM_GCS_BUCKET" =~ ^[a-z0-9][a-z0-9._-]+$ || "${ROUTE_OSM_GCS_PREFIX:-}" == *[,=]* || "${ROUTE_OSM_GCS_PREFIX:-}" == /* || "${ROUTE_OSM_GCS_PREFIX:-}" == */ ]]; then
    echo "Invalid topology bucket or prefix." >&2
    exit 1
  fi
  topology_volume="name=route-osm,type=cloud-storage,bucket=$ROUTE_OSM_GCS_BUCKET,readonly=true"
  if [[ -n "${ROUTE_OSM_GCS_PREFIX:-}" ]]; then
    topology_volume+=",mount-options=only-dir=$ROUTE_OSM_GCS_PREFIX"
  fi
  deploy_args+=("--execution-environment=gen2" "--add-volume=$topology_volume" "--add-volume-mount=volume=route-osm,mount-path=$ROUTE_OSM_STORE_DIR")
fi

if [[ "$QUIET" == "1" ]]; then
  deploy_args+=(--quiet)
fi

# Keep a schema-dependent revision away from production traffic until its exact
# image has applied the matching Prisma schema. An explicit --no-traffic remains
# authoritative and leaves traffic unchanged after the schema sync.
if [[ "$RUN_SCHEMA_SYNC" == "1" && "$deploy_without_traffic" == "0" ]]; then
  deploy_args+=(--no-traffic)
fi

echo "Deploying $SERVICE to Cloud Run project=$PROJECT_ID region=$REGION account=$GCLOUD_ACCOUNT"
"$GCLOUD_BIN" "${deploy_args[@]}" "$@"

if [[ "$RUN_SCHEMA_SYNC" == "1" ]]; then
  revision_name="$("$GCLOUD_BIN" run services describe "$SERVICE" \
    "--project=$PROJECT_ID" \
    "--region=$REGION" \
    --format='value(status.latestCreatedRevisionName)')"
  revision_image="$("$GCLOUD_BIN" run revisions describe "$revision_name" \
    "--project=$PROJECT_ID" \
    "--region=$REGION" \
    --format='value(spec.containers[0].image)')"
  if [[ -z "$revision_name" || -z "$revision_image" ]]; then
    echo "Could not resolve the newly deployed revision image for schema sync." >&2
    exit 1
  fi
  echo "Pinning $SCHEMA_JOB to $revision_name and applying its schema"
  "$GCLOUD_BIN" run jobs update "$SCHEMA_JOB" \
    "--project=$PROJECT_ID" \
    "--region=$REGION" \
    "--image=$revision_image" \
    --quiet
  "$GCLOUD_BIN" run jobs execute "$SCHEMA_JOB" \
    "--project=$PROJECT_ID" \
    "--region=$REGION" \
    --wait
fi

if [[ "$deploy_without_traffic" == "0" ]]; then
  echo "Routing production traffic to the latest ready revision"
  "$GCLOUD_BIN" run services update-traffic "$SERVICE" \
    "--project=$PROJECT_ID" \
    "--region=$REGION" \
    --to-latest \
    --quiet
fi

service_url="$("$GCLOUD_BIN" run services describe "$SERVICE" \
  "--project=$PROJECT_ID" \
  "--region=$REGION" \
  --format='value(status.url)')"

echo "Cloud Run URL: $service_url"

if [[ "$RUN_HEALTH_CHECK" != "0" ]]; then
  echo "Checking $service_url/health"
  curl --fail --silent --show-error \
    --retry "$HEALTH_CHECK_RETRIES" \
    --retry-all-errors \
    --retry-delay "$HEALTH_CHECK_RETRY_DELAY_SECONDS" \
    "$service_url/health"
  echo
fi

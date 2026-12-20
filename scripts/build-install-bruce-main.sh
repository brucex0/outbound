#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -n "${DERIVED_DATA_PATH:-}" ]]; then
  DERIVED_DATA_PATH="$DERIVED_DATA_PATH"
  created_derived_data=false
else
  DERIVED_DATA_PATH="$(mktemp -d /tmp/outbound-device-derived.XXXXXX)"
  created_derived_data=true
fi
TARGET_DEVICE_NAME="${TARGET_DEVICE_NAME:-Bruce main}"
CORE_DEVICE_ID="${CORE_DEVICE_ID:-00008150-000A1194026A401C}"
SIMULATOR_ID="${SIMULATOR_ID:-}"
BUNDLE_ID="plainstride.outbound"
product_name=Outbound
CACHED_BUILD_ROOT="/tmp/outbound-latest-build"
INSTALL_TIMEOUT="${INSTALL_TIMEOUT:-120}"
EXTENSION_BUNDLE_ID="${BUNDLE_ID}.liveactivity"
GPX_SHARE_BUNDLE_ID="${BUNDLE_ID}.share"
LINK_SHARE_BUNDLE_ID="${BUNDLE_ID}.linkshare"
WATCH_BUNDLE_ID="${BUNDLE_ID}.watchkitapp"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-WT54K7D7VH}"
PROFILE_DIRS=(
  "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  "$HOME/Library/MobileDevice/Provisioning Profiles"
)

build_only=false
launch_after_install=false
enable_social=false
enable_test_personas=false
enable_analytics_debug=false
enable_simulated_run=false
target_simulator=false
all_devices=false
target_watch=false
watch_selector="${WATCH_DEVICE_ID:-}"
device_ids=()
device_names=()
local_development_host="${OUTBOUND_LOCAL_HOST:-}"

timestamp() {
  date '+%H:%M:%S'
}

log() {
  printf '[%s] %s\n' "$(timestamp)" "$*"
}

# Keep provenance beside the signed bundle, never inside it.
write_build_provenance() {
  local app_path="$1"
  local output_path="$2"
  artifact_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app_path/Info.plist")"
  artifact_sha256="$(shasum -a 256 "$app_path/$artifact_executable" | awk '{print $1}')"
  artifact_debug_dylib="${artifact_executable}.debug.dylib"
  artifact_debug_sha256=absent
  if [[ -f "$app_path/$artifact_debug_dylib" ]]; then
    artifact_debug_sha256="$(shasum -a 256 "$app_path/$artifact_debug_dylib" | awk '{print $1}')"
  fi
  python3 - "$app_path/Info.plist" "$output_path" "$build_revision" "$build_source_state" "$artifact_sha256" "$artifact_debug_sha256" <<'PYTHON'
import datetime
import json
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    info = plistlib.load(source)
with open(sys.argv[2], "w", encoding="utf-8") as output:
    json.dump({
        "revision": sys.argv[3], "source_state": sys.argv[4],
        "executable_sha256": sys.argv[5], "debug_dylib_sha256": sys.argv[6],
        "bundle_id": info["CFBundleIdentifier"],
        "version": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"],
        "built_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    }, output, indent=2)
    output.write("\n")
PYTHON
}

log_install_artifact() {
  local actual_sha256 actual_debug_sha256=absent
  actual_sha256="$(shasum -a 256 "$APP_PATH/$artifact_executable" | awk '{print $1}')"
  if [[ -f "$APP_PATH/$artifact_debug_dylib" ]]; then
    actual_debug_sha256="$(shasum -a 256 "$APP_PATH/$artifact_debug_dylib" | awk '{print $1}')"
  fi
  if [[ "$actual_sha256" != "$artifact_sha256" || "$actual_debug_sha256" != "$artifact_debug_sha256" ]]; then
    echo "Install artifact changed after build; refusing installation. Rerun the helper." >&2
    return 1
  fi
  log "Install artifact: revision=${build_revision} source=${build_source_state} executable_sha256=${actual_sha256} debug_dylib_sha256=${actual_debug_sha256}"
}

cleanup() {
  if [[ -n "${device_discovery_dir:-}" ]]; then
    rm -rf -- "$device_discovery_dir"
  fi
  if [[ -n "${cache_staging_dir:-}" ]]; then
    rm -rf -- "$cache_staging_dir"
  fi
  # Every run gets its own mktemp build directory, so nothing can reuse it once
  # this script exits. Removing it here stops /tmp from accumulating another
  # ~2.5 GB copy per build. Set KEEP_DERIVED_DATA=1 to keep the build products.
  if [[ "$created_derived_data" == true && -z "${KEEP_DERIVED_DATA:-}" ]]; then
    rm -rf -- "$DERIVED_DATA_PATH"
  fi
}
trap cleanup EXIT INT TERM

trap 'log "Failed at line ${LINENO}: ${BASH_COMMAND}"' ERR

run_with_prefix() {
  local prefix="$1"
  shift

  "$@" 2>&1 | sed -u "s/^/${prefix} /"
}

usage() {
  cat <<USAGE
Usage: $0 [--simulator|--all-devices|--watch [NAME_OR_ID]] [--build-only] [--launch] [--simulated-run] [--analytics-debug] [--with-test-personas] [--with-social|--without-social]

Build and install Outbound on Bruce main, all available iPhones, a Watch, or a Simulator.

Options:
  --watch [NAME_OR_ID]
                    Target one available paired physical Apple Watch by name,
                    CoreDevice ID or hardware UDID. Without a selector, use
                    WATCH_DEVICE_ID or require exactly one eligible Watch.
                    Builds the standalone Plainstride Watch scheme. Cannot be
                    combined with --simulator, --all-devices or phone Debug flags.
                    With --build-only, compiles unsigned watchOS without discovery.
  --simulator       Target an iOS Simulator instead of Bruce main.
  --all-devices     Build once and install on every available paired iPhone.
                    Includes USB and network connections; excludes simulators,
                    iPads, and Apple Watches. Cannot be used with --simulator
                    or --build-only. Continues after individual device failures.
  --build-only      Unsigned compile check; does not refresh installable cache.
  --launch          Launch the app after installing. Device must be unlocked.
  --analytics-debug Enable Firebase Analytics DebugView for the launched app.
                    Requires --launch.
  --simulated-run   Preselect the DEBUG-only Redmond Harvest route simulator.
                    Requires --launch.
  --with-test-personas
                    Route a launched Debug app to the local API and enable its
                    first-party persona picker. Requires --launch.
  --with-social     Enable the Social tab with OUTBOUND_ENABLE_SOCIAL.
  --without-social  Disable Social tab. This is the default beta-safe build.
  -h, --help        Show this help.

Environment:
  DERIVED_DATA_PATH  Optional. Defaults to a fresh temp directory under /tmp
                     that is deleted when the script exits.
  KEEP_DERIVED_DATA  Set to 1 to keep that temp build directory for inspection.
  INSTALL_TIMEOUT    Device install timeout in seconds. Defaults to 120.
  TARGET_DEVICE_NAME Defaults to Bruce main. Ignored with --all-devices.
  CORE_DEVICE_ID     Defaults to Bruce main's current CoreDevice ID.
                     Ignored with --all-devices.
  WATCH_DEVICE_ID    Optional Watch name, CoreDevice ID or UDID for --watch.
  SIMULATOR_ID       Optional simulator UUID. Defaults to the first available
                     iPhone simulator when --simulator is used.
  DEVELOPMENT_TEAM   Defaults to ${DEVELOPMENT_TEAM}.
  OTHER_SWIFT_FLAGS  Preserved when --with-social appends the Social flag.
  OUTBOUND_LOCAL_HOST
                      Mac LAN address reachable from the phone. Auto-detected
                      from en0 or en1 when --with-test-personas is used.
USAGE
}

detect_local_development_host() {
  local interface
  local detected_host

  for interface in en0 en1; do
    detected_host="$(ipconfig getifaddr "$interface" 2>/dev/null || true)"
    if [[ -n "$detected_host" ]]; then
      printf '%s\n' "$detected_host"
      return 0
    fi
  done

  return 1
}

detect_simulator_id() {
  xcrun simctl list devices available | awk '
    /iPhone/ && /(Booted|Shutdown)/ {
      for (field = 1; field <= NF; field++) {
        if ($field ~ /^\([0-9A-Fa-f-]{36}\)$/) {
          gsub(/[()]/, "", $field)
          print $field
          exit
        }
      }
    }
  '
}

discover_install_devices() {
  device_discovery_dir="$(mktemp -d /tmp/outbound-device-discovery.XXXXXX)"
  local inventory_path="$device_discovery_dir/devices.json"
  local targets_path="$device_discovery_dir/targets.tsv"
  local device_id
  local device_name

  log "Discovering available paired iPhones..."
  if ! run_with_prefix "[devices]" xcrun devicectl list devices \
    --timeout 15 --json-output "$inventory_path"; then
    echo "Device discovery failed (CoreDevice list, timeout: 15s)." >&2
    return 1
  fi

  # CoreDevice's JSON is its supported scripting interface. A disconnected
  # tunnel can still be available: USB/localNetwork transport means reachable.
  if ! python3 - "$inventory_path" "$targets_path" <<'PYTHON'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as inventory:
        payload = json.load(inventory)
    if payload["info"]["outcome"] != "success":
        raise ValueError("CoreDevice did not report success")
    devices = payload["result"]["devices"]
    if not isinstance(devices, list):
        raise ValueError("result.devices is not an array")
    targets = []
    for device in devices:
        properties = device.get("properties", {})
        hardware = properties.get("hardware", device.get("hardwareProperties", {}))
        connection = properties.get("connection", device.get("connectionProperties", {}))
        state = properties.get("state", device.get("deviceProperties", {}))
        # Physical phones can omit reality; simulators explicitly identify themselves.
        if (hardware.get("deviceType") != "iPhone"
                or hardware.get("reality") not in (None, "physical")
                or device.get("visibilityClass") == "simulators"
                or connection.get("transportType") == "sameMachine"):
            continue
        name = " ".join(state.get("name", "iPhone").split())
        pairing = connection.get("pairingState")
        transport = connection.get("transportType")
        tunnel = connection.get("state", connection.get("tunnelState"))
        reachable = transport in ("usb", "wired", "localNetwork") or tunnel == "connected"
        if pairing != "paired" or not reachable or tunnel == "connecting":
            print(f"Skipping {name}: pairing={pairing}, transport={transport}, tunnel={tunnel}", file=sys.stderr)
            continue
        identifier = device["identifier"]
        if not isinstance(identifier, str) or not identifier or any(c.isspace() for c in identifier):
            raise ValueError("eligible device has an invalid identifier")
        targets.append((identifier, name or "iPhone"))
    with open(sys.argv[2], "w", encoding="utf-8") as output:
        for identifier, name in sorted(set(targets), key=lambda target: (target[1], target[0])):
            output.write(f"{identifier}\t{name}\n")
except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
    print(f"Device discovery JSON failed: {type(error).__name__}: {error}", file=sys.stderr)
    sys.exit(1)
PYTHON
  then
    return 1
  fi

  while IFS=$'\t' read -r device_id device_name; do
    device_ids+=("$device_id")
    device_names+=("$device_name")
    log "Install target: ${device_name} (${device_id})"
  done < "$targets_path"

  if [[ ${#device_ids[@]} -eq 0 ]]; then
    echo "No available paired iPhones found. Unlock and connect the phones, then check 'xcrun devicectl list devices'." >&2
    return 1
  fi
}

discover_install_watch() {
  device_discovery_dir="$(mktemp -d /tmp/outbound-watch-discovery.XXXXXX)"
  local inventory_path="$device_discovery_dir/devices.json"
  local target_path="$device_discovery_dir/watch.tsv"
  log "Discovering available paired Apple Watches..."
  if ! run_with_prefix "[devices]" xcrun devicectl list devices \
    --timeout 15 --json-output "$inventory_path"; then
    echo "Watch discovery failed (CoreDevice list, timeout: 15s)." >&2
    return 1
  fi
  python3 "$ROOT_DIR/scripts/lib/select-watch-device.py" "$inventory_path" "$target_path" "$watch_selector"
  IFS=$'\t' read -r CORE_DEVICE_ID TARGET_DEVICE_NAME WATCH_UDID < "$target_path"
  log "Watch target: ${TARGET_DEVICE_NAME} (${CORE_DEVICE_ID}); hardware UDID: ${WATCH_UDID}"
}

launch_device_app() {
  local device_id="$1"
  local device_name="$2"
  local launch_args=(
    xcrun devicectl device process launch
    --device "$device_id"
    --timeout "$INSTALL_TIMEOUT"
  )
  if [[ ${#app_launch_args[@]} -gt 0 ]]; then
    launch_args+=(--terminate-existing "$BUNDLE_ID" --)
    launch_args+=("${app_launch_args[@]}")
  else
    launch_args+=("$BUNDLE_ID")
  fi
  log "Launching ${product_name} on ${device_name}..."
  run_with_prefix "[launch]" "${launch_args[@]}"
}

install_on_all_devices() {
  local index
  local device_id
  local device_name
  local command_status
  local installed=0
  local launched=0
  local failures=()

  for ((index = 0; index < ${#device_ids[@]}; index++)); do
    device_id="${device_ids[$index]}"
    device_name="${device_names[$index]}"
    log_install_artifact
    log "Installing Outbound on ${device_name} (${device_id})..."
    if run_with_prefix "[install]" xcrun devicectl device install app \
      --device "$device_id" --timeout "$INSTALL_TIMEOUT" "$APP_PATH"; then
      installed=$((installed + 1))
    else
      command_status=$?
      log "Install failed: ${device_name} (${device_id}), exit=${command_status}, timeout=${INSTALL_TIMEOUT}s"
      failures+=("${device_name}: install failed (exit ${command_status})")
      continue
    fi
    if [[ "$launch_after_install" == true ]]; then
      if launch_device_app "$device_id" "$device_name"; then
        launched=$((launched + 1))
      else
        command_status=$?
        log "Launch failed: ${device_name} (${device_id}), exit=${command_status}, timeout=${INSTALL_TIMEOUT}s"
        failures+=("${device_name}: launch failed (exit ${command_status})")
      fi
    fi
  done

  log "Installed on ${installed}/${#device_ids[@]} iPhones."
  if [[ "$launch_after_install" == true ]]; then
    log "Launched on ${launched}/${#device_ids[@]} iPhones."
  fi
  if [[ ${#failures[@]} -gt 0 ]]; then
    printf 'Device failure: %s\n' "${failures[@]}" >&2
    return 1
  fi
}

start_local_backend_if_needed() {
  local api_url="http://127.0.0.1:3000/health"
  local backend_log="${TMPDIR:-/tmp}/plainstride-local-backend.log"
  local backend_job_label="plainstride.local-backend"
  local api_ready=false
  local database_ready=false

  if curl --silent --fail --max-time 1 "$api_url" >/dev/null 2>&1; then
    api_ready=true
  fi
  if nc -z 127.0.0.1 54329 >/dev/null 2>&1; then
    database_ready=true
  fi

  if [[ "$api_ready" == true && "$database_ready" == true ]]; then
    log "Local backend: already running"
    return 0
  fi

  if [[ "$api_ready" == true && "$database_ready" != true ]]; then
    local api_pid
    local api_command
    local api_working_directory

    api_pid="$(lsof -nP -t -iTCP:3000 -sTCP:LISTEN 2>/dev/null | head -n 1)"
    api_command="$(ps -p "$api_pid" -o command= 2>/dev/null || true)"
    api_working_directory="$(lsof -a -p "$api_pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1)"

    if [[ -n "$api_pid" \
      && "$api_command" == *"node scripts/start-local-stack.mjs"* \
      && "$api_working_directory" == "$ROOT_DIR/backend" ]]; then
      log "Restarting stale local backend ${api_pid}; embedded PostgreSQL is unavailable..."
      kill -TERM "$api_pid"
      for _ in {1..15}; do
        if ! nc -z 127.0.0.1 3000 >/dev/null 2>&1; then
          api_ready=false
          break
        fi
        sleep 1
      done
      if [[ "$api_ready" == true ]]; then
        echo "The stale local backend did not stop cleanly. Stop process ${api_pid} and retry." >&2
        return 1
      fi
    fi
  fi

  if [[ "$api_ready" == true || "$database_ready" == true ]]; then
    echo "The local backend is only partially available on ports 3000 and 54329." >&2
    echo "Stop the existing local process and retry, or start the full stack manually." >&2
    return 1
  fi

  log "Starting embedded PostgreSQL and local API..."
  launchctl remove "$backend_job_label" >/dev/null 2>&1 || true
  launchctl submit -l "$backend_job_label" -- \
    /usr/bin/env "PATH=$PATH" \
    /bin/bash -c \
    'cd "$1" && exec env FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 FIREBASE_PROJECT_ID=outbound-494602 npm run start:local >>"$2" 2>&1' \
    _ "$ROOT_DIR/backend" "$backend_log"

  for _ in {1..180}; do
    if curl --silent --fail --max-time 1 "$api_url" >/dev/null 2>&1 \
      && nc -z 127.0.0.1 54329 >/dev/null 2>&1; then
      log "Local backend: ready (log: ${backend_log})"
      return 0
    fi
    if ! launchctl list "$backend_job_label" >/dev/null 2>&1; then
      echo "Local backend exited before becoming ready. See ${backend_log}." >&2
      return 1
    fi
    sleep 1
  done

  echo "Timed out waiting for the local backend. See ${backend_log}." >&2
  return 1
}

has_signing_identity_for_team() {
  security find-identity -p codesigning -v 2>/dev/null | grep -Eq "(Apple Development|iPhone Developer): .*\(${DEVELOPMENT_TEAM}\)"
}

has_profile_for_bundle() {
  local bundle_id="$1"
  local application_id
  local profile_dir
  local profile

  for profile_dir in "${PROFILE_DIRS[@]}"; do
    [[ -d "$profile_dir" ]] || continue
    while IFS= read -r -d '' profile; do
      application_id="$(security cms -D -i "$profile" 2>/dev/null | plutil -extract Entitlements.application-identifier raw -o - - 2>/dev/null || true)"
      if [[ -z "$application_id" ]]; then
        application_id="$(plutil -extract Entitlements.application-identifier raw -o - "$profile" 2>/dev/null || true)"
      fi
      if [[ "$application_id" == "${DEVELOPMENT_TEAM}.${bundle_id}" ]]; then
        return 0
      fi
    done < <(find "$profile_dir" -maxdepth 1 -type f \( -name '*.mobileprovision' -o -name '*.provisionprofile' \) -print0)
  done

  return 1
}

report_signing_inputs() {
  local missing=false

  log "Checking local signing inputs for team ${DEVELOPMENT_TEAM}..."

  if ! has_signing_identity_for_team; then
    echo "Missing Apple Development signing identity for team ${DEVELOPMENT_TEAM}." >&2
    missing=true
  fi

  if [[ "$target_watch" == true ]]; then
    if ! has_profile_for_bundle "$WATCH_BUNDLE_ID"; then
      echo "Missing watchOS Development provisioning profile for ${DEVELOPMENT_TEAM}.${WATCH_BUNDLE_ID}." >&2
      missing=true
    fi
    if [[ "$missing" == true ]]; then
      echo "Continuing so Xcode can refresh Watch signing and register the selected device." >&2
    fi
    return 0
  fi

  if ! has_profile_for_bundle "$BUNDLE_ID"; then
    echo "Missing iOS Development provisioning profile for ${DEVELOPMENT_TEAM}.${BUNDLE_ID}." >&2
    missing=true
  fi

  if ! has_profile_for_bundle "$EXTENSION_BUNDLE_ID"; then
    echo "Missing iOS Development provisioning profile for ${DEVELOPMENT_TEAM}.${EXTENSION_BUNDLE_ID}." >&2
    missing=true
  fi

  if ! has_profile_for_bundle "$GPX_SHARE_BUNDLE_ID"; then
    echo "Missing iOS Development provisioning profile for ${DEVELOPMENT_TEAM}.${GPX_SHARE_BUNDLE_ID}." >&2
    missing=true
  fi

  if ! has_profile_for_bundle "$LINK_SHARE_BUNDLE_ID"; then
    echo "Missing iOS Development provisioning profile for ${DEVELOPMENT_TEAM}.${LINK_SHARE_BUNDLE_ID}." >&2
    missing=true
  fi

  if ! has_profile_for_bundle "$WATCH_BUNDLE_ID"; then
    echo "Missing watchOS Development provisioning profile for ${DEVELOPMENT_TEAM}.${WATCH_BUNDLE_ID}." >&2
    missing=true
  fi

  if [[ "$missing" == true ]]; then
    echo "Continuing so xcodebuild -allowProvisioningUpdates can refresh signing from your Xcode account." >&2
    echo "If xcodebuild still reports No Accounts, refresh signing once in Xcode for the Outbound app, Live Activity, GPX Action, Link Share, and Plainstride Watch targets." >&2
  else
    log "Local signing inputs found"
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --simulator)
      target_simulator=true
      ;;
    --all-devices)
      all_devices=true
      ;;
    --watch)
      target_watch=true
      if [[ $# -gt 1 && "$2" != -* ]]; then
        watch_selector="$2"
        shift
      fi
      ;;
    --build-only)
      build_only=true
      ;;
    --launch)
      launch_after_install=true
      ;;
    --with-test-personas)
      enable_test_personas=true
      ;;
    --analytics-debug)
      enable_analytics_debug=true
      ;;
    --simulated-run)
      enable_simulated_run=true
      ;;
    --with-social)
      enable_social=true
      ;;
    --without-social)
      enable_social=false
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [[ "$target_watch" == true ]]; then
  if [[ "$target_simulator" == true || "$all_devices" == true ]]; then
    echo "--watch cannot be combined with --simulator or --all-devices." >&2
    exit 2
  fi
  if [[ "$enable_social" == true || "$enable_test_personas" == true || "$enable_analytics_debug" == true || "$enable_simulated_run" == true ]]; then
    echo "--watch does not support phone-only Social or Debug launch flags." >&2
    exit 2
  fi
  if [[ "$build_only" == true && "$launch_after_install" == true ]]; then
    echo "--watch --build-only cannot be combined with --launch." >&2
    exit 2
  fi
  BUNDLE_ID="$WATCH_BUNDLE_ID"
  product_name="Plainstride Watch"
  CACHED_BUILD_ROOT="/tmp/outbound-latest-watch-build"
fi

if [[ "$all_devices" == true && ( "$target_simulator" == true || "$build_only" == true ) ]]; then
  echo "--all-devices cannot be combined with --simulator or --build-only." >&2
  exit 2
fi

if [[ ! "$INSTALL_TIMEOUT" =~ ^[1-9][0-9]*$ ]]; then
  echo "INSTALL_TIMEOUT must be a positive number of seconds." >&2
  exit 2
fi

if [[ "$enable_test_personas" == true && "$launch_after_install" != true ]]; then
  echo "--with-test-personas requires --launch." >&2
  exit 2
fi

if [[ "$enable_analytics_debug" == true && "$launch_after_install" != true ]]; then
  echo "--analytics-debug requires --launch." >&2
  exit 2
fi

if [[ "$enable_simulated_run" == true && "$launch_after_install" != true ]]; then
  echo "--simulated-run requires --launch." >&2
  exit 2
fi

if [[ "$target_simulator" == true && "$build_only" != true && -z "$SIMULATOR_ID" ]]; then
  SIMULATOR_ID="$(detect_simulator_id)"
  if [[ -z "$SIMULATOR_ID" ]]; then
    echo "No available iPhone simulator was found." >&2
    exit 1
  fi
fi

if [[ "$enable_test_personas" == true && "$target_simulator" == true ]]; then
  local_development_host="127.0.0.1"
elif [[ "$enable_test_personas" == true && -z "$local_development_host" ]]; then
  local_development_host="$(detect_local_development_host || true)"
  if [[ -z "$local_development_host" ]]; then
    echo "Could not detect a Mac LAN address on en0 or en1." >&2
    echo "Set OUTBOUND_LOCAL_HOST to the address reachable from ${TARGET_DEVICE_NAME}." >&2
    exit 1
  fi
fi

cd "$ROOT_DIR"

if [[ "$all_devices" == true ]]; then
  discover_install_devices
elif [[ "$target_watch" == true && "$build_only" != true ]]; then
  discover_install_watch
fi

if [[ "$enable_test_personas" == true ]]; then
  start_local_backend_if_needed
fi

if [[ "$target_watch" == true && "$build_only" == true ]]; then
  target_description="watchOS (compile only)"
elif [[ "$target_simulator" == true ]]; then
  target_description="iOS Simulator"
  [[ -z "$SIMULATOR_ID" ]] || target_description="iOS Simulator ${SIMULATOR_ID}"
else
  if [[ "$all_devices" == true ]]; then
    target_description="${#device_ids[@]} available iPhones"
  else
    target_description="$TARGET_DEVICE_NAME"
  fi
fi

log "Starting build helper for ${target_description}"
log "DerivedData: ${DERIVED_DATA_PATH}"
if [[ "$target_simulator" == true ]]; then
  [[ -z "$SIMULATOR_ID" ]] || log "Simulator ID: ${SIMULATOR_ID}"
elif [[ "$all_devices" != true && ( "$target_watch" != true || "$build_only" != true ) ]]; then
  log "CoreDevice ID: ${CORE_DEVICE_ID}"
fi
if [[ "$enable_social" == true ]]; then
  log "Social: enabled"
else
  log "Social: disabled"
fi
if [[ "$enable_test_personas" == true ]]; then
  log "Test personas: first-party debug sessions enabled"
  log "Local API: http://${local_development_host}:3000/v1"
fi
if [[ "$enable_analytics_debug" == true ]]; then
  log "Analytics: Firebase DebugView enabled"
fi
if [[ "$enable_simulated_run" == true ]]; then
  log "Run simulation: Redmond Harvest route preselected"
fi
if [[ "$build_only" == true ]]; then
  log "Mode: unsigned compile-only check; installable cache is NOT refreshed"
  log "Signing: disabled for compile-only validation"
else
  mode_description="build and install"
  if [[ "$launch_after_install" == true ]]; then
    mode_description="${mode_description}, then launch"
  fi
  log "Mode: ${mode_description}"
  if [[ "$target_simulator" == true ]]; then
    log "Signing: simulator"
  else
    log "Signing team: ${DEVELOPMENT_TEAM}"
    report_signing_inputs
  fi
fi

build_revision="$(git rev-parse HEAD)"
build_source_state=clean
[[ -z "$(git status --porcelain)" ]] || build_source_state=dirty
log "Build source: revision=${build_revision} source=${build_source_state}"
log "Building ${product_name} for ${target_description}..."
build_scheme=Outbound
build_app_name=Outbound.app
if [[ "$target_watch" == true ]]; then
  build_scheme='Plainstride Watch'
  build_app_name='Plainstride Watch.app'
  build_destination='generic/platform=watchOS'
  if [[ "$build_only" != true ]]; then
    build_destination="platform=watchOS,id=${WATCH_UDID}"
  fi
  build_product_directory='Debug-watchos'
elif [[ "$target_simulator" == true ]]; then
  build_destination='generic/platform=iOS Simulator'
  build_product_directory='Debug-iphonesimulator'
else
  build_destination='generic/platform=iOS'
  build_product_directory='Debug-iphoneos'
fi
build_args=(
  xcodebuild
  -project ios/Outbound/Outbound.xcodeproj
  -scheme "$build_scheme"
  -destination "$build_destination"
  -derivedDataPath "$DERIVED_DATA_PATH"
  -showBuildTimingSummary
)

if [[ "$build_only" == true ]]; then
  build_args+=(CODE_SIGNING_ALLOWED=NO)
elif [[ "$target_simulator" != true ]]; then
  build_args+=(-allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM")
  if [[ "$target_watch" == true ]]; then
    build_args+=(-allowProvisioningDeviceRegistration)
  fi
fi

if [[ "$enable_social" == true ]]; then
  social_swift_flags="${OTHER_SWIFT_FLAGS:-\$(inherited)} -D OUTBOUND_ENABLE_SOCIAL"
  build_args+=(OTHER_SWIFT_FLAGS="$social_swift_flags")
fi

build_args+=(build)

run_with_prefix "[build]" "${build_args[@]}"

APP_PATH="${DERIVED_DATA_PATH}/Build/Products/${build_product_directory}/${build_app_name}"
log "Build finished"
log "App path: ${APP_PATH}"

if [[ "$build_only" == true ]]; then
  log "Unsigned compile check complete; NOT a signed/device-installable build. Installable cache unchanged."
  exit 0
fi

log "Verifying built app signature..."
codesign --verify --deep --strict "$APP_PATH"

# Preserve the installable app before a device install can stall or be interrupted.
# The full temporary DerivedData directory is still cleaned up on exit.
mkdir -p "$CACHED_BUILD_ROOT/$build_product_directory"
cache_staging_dir="$(mktemp -d "$CACHED_BUILD_ROOT/.staging.XXXXXX")"
log "Saving latest installable build..."
ditto "$APP_PATH" "$cache_staging_dir/$build_app_name"
write_build_provenance "$cache_staging_dir/$build_app_name" "$cache_staging_dir/build-provenance.json"
cached_app_path="$CACHED_BUILD_ROOT/$build_product_directory/$build_app_name"
rm -rf -- "$cached_app_path"
mv "$cache_staging_dir/$build_app_name" "$cached_app_path"
mv "$cache_staging_dir/build-provenance.json" "$CACHED_BUILD_ROOT/$build_product_directory/build-provenance.json"
rmdir "$cache_staging_dir"
cache_staging_dir=""
APP_PATH="$cached_app_path"
log "Saved app: ${APP_PATH}"

app_launch_args=()
if [[ "$enable_analytics_debug" == true ]]; then
  app_launch_args+=(-FIRDebugEnabled)
fi
if [[ "$enable_test_personas" == true ]]; then
  app_launch_args+=(
    -OutboundEnableDebugPersonas
    -OutboundLocalAPIHost "$local_development_host"
    -OutboundAPIBaseURL "http://${local_development_host}:3000/v1"
  )
fi
if [[ "$enable_simulated_run" == true ]]; then
  app_launch_args+=(-OutboundSimulatedHarvestRun)
fi

if [[ "$all_devices" == true ]]; then
  install_on_all_devices
  log "Done."
  exit 0
fi

if [[ "$target_simulator" == true ]]; then
  simulator_state="$(xcrun simctl list devices | awk -v id="$SIMULATOR_ID" 'index($0, id) { print; exit }')"
  if [[ -z "$simulator_state" ]]; then
    echo "Configured simulator is unavailable: ${SIMULATOR_ID}" >&2
    exit 1
  fi
  if [[ "$simulator_state" != *"(Booted)"* ]]; then
    log "Booting iOS Simulator ${SIMULATOR_ID}..."
    run_with_prefix "[boot]" xcrun simctl boot "$SIMULATOR_ID"
  fi
  run_with_prefix "[boot]" xcrun simctl bootstatus "$SIMULATOR_ID" -b
  log_install_artifact
  log "Installing Outbound on iOS Simulator..."
  run_with_prefix "[install]" xcrun simctl install "$SIMULATOR_ID" "$APP_PATH"
else
  if [[ "$target_watch" != true ]]; then
    log "Checking device availability..."
    device_row="$(xcrun devicectl list devices --timeout 15 --hide-headers | grep -F "$CORE_DEVICE_ID" || true)"
    if [[ -z "$device_row" ]]; then
      echo "Configured CoreDevice ID not currently available: ${CORE_DEVICE_ID}" >&2
      echo "Set CORE_DEVICE_ID to the current identifier for ${TARGET_DEVICE_NAME} from:" >&2
      echo "  xcrun devicectl list devices" >&2
      exit 1
    fi
    if [[ "$device_row" == *"connecting"* ]]; then
      echo "${TARGET_DEVICE_NAME} is stuck connecting in CoreDevice; installation cannot start." >&2
      echo "Unlock the phone and connect it to this Mac by USB, then retry when 'xcrun devicectl list devices' shows it as available." >&2
      exit 1
    fi
  fi
  log_install_artifact
  log "Installing ${product_name} on ${TARGET_DEVICE_NAME}..."
  run_with_prefix "[install]" xcrun devicectl device install app \
    --device "$CORE_DEVICE_ID" \
    --timeout "$INSTALL_TIMEOUT" \
    "$APP_PATH"
fi

if [[ "$launch_after_install" == true ]]; then
  if [[ "$target_simulator" == true ]]; then
    log "Launching ${product_name} on ${target_description}..."
    launch_args=(xcrun simctl launch --terminate-running-process "$SIMULATOR_ID" "$BUNDLE_ID")
    if [[ ${#app_launch_args[@]} -gt 0 ]]; then
      launch_args+=("${app_launch_args[@]}")
    fi
    run_with_prefix "[launch]" "${launch_args[@]}"
  else
    launch_device_app "$CORE_DEVICE_ID" "$TARGET_DEVICE_NAME"
  fi
fi

log "Done."

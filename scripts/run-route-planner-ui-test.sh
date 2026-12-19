#!/usr/bin/env bash
# Focused isolated simulator checks follow AGENTS.md authorization.
set -euo pipefail
# A kernel lease spans local worktrees/checkouts for this user. No PID files or
# stale-lock deletion: interrupted owners release it when their children exit.
exec python3 - "$0" "$@" <<'PYTHON_LEASE'
import fcntl, os, pathlib, stat, sys
lock_dir = pathlib.Path.home() / "Library/Caches/Outbound/qa-leases"
lock_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
if lock_dir.is_symlink() or lock_dir.stat().st_uid != os.getuid():
    sys.exit("Route QA lease directory must be owned by this user and not a symlink.")
lock_path = lock_dir / "route-planner.lock"
fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
info = os.fstat(fd)
if info.st_uid != os.getuid() or not stat.S_ISREG(info.st_mode):
    sys.exit("Route QA lease must be a regular file owned by this user.")
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit("Another route QA runner is active; yield to it and retry after it exits.")
os.dup2(fd, 9)
os.set_inheritable(9, True)
if fd != 9:
    os.close(fd)
script = str(pathlib.Path(sys.argv[1]).resolve())
body = pathlib.Path(script).read_text().split("# ROUTE_RUNNER_BODY\n", 1)[1]
os.execvp("bash", ["bash", "-c", body, script, *sys.argv[2:]])
PYTHON_LEASE
# ROUTE_RUNNER_BODY
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
output_dir="${1:-$(mktemp -d /tmp/outbound-route-planner-ui.XXXXXX)}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
if [[ -e "$output_dir/RoutePlanner.xcresult" ]]; then
  printf 'Result bundle already exists; choose a fresh output directory: %s\n' "$output_dir/RoutePlanner.xcresult" >&2
  exit 1
fi
# Source paths in build products differ by checkout; never share this default
# cache between worktrees. Linked-worktree removal also retires its build cache.
# Resolve relative override paths from the same cwd used by xcodebuild.
cd "$repo_root"
git_dir="$(git -C "$repo_root" rev-parse --absolute-git-dir)"
cache_root="${OUTBOUND_UI_CACHE_ROOT:-$git_dir/outbound-route-planner-ui-cache}"
derived_data="${OUTBOUND_UI_DERIVED_DATA:-$cache_root/DerivedData}"
package_cache="${OUTBOUND_UI_PACKAGE_CACHE:-$cache_root/package-cache}"
mkdir -p "$derived_data" "$package_cache"
completed=no
simulator_id=""
location_refresh_pid=""
cleanup() {
  local original_status=$? cleanup_failed=no shutdown_ok=no
  trap - EXIT INT TERM
  set +e
  if [[ -n "$location_refresh_pid" ]]; then
    kill "$location_refresh_pid" >/dev/null 2>&1
    wait "$location_refresh_pid" >/dev/null 2>&1
  fi
  if [[ -n "$simulator_id" ]]; then
    if xcrun simctl shutdown "$simulator_id" >> "$output_dir/cleanup.log" 2>&1; then
      shutdown_ok=yes
    elif xcrun simctl list devices -j 2>> "$output_dir/cleanup.log" | python3 -c 'import json,sys; target=sys.argv[1]; devices=[d for group in json.load(sys.stdin)["devices"].values() for d in group]; sys.exit(0 if any(d["udid"] == target and d["state"] == "Shutdown" for d in devices) else 1)' "$simulator_id"; then
      shutdown_ok=yes
    else
      printf 'Cleanup failed: could not shut down task simulator %s; see %s/cleanup.log.\n' "$simulator_id" "$output_dir" >&2
      cleanup_failed=yes
    fi
    if [[ "$completed" == yes && "${OUTBOUND_UI_KEEP_SIMULATOR:-NO}" != YES && "$shutdown_ok" == yes ]]; then
      if ! xcrun simctl delete "$simulator_id" >> "$output_dir/cleanup.log" 2>&1; then
        printf 'Cleanup failed: could not delete task simulator %s; see %s/cleanup.log.\n' "$simulator_id" "$output_dir" >&2
        cleanup_failed=yes
      fi
    else
      printf 'Preserved task simulator %s and results in %s (shutdown: %s).\n' "$simulator_id" "$output_dir" "$shutdown_ok" >&2
      if [[ "$completed" != yes ]]; then
        printf 'Investigate failures in a fresh session and separate simulator.\n' >&2
      fi
    fi
  fi
  if [[ "$cleanup_failed" == yes && "$original_status" == 0 ]]; then
    original_status=1
  fi
  exit "$original_status"
}
# Register before provisioning so setup failures and ordinary interruption clean up.
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
runtime_id="${OUTBOUND_UI_SIMULATOR_RUNTIME:-$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x.get("isAvailable") and x["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-") and any(d["identifier"] == "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro" for d in x.get("supportedDeviceTypes", []))]; print(sorted(r,key=lambda x: tuple(map(int,x["version"].split("."))))[-1]["identifier"])')}"
simulator_id="$(python3 "$repo_root/scripts/create-qa-simulator.py" "Outbound Route Planner UI" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime_id")"
printf '%s\n' "$simulator_id" > "$output_dir/simulator-id.txt"
xcrun simctl boot "$simulator_id"
xcrun simctl bootstatus "$simulator_id" -b > "$output_dir/boot.log" 2>&1
xcrun simctl location "$simulator_id" set 47.6101,-122.2015
# CoreLocation correctly rejects old fixes. Refresh only this fixture's static
# timestamp during compilation and across successive app launches/test cases.
refresh_fixture_location() {
  trap - EXIT
  exec 9>&- # The background updater must not retain the runner lease.
  trap 'exit 0' TERM INT
  while true; do
    xcrun simctl location "$simulator_id" set 47.6101,-122.2015 || return
    printf 'Refreshed synthetic GPS fix at %s\n' "$(date '+%H:%M:%S')"
    sleep 5
  done
}
refresh_fixture_location > "$output_dir/location-refresh.log" 2>&1 &
location_refresh_pid=$!
cd "$repo_root"
xcodebuild -quiet -jobs 2 -project ios/Outbound/Outbound.xcodeproj -scheme RoutePlannerUI \
  -destination "platform=iOS Simulator,id=$simulator_id" -parallel-testing-enabled NO -collect-test-diagnostics never \
  -derivedDataPath "$derived_data" \
  -packageCachePath "$package_cache" \
  -resultBundlePath "$output_dir/RoutePlanner.xcresult" \
  -only-testing:"${OUTBOUND_UI_ONLY_TESTING:-OutboundUITests/LoopPlannerPresentationUITests}" \
  OUTBOUND_APP_TEST_MODE=YES CODE_SIGNING_ALLOWED=NO test > "$output_dir/xcodebuild.log" 2>&1
completed=yes
printf 'Route planner UI regression passed. Results: %s\n' "$output_dir"

#!/bin/zsh
set -euo pipefail

script_dir=${0:A:h}
repo_dir=${script_dir:h}
destination=""
prepare_only=0
completion_feedback_only=0
for argument in "$@"; do
  case "$argument" in
    --prepare-only) prepare_only=1 ;;
    --workout-completion-feedback) completion_feedback_only=1 ;;
    --help|-h) print "Usage: $0 [id=SIMULATOR_ID | 'platform=iOS Simulator,name=NAME,OS=VERSION'] [--prepare-only] [--workout-completion-feedback]"; exit 0 ;;
    --*) print -u2 "Unknown option: $argument"; exit 1 ;;
    *) [[ -z "$destination" ]] || { print -u2 "Supply one simulator destination."; exit 1; }; destination="$argument" ;;
  esac
done
for dependency in xcrun xcodebuild node npm python3 curl lsof plutil; do
  command -v "$dependency" >/dev/null || { print -u2 "Missing prerequisite: $dependency"; exit 1; }
done
for fixture_port in 28479 28480 28481; do
  if lsof -nP "-iTCP:$fixture_port" -sTCP:LISTEN -t >/dev/null 2>&1; then
    print -u2 "Synthetic fixture port $fixture_port is occupied. Stop its owner before running UI regression."
    exit 1
  fi
done

owned_simulator=""
booted_existing=""
simulator_id=""
fixture_pid=""
gps_pid=""
result_dir=$(mktemp -d /tmp/plainstride-app-tests.XXXXXX)
fixture_dir="$result_dir/fixture"

stop_owned_process() {
  local owned_pid="$1" initial_signal="$2"
  kill "-$initial_signal" "$owned_pid" >/dev/null 2>&1 || true
  for cleanup_attempt in {1..40}; do
    kill -0 "$owned_pid" >/dev/null 2>&1 || break
    sleep 0.25
  done
  if kill -0 "$owned_pid" >/dev/null 2>&1; then kill -KILL "$owned_pid" >/dev/null 2>&1 || true; fi
  wait "$owned_pid" >/dev/null 2>&1 || true
}

cleanup() {
  local cleanup_exit_code=$?
  trap - EXIT
  [[ -z "$gps_pid" ]] || stop_owned_process "$gps_pid" TERM
  [[ -z "$fixture_pid" ]] || stop_owned_process "$fixture_pid" INT
  # The fixture registers its graceful handler after startup. If startup was
  # interrupted earlier, stop only the PostgreSQL process in our fresh directory.
  if [[ -f "$fixture_dir/postgres/postmaster.pid" ]]; then
    local postgres_pid postgres_command
    IFS= read -r postgres_pid < "$fixture_dir/postgres/postmaster.pid" || true
    if [[ "$postgres_pid" == <-> ]]; then
      postgres_command=$(ps -p "$postgres_pid" -o command= 2>/dev/null || true)
      [[ "$postgres_command" != *"$fixture_dir/postgres"* ]] || stop_owned_process "$postgres_pid" INT
    fi
  fi
  [[ -z "$simulator_id" ]] || xcrun simctl location "$simulator_id" clear >/dev/null 2>&1 || true
  if [[ -n "$owned_simulator" ]]; then
    xcrun simctl shutdown "$owned_simulator" >/dev/null 2>&1 || true
    xcrun simctl delete "$owned_simulator" >/dev/null 2>&1 || true
  elif [[ -n "$booted_existing" ]]; then
    xcrun simctl shutdown "$booted_existing" >/dev/null 2>&1 || true
  fi
  exit "$cleanup_exit_code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

print "Results and prerequisite logs: $result_dir"
cd "$repo_dir"
if [[ ! -x backend/node_modules/.bin/prisma || ! -x backend/node_modules/.bin/tsc || ! -d backend/node_modules/embedded-postgres ]]; then
  npm --prefix backend ci > "$result_dir/backend-prepare.log" 2>&1
fi
npm --prefix backend run db:generate >> "$result_dir/backend-prepare.log" 2>&1
npm --prefix backend run build >> "$result_dir/backend-prepare.log" 2>&1
OUTBOUND_DIRECT_EDIT_OUTPUT="$fixture_dir" \
  node backend/scripts/fixtures/direct-workout-edits.mjs > "$result_dir/fixture.log" 2>&1 &
fixture_pid=$!
fixture_ready=0
for readiness_attempt in {1..120}; do
  kill -0 "$fixture_pid" >/dev/null 2>&1 || { tail -20 "$result_dir/fixture.log" >&2; exit 1; }
  if curl --silent --fail --max-time 1 http://127.0.0.1:28481/health > "$result_dir/health.json" \
    && lsof -a -p "$fixture_pid" -iTCP:28480 -sTCP:LISTEN -t >/dev/null 2>&1 \
    && lsof -a -p "$fixture_pid" -iTCP:28481 -sTCP:LISTEN -t >/dev/null 2>&1; then
    python3 -c 'import json,sys; assert json.load(open(sys.argv[1])).get("synthetic") is True' "$result_dir/health.json"
    fixture_ready=1
    break
  fi
  sleep 0.5
done
[[ "$fixture_ready" == 1 ]] || { print -u2 "Synthetic fixture did not become ready; see $result_dir/fixture.log"; exit 1; }

if [[ -z "$destination" ]]; then
  owned_simulator=$(python3 "$script_dir/create-qa-simulator.py" "Plainstride App Tests" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro)
  simulator_id="$owned_simulator"
else
  [[ "$destination" != id=* ]] || destination="platform=iOS Simulator,$destination"
  [[ "$destination" == "platform=iOS Simulator,"* ]] || { print -u2 "Use an iPhone simulator destination."; exit 1; }
  xcrun simctl list --json > "$result_dir/devices.json"
  simulator_id=$(python3 - "$destination" "$result_dir/devices.json" <<'PY'
import json,sys
query=dict(piece.split('=',1) for piece in sys.argv[1].split(',') if '=' in piece)
data=json.load(open(sys.argv[2]));versions={r['identifier']:r['version'] for r in data['runtimes'] if r.get('isAvailable')}
matches=[]
for runtime,devices in data['devices'].items():
    if runtime not in versions: continue
    version=versions[runtime]
    for device in devices:
        if not device.get('isAvailable') or 'iPhone' not in device.get('deviceTypeIdentifier',''): continue
        if query.get('id') and device['udid'] != query['id']: continue
        if query.get('name') and device['name'] != query['name']: continue
        if query.get('OS','latest') != 'latest' and version != query['OS']: continue
        matches.append((tuple(map(int,version.split('.'))),device['udid']))
if query.get('OS','latest') == 'latest' and matches:
    newest=max(v for v,_ in matches); matches=[m for m in matches if m[0] == newest]
if len(matches) != 1: sys.exit('Destination must resolve to one available iPhone; use id=SIMULATOR_ID for ambiguous names.')
print(matches[0][1])
PY
  )
  simulator_state=$(xcrun simctl list devices --json | python3 -c 'import json,sys; print(next(d["state"] for group in json.load(sys.stdin)["devices"].values() for d in group if d["udid"] == sys.argv[1]))' "$simulator_id")
  [[ "$simulator_state" == Booted ]] || booted_existing="$simulator_id"
fi
destination="platform=iOS Simulator,id=$simulator_id"
xcrun simctl bootstatus "$simulator_id" -b > "$result_dir/simulator-boot.log" 2>&1
xcrun simctl location "$simulator_id" set 47.6101,-122.2015
(
  trap - EXIT
  trap 'exit 0' INT TERM
  while true; do
    xcrun simctl location "$simulator_id" set 47.6101,-122.2015 || exit 1
    sleep 5
  done
) > "$result_dir/gps.log" 2>&1 &
gps_pid=$!
print "Prepared simulator: $simulator_id"
if [[ "$prepare_only" == 1 ]]; then
  print "Prerequisites ready; no app build or tests requested. Cleaning up owned resources."
  exit 0
fi

# Keep a reused destination's app data while replacing only this project's test
# runner. Prepare-only intentionally returns before touching installed runners.
python3 - "$simulator_id" "$result_dir/runner-reset.log" <<'PY'
import json,subprocess,sys
device,log_path=sys.argv[1:]
bundle='plainstride.outbound.uitests.xctrunner'
with open(log_path,'w') as log:
    apps=subprocess.run(['xcrun','simctl','listapps',device],capture_output=True,check=True,timeout=30)
    converted=subprocess.run(['plutil','-convert','json','-o','-','-'],input=apps.stdout,capture_output=True,check=True,timeout=10)
    if bundle in json.loads(converted.stdout):
        stopped=subprocess.run(['xcrun','simctl','terminate',device,bundle],capture_output=True,text=True,timeout=30)
        log.write(stopped.stdout+stopped.stderr)
        if stopped.returncode not in (0,3):
            sys.exit(f'Could not stop the project UI test runner; see {log_path}')
        removed=subprocess.run(['xcrun','simctl','uninstall',device,bundle],capture_output=True,text=True,timeout=30)
        log.write(removed.stdout+removed.stderr)
        if removed.returncode:
            sys.exit(f'Could not remove the installed project UI test runner; see {log_path}')
        log.write('Removed only the project UI test runner; Outbound app data retained.\n')
    else:
        log.write('No project UI test runner installed.\n')
PY

test_selection=(-only-testing:OutboundUITests)
test_scheme=OutboundAppTests
test_build_flags=(-quiet -jobs 2)
test_build_settings=(OUTBOUND_APP_TEST_MODE=YES 'OTHER_SWIFT_FLAGS=$(inherited) -D OUTBOUND_ENABLE_SOCIAL')
if [[ "$completion_feedback_only" == 1 ]]; then
  test_selection=(
    -only-testing:OutboundUITests/DirectWorkoutEditUITests/testWorkoutCompletionLookupFailureToastAndRetry
    -only-testing:OutboundUITests/DirectWorkoutEditUITests/testWorkoutCompletionOpensCachedActivityBeforeRefreshFinishes
  )
  test_scheme=Outbound
  test_build_flags=()
  test_build_settings=()
  print "Running only Workout completion feedback and cached-lookup regressions on $destination"
else
  print "Running non-Spanish UI regression with approved language/appearance launch checks on $destination"
fi
print "Results: $result_dir/AppTests.xcresult"
touch "$result_dir/events.jsonl"
xcodebuild "${test_build_flags[@]}" \
  -project ios/Outbound/Outbound.xcodeproj \
  -scheme "$test_scheme" \
  -destination "$destination" \
  -derivedDataPath "$result_dir/DerivedData" \
  -resultBundlePath "$result_dir/AppTests.xcresult" \
  -resultStreamPath "$result_dir/events.jsonl" \
  CODE_SIGNING_ALLOWED=NO "${test_build_settings[@]}" \
  -parallel-testing-enabled NO \
  -collect-test-diagnostics never \
  "${test_selection[@]}" \
  -skip-testing:OutboundUITests/DirectWorkoutEditUITests/testNarrowLargestSpanishDark \
  -skip-testing:OutboundUITests/DirectWorkoutEditUITests/testNarrowLargestCatalogDetailsUse \
  -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 180 \
  -maximum-test-execution-time-allowance 360 \
  test

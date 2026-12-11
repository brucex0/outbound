#!/usr/bin/env python3
"""Bounded installer regression: all build/sign/install commands are fake."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("watch_selection", ROOT / "scripts/lib/select-watch-device.py")
selection = importlib.util.module_from_spec(spec)
spec.loader.exec_module(selection)


def device(identifier="watch-core", name="Rui’s\u00a0Apple Watch", kind="appleWatch", platform="watchOS"):
    return {"identifier": identifier, "hardwareProperties": {"platform": platform, "deviceType": kind,
            "reality": "physical", "udid": identifier + "-udid"},
            "connectionProperties": {"pairingState": "paired", "transportType": "localNetwork", "tunnelState": "connected"},
            "deviceProperties": {"name": name}}


def payload(*devices):
    return {"info": {"outcome": "success"}, "result": {"devices": list(devices)}}


class SelectionTests(unittest.TestCase):
    def test_current_and_legacy_fields_and_selectors(self):
        for current in (False, True):
            watch = device()
            if current:
                watch["properties"] = {"hardware": watch.pop("hardwareProperties"),
                                       "connection": watch.pop("connectionProperties"),
                                       "state": watch.pop("deviceProperties")}
            for selector in ("", "watch-core", "watch-core-udid", "Rui’s Apple Watch", "Rui’s\u00a0Apple Watch"):
                self.assertEqual(selection.select_watch(payload(watch), selector)[0], "watch-core")

    def test_ambiguity_missing_and_wrong_selector(self):
        for inventory, selector in [(payload(), ""), (payload(device(), device("second")), ""),
                                    (payload(device()), "unknown")]:
            with self.assertRaises(ValueError):
                selection.select_watch(inventory, selector)

    def test_excludes_unavailable_unpaired_simulator_and_non_watch(self):
        invalid = []
        for key, value in [("pairingState", "unpaired"), ("tunnelState", "connecting"),
                           ("transportType", "sameMachine")]:
            watch = device(); watch["connectionProperties"][key] = value; invalid.append(watch)
        watch = device(); watch["connectionProperties"].update(transportType="none", tunnelState="disconnected"); invalid.append(watch)
        watch = device(); watch["hardwareProperties"]["reality"] = "simulated"; invalid.append(watch)
        watch = device(); watch["visibilityClass"] = "simulators"; invalid.append(watch)
        invalid.extend([device(kind="iPhone", platform="iOS"), device(kind="iPad", platform="iOS")])
        for watch in invalid:
            with self.assertRaises(ValueError):
                selection.select_watch(payload(watch))

    def test_invalid_outcome_shape_and_udid(self):
        watch = device(); del watch["hardwareProperties"]["udid"]
        for inventory in [payload(watch), {"info": {"outcome": "failure"}},
                          {"info": {"outcome": "success"}, "result": {"devices": {}}}]:
            with self.assertRaises(ValueError):
                selection.select_watch(inventory)


FAKE_TOOL = r'''#!/usr/bin/env python3
import json, os, pathlib, plistlib, sys
name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ['MOCK_COMMAND_LOG'], 'a') as log:
    log.write(json.dumps([name] + args) + '\n')
if name == 'git':
    if 'rev-parse' in args: print('mock-revision')
elif name == 'security':
    if 'find-identity' in args: print('1) identity "Apple Development: Mock (WT54K7D7VH)"')
elif name == 'xcodebuild':
    derived = pathlib.Path(args[args.index('-derivedDataPath') + 1])
    watch = args[args.index('-scheme') + 1] == 'Plainstride Watch'
    simulator = 'Simulator' in args[args.index('-destination') + 1]
    product = 'Debug-watchos' if watch else ('Debug-iphonesimulator' if simulator else 'Debug-iphoneos')
    executable = 'Plainstride Watch' if watch else 'Outbound'
    app = derived / 'Build/Products' / product / (executable + '.app')
    app.mkdir(parents=True)
    with open(app / 'Info.plist', 'wb') as info:
        plistlib.dump({'CFBundleExecutable': executable, 'CFBundleIdentifier': 'plainstride.outbound.watchkitapp' if watch else 'plainstride.outbound', 'CFBundleShortVersionString': '1.0', 'CFBundleVersion': '1'}, info)
    (app / executable).write_text('fake-executable')
    (app / (executable + '.debug.dylib')).write_text('fake-dylib')
elif name == 'codesign':
    sys.exit(int(os.environ.get('MOCK_CODESIGN_STATUS', '0')))
elif name == 'xcrun':
    if args[:3] == ['devicectl', 'list', 'devices']:
        if '--json-output' in args:
            pathlib.Path(args[args.index('--json-output') + 1]).write_text(os.environ['MOCK_INVENTORY'])
        else: print('Bruce main 00008150-000A1194026A401C available')
    elif args[:4] == ['devicectl', 'device', 'install', 'app']:
        sys.exit(int(os.environ.get('MOCK_INSTALL_STATUS', '0')))
'''


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="watch-installer-test-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "scripts/lib").mkdir(parents=True)
        for path in ["scripts/build-install-bruce-main.sh", "scripts/lib/select-watch-device.py"]:
            shutil.copy2(ROOT / path, self.root / path)
        script = self.root / "scripts/build-install-bruce-main.sh"
        # Only the sandbox copy redirects fixed caches; production paths stay unchanged.
        script.write_text(script.read_text().replace('/tmp/outbound-latest-build', str(self.root / 'phone-cache'))
                          .replace('/tmp/outbound-latest-watch-build', str(self.root / 'watch-cache')))
        mockbin = self.root / "bin"; mockbin.mkdir()
        tool = mockbin / "fake-tool"; tool.write_text(FAKE_TOOL); tool.chmod(0o755)
        for name in ['xcodebuild', 'xcrun', 'codesign', 'security', 'git']:
            (mockbin / name).symlink_to(tool)
        self.env = {**os.environ, 'PATH': str(mockbin) + ':' + os.environ['PATH'],
                    'DERIVED_DATA_PATH': str(self.root / 'derived'),
                    'MOCK_COMMAND_LOG': str(self.root / 'commands.jsonl'), 'MOCK_INVENTORY': json.dumps(payload(device()))}
        self.env.pop('WATCH_DEVICE_ID', None)
        self.env.pop('SIMULATOR_ID', None)
        self.env['CORE_DEVICE_ID'] = '00008150-000A1194026A401C'

    def run_helper(self, *args, expected=0):
        result = subprocess.run(['bash', str(self.root / 'scripts/build-install-bruce-main.sh'), *args],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        path = self.root / 'commands.jsonl'
        return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

    def test_watch_install_launch_destination_provenance_and_separate_cache(self):
        commands = self.run_helper('--watch', 'watch-core-udid', '--launch')
        build = next(c for c in commands if c[0] == 'xcodebuild')
        self.assertIn('platform=watchOS,id=watch-core-udid', build)
        self.assertIn('-allowProvisioningDeviceRegistration', build)
        self.assertIn('-allowProvisioningUpdates', build)
        self.assertIn('Plainstride Watch', build)
        installed = next(c for c in commands if c[:5] == ['xcrun', 'devicectl', 'device', 'install', 'app'])
        self.assertEqual(installed[installed.index('--device') + 1], 'watch-core')
        self.assertIn('watch-cache/Debug-watchos/Plainstride Watch.app', installed[-1])
        launched = next(c for c in commands if c[:5] == ['xcrun', 'devicectl', 'device', 'process', 'launch'])
        self.assertEqual(launched[-1], 'plainstride.outbound.watchkitapp')
        provenance = json.loads((self.root / 'watch-cache/Debug-watchos/build-provenance.json').read_text())
        self.assertNotEqual(provenance['debug_dylib_sha256'], 'absent')
        self.assertFalse((self.root / 'phone-cache').exists())

    def test_unsigned_watch_build_has_no_discovery_install_or_cache(self):
        commands = self.run_helper('--watch', '--build-only')
        build = next(c for c in commands if c[0] == 'xcodebuild')
        self.assertIn('generic/platform=watchOS', build)
        self.assertIn('CODE_SIGNING_ALLOWED=NO', build)
        self.assertFalse(any(c[0] in ['xcrun', 'codesign'] for c in commands))
        self.assertFalse((self.root / 'watch-cache').exists())

    def test_missing_and_ambiguous_selection_stop_before_build(self):
        self.env['MOCK_INVENTORY'] = json.dumps(payload(device(), device('second')))
        commands = self.run_helper('--watch', expected=1)
        self.assertFalse(any(c[0] == 'xcodebuild' for c in commands))

    def test_environment_selector(self):
        self.env['WATCH_DEVICE_ID'] = 'watch-core'
        self.run_helper('--watch')

    def test_signature_failure_stops_before_install(self):
        self.env['MOCK_CODESIGN_STATUS'] = '1'
        commands = self.run_helper('--watch', expected=1)
        self.assertFalse(any(c[:5] == ['xcrun', 'devicectl', 'device', 'install', 'app'] for c in commands))

    def test_install_failure_does_not_launch(self):
        self.env['MOCK_INSTALL_STATUS'] = '1'
        commands = self.run_helper('--watch', '--launch', expected=1)
        self.assertFalse(any(c[:5] == ['xcrun', 'devicectl', 'device', 'process', 'launch'] for c in commands))

    def test_target_and_phone_flags_conflict_before_tools(self):
        for args in [('--simulator',), ('--all-devices',), ('--with-social',),
                     ('--analytics-debug', '--launch'), ('--build-only', '--launch')]:
            self.assertEqual(self.run_helper('--watch', *args, expected=2), [])

    def test_default_phone_still_builds_installs_and_launches_phone(self):
        commands = self.run_helper('--launch')
        build = next(c for c in commands if c[0] == 'xcodebuild')
        self.assertIn('Outbound', build)
        self.assertIn('generic/platform=iOS', build)
        launched = next(c for c in commands if c[:5] == ['xcrun', 'devicectl', 'device', 'process', 'launch'])
        self.assertEqual(launched[-1], 'plainstride.outbound')
        self.assertFalse((self.root / 'watch-cache').exists())

    def test_all_devices_still_excludes_watch(self):
        self.env['MOCK_INVENTORY'] = json.dumps(payload(device(), device('phone-one', 'Phone One', 'iPhone', 'iOS'),
                                                       device('phone-two', 'Phone Two', 'iPhone', 'iOS')))
        commands = self.run_helper('--all-devices')
        installs = [c for c in commands if c[:5] == ['xcrun', 'devicectl', 'device', 'install', 'app']]
        self.assertEqual({c[c.index('--device') + 1] for c in installs}, {'phone-one', 'phone-two'})


if __name__ == '__main__':
    unittest.main()

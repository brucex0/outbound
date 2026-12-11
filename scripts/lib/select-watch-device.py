#!/usr/bin/env python3
"""Select one reachable physical Watch from CoreDevice's JSON scripting output."""
import json
import sys


def select_watch(payload, selector=""):
    if payload["info"]["outcome"] != "success":
        raise ValueError("CoreDevice did not report success")
    devices = payload["result"]["devices"]
    if not isinstance(devices, list):
        raise ValueError("result.devices is not an array")
    targets = {}
    for device in devices:
        properties = device.get("properties", {})
        hardware = properties.get("hardware", device.get("hardwareProperties", {}))
        connection = properties.get("connection", device.get("connectionProperties", {}))
        state = properties.get("state", device.get("deviceProperties", {}))
        if (hardware.get("platform") != "watchOS"
                or hardware.get("deviceType", "").lower() != "applewatch"
                or hardware.get("reality") not in (None, "physical")
                or device.get("visibilityClass") == "simulators"
                or connection.get("transportType") == "sameMachine"):
            continue
        name = " ".join(state.get("name", "Apple Watch").split()) or "Apple Watch"
        tunnel = connection.get("state", connection.get("tunnelState"))
        reachable = connection.get("transportType") in ("usb", "wired", "localNetwork") or tunnel == "connected"
        if connection.get("pairingState") != "paired" or not reachable or tunnel == "connecting":
            print(f"Skipping {name}: pairing={connection.get('pairingState')}, "
                  f"transport={connection.get('transportType')}, tunnel={tunnel}", file=sys.stderr)
            continue
        identifier = device["identifier"]
        udid = hardware.get("udid")
        if not all(isinstance(value, str) and value and not any(c.isspace() for c in value)
                   for value in (identifier, udid)):
            raise ValueError("eligible Watch has an invalid CoreDevice identifier or hardware UDID")
        targets[identifier] = (identifier, name, udid)
    normalized = " ".join(selector.split())
    matches = [target for target in targets.values() if not normalized or normalized in target]
    if len(matches) != 1:
        names = ", ".join(f"{name} ({udid})" for _, name, udid in targets.values()) or "none"
        raise ValueError(f"Expected exactly one available paired Watch; matched {len(matches)}. "
                         f"Eligible Watches: {names}. Use --watch NAME_OR_ID or WATCH_DEVICE_ID.")
    return matches[0]


def main():
    try:
        with open(sys.argv[1], encoding="utf-8") as inventory:
            target = select_watch(json.load(inventory), sys.argv[3] if len(sys.argv) > 3 else "")
        with open(sys.argv[2], "w", encoding="utf-8") as output:
            output.write("\t".join(target) + "\n")
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        print(f"Watch discovery failed: {type(error).__name__}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

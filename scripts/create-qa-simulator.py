#!/usr/bin/env python3
"""Create a temporary simulator within the shared QA inventory limit."""

import fcntl
import json
import os
from pathlib import Path
import pwd
import stat
import subprocess
import sys
import uuid


MAX_SIMULATORS = 3


def create_simulator(arguments):
    # Use the account home so every local checkout acquires the same kernel lock.
    account_home = Path(pwd.getpwuid(os.getuid()).pw_dir)
    lock_dir = account_home / "Library/Caches/Outbound/qa-leases"
    lock_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    if lock_dir.is_symlink() or lock_dir.stat().st_uid != os.getuid():
        raise ValueError("The QA lease directory must be owned by this user and must not be a symlink.")

    lock_fd = os.open(lock_dir / "simulator-create.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        lock_info = os.fstat(lock_fd)
        if lock_info.st_uid != os.getuid() or not stat.S_ISREG(lock_info.st_mode):
            raise ValueError("The simulator creation lock must be a regular file owned by this user.")
        fcntl.flock(lock_fd, fcntl.LOCK_EX)

        inventory = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "--json"]))
        devices = inventory.get("devices") if isinstance(inventory, dict) else None
        if not isinstance(devices, dict) or any(not isinstance(group, list) for group in devices.values()):
            raise ValueError("Unexpected JSON from xcrun simctl list devices --json.")
        count = sum(len(group) for group in devices.values())
        if count >= MAX_SIMULATORS:
            raise ValueError(
                f"CoreSimulator has {count} installed devices (limit {MAX_SIMULATORS}).\n"
                "Inspect device IDs with 'xcrun simctl list devices'. Wait for task cleanup,\n"
                "or remove a retired task-owned device with 'xcrun simctl delete <UDID>' and retry."
            )

        # Keep the lease held by simctl if the helper exits during creation.
        simulator_id = subprocess.check_output(
            ["xcrun", "simctl", "create", *arguments], text=True, pass_fds=(lock_fd,)
        ).strip()
        try:
            uuid.UUID(simulator_id)
        except ValueError:
            raise ValueError("Unexpected device ID from CoreSimulator. Inspect 'xcrun simctl list devices'.") from None
        return simulator_id
    finally:
        os.close(lock_fd)


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        sys.exit(f"Usage: {sys.argv[0]} NAME DEVICE_TYPE [RUNTIME]")
    try:
        print(create_simulator(sys.argv[1:]))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Unable to create a temporary simulator. {error}")

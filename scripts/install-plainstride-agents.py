#!/usr/bin/env python3
"""Install all tracked Plainstride agent profiles (Python 3.11+)."""

import argparse
import pathlib
import re
import sys
import tomllib


ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE_DIRECTORY = ROOT / "config/codex/agents"


def installation_plan(source: pathlib.Path, destination: pathlib.Path,
                      force: bool) -> list[tuple[pathlib.Path, bytes]]:
    """Validate every source and destination before making any changes."""
    sources = sorted(source.glob("plainstride-*.toml"))
    if not sources:
        raise ValueError(f"no Plainstride profiles found in {source}")
    names = set()
    plan = []
    if destination.exists() and not destination.is_dir():
        raise ValueError(f"destination is not a directory: {destination}")
    for profile in sources:
        content = profile.read_bytes()
        config = tomllib.loads(content.decode("utf-8"))
        name = config.get("name")
        if not isinstance(name, str) or not re.fullmatch(r"plainstride_[a-z_]+", name):
            raise ValueError(f"{profile}: invalid Plainstride agent name")
        if name in names:
            raise ValueError(f"{profile}: duplicate agent name {name}")
        names.add(name)
        for key, expected in (("model", "gpt-6.1-sol"),
                              ("model_reasoning_effort", "medium")):
            if config.get(key) != expected:
                raise ValueError(f"{profile}: {key} must be {expected!r}")
        for key in ("description", "developer_instructions"):
            if not isinstance(config.get(key), str) or not config[key].strip():
                raise ValueError(f"{profile}: {key} must be a non-empty string")
        target = destination / profile.name
        if target.is_symlink() or (target.exists() and not target.is_file()):
            raise ValueError(f"refusing non-regular target: {target}")
        if target.exists():
            if target.read_bytes() == content:
                continue
            if not force:
                raise ValueError(f"differing installed profile: {target}; "
                                 "review it and use --force to replace")
        plan.append((target, content))
    return plan


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--destination", type=pathlib.Path,
                        default=pathlib.Path.home() / ".codex/agents",
                        help="agent directory (default: ~/.codex/agents)")
    parser.add_argument("--force", action="store_true",
                        help="replace differing installed profile files")
    args = parser.parse_args()
    try:
        plan = installation_plan(SOURCE_DIRECTORY, args.destination, args.force)
        if plan:
            args.destination.mkdir(parents=True, exist_ok=True)
        for target, content in plan:
            target.write_bytes(content)
            print(f"Installed: {target}")
        if not plan:
            print("All Plainstride profiles already current.")
    except (OSError, ValueError) as exc:
        print(f"Installation failed: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

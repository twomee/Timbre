#!/usr/bin/env python3
"""Checks that the built app carries the package version from `control`.

    scripts/check_app_version.py <Timbre.app/Info.plist> <control>

The app's Info.plist must have TMBPackageVersion equal to control's Version
(for example 1.0.0~beta1) and CFBundleShortVersionString equal to its numeric
base (1.0.0). App/Makefile writes both; this catches a build that skipped it.
Exits 1 with the mismatch.
"""

from __future__ import annotations

import plistlib
import re
import sys
from pathlib import Path


def control_version(control: str) -> str:
    match = re.search(r"^Version:[ \t]*(\S+)[ \t]*$", control, re.M)
    if not match:
        raise ValueError("control has no Version")
    return match.group(1)


def numeric_base(version: str) -> str:
    return re.split(r"[~+-]", version, maxsplit=1)[0]


def problems(info: dict, version: str) -> list[str]:
    want = {
        "TMBPackageVersion": version,
        "CFBundleShortVersionString": numeric_base(version),
    }
    return [
        f"{key} is {info.get(key)!r}, expected {value!r}"
        for key, value in want.items()
        if info.get(key) != value
    ]


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__.strip().split("\n\n")[1], file=sys.stderr)
        return 2
    info = plistlib.loads(Path(argv[0]).read_bytes())
    version = control_version(Path(argv[1]).read_text())
    found = problems(info, version)
    for line in found:
        print(f"check_app_version: {line}", file=sys.stderr)
    if not found:
        print(f"check_app_version: {version} (short {numeric_base(version)})")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

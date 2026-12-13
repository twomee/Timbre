#!/usr/bin/env python3
"""Fails if App/Timbre-Bridging-Header.h and the SwiftPM umbrella headers
(GEQCore.h, TimbreStoreObjC.h) name different headers.

Why: the Theos app build sees the C engine and ObjC store only through the
bridging header, SwiftPM only through the umbrellas. If they drift, TimbreKit
compiles in one build and not the other.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRIDGE = ROOT / "App/Timbre-Bridging-Header.h"
UMBRELLAS = (
    ROOT / "TimbreKit/Sources/GEQCore/include/GEQCore.h",
    ROOT / "TimbreKit/Sources/TimbreStoreObjC/include/TimbreStoreObjC.h",
)
INCLUDE = re.compile(r'^\s*#\s*(?:include|import)\s+"([^"]+)"', re.M)


def headers(path: Path) -> set:
    return {Path(name).name for name in INCLUDE.findall(path.read_text())}


def main() -> int:
    bridged = headers(BRIDGE)
    wanted = set().union(*(headers(p) for p in UMBRELLAS))
    if bridged == wanted:
        return 0
    for name in sorted(wanted - bridged):
        print(f"{BRIDGE.name}: missing {name} (in an umbrella header)", file=sys.stderr)
    for name in sorted(bridged - wanted):
        print(f"{BRIDGE.name}: extra {name} (in no umbrella header)", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

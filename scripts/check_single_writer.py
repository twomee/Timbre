#!/usr/bin/env python3
"""Guards the single-writer rule of docs/STORE.md in the tweak.

SpringBoard (the tweak) may write only `seen.*`, through
-[TMBStore recordSeenDeviceId:kind:name:]. Every other TMBStore writer belongs
to the app. The writers are read from Shared/TMBStore.h (instance methods whose
first selector piece starts with set/add/rename/delete/forget/record), so a new
setter is covered without editing this script. Exits 1 if Tweak/ calls one.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ALLOWED = {"recordSeenDeviceId"}

header = (ROOT / "Shared" / "TMBStore.h").read_text()
writers = set(
    re.findall(
        r"^-\s*\([^)]*\)\s*((?:set|add|rename|delete|forget|record)[A-Za-z]*):",
        header,
        re.M,
    )
)
if not writers:
    print(
        "check_single_writer: found no TMBStore writers; the pattern is stale",
        file=sys.stderr,
    )
    sys.exit(1)

bad = []
for path in sorted((ROOT / "Tweak").rglob("*")):
    if path.suffix not in {".m", ".x", ".xm", ".mm", ".h"}:
        continue
    for lineno, line in enumerate(path.read_text().splitlines(), 1):
        for name in writers - ALLOWED:
            if re.search(rf"\b{name}:", line):
                bad.append(
                    f"{path.relative_to(ROOT)}:{lineno}: {name}: (only the app writes it)"
                )

if bad:
    print("\n".join(bad), file=sys.stderr)
    sys.exit(1)
print(
    f"single writer: Tweak/ calls none of {len(writers - ALLOWED)} app-only TMBStore writers"
)

#!/usr/bin/env python3
"""Fails if total line coverage in a `gcov -n` report is below a threshold.

Usage: check_coverage.py <gcov-output.txt> <min-percent>
"""

import re
import sys


def main() -> int:
    report, minimum = sys.argv[1], float(sys.argv[2])
    text = open(report, encoding="utf-8").read()
    pattern = re.compile(r"File '([^']+)'\nLines executed:([\d.]+)% of (\d+)")
    covered = total = 0.0
    for path, pct, lines in pattern.findall(text):
        if "/Shared/" not in path:
            continue  # only production code counts
        covered += float(pct) / 100.0 * int(lines)
        total += int(lines)
        print(f"{pct:>7}%  {path}")
    if total == 0:
        print("no coverage data for Shared/ sources", file=sys.stderr)
        return 1
    overall = 100.0 * covered / total
    print(f"total: {overall:.1f}% (minimum {minimum:.0f}%)")
    return 0 if overall >= minimum else 1


if __name__ == "__main__":
    sys.exit(main())

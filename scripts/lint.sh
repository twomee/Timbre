#!/usr/bin/env bash
# Runs every linter/formatter exactly as CI does. `--fix` rewrites files.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v pre-commit >/dev/null; then
	echo "pre-commit not found: pip install pre-commit" >&2
	exit 1
fi

# Root.plist is generated; fail if someone edited it by hand.
python3 scripts/gen_root_plist.py >/dev/null
if ! git diff --quiet -- Prefs/Resources/Root.plist; then
	echo "Prefs/Resources/Root.plist is out of date with scripts/gen_root_plist.py" >&2
	[[ "${1:-}" == "--fix" ]] || exit 1
fi

pre-commit run --all-files

# Swift format/lint. Needs the Swift toolchain (macOS); the Ubuntu lint job has
# none, so there it is skipped and the macOS `swift` CI job runs the same check.
if command -v swift >/dev/null; then
	if [[ "${1:-}" == "--fix" ]]; then
		swift format --in-place --recursive Package.swift TimbreKit
	fi
	swift format lint --strict --recursive Package.swift TimbreKit
elif [[ -n "${CI:-}" ]]; then
	echo "swift not found: skipping swift format (the swift CI job runs it)" >&2
else
	echo "swift not found: install the Swift toolchain to lint Swift" >&2
	exit 1
fi

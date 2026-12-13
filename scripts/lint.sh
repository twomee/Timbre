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

# The app icon is generated too; fail if the PNGs drift from the script.
if [[ "${1:-}" == "--fix" ]]; then
	python3 scripts/gen_app_icon.py >/dev/null
fi
python3 scripts/gen_app_icon.py --check

# The app's bridging header must name the same headers as the SwiftPM umbrellas.
python3 scripts/check_bridging_header.py

pre-commit run --all-files

# Swift format/lint. The Ubuntu CI job sets SKIP=swift-format (the macOS `swift`
# CI job, which pins Xcode, runs the check instead); the Ubuntu image's own
# toolchain would otherwise run a different swift-format version. Anywhere else
# it runs, and a missing toolchain is an error.
if [[ ",${SKIP:-}," == *",swift-format,"* ]]; then
	echo "swift format: skipped (SKIP=swift-format)" >&2
elif ! command -v swift >/dev/null; then
	echo "swift not found: install the Swift toolchain to lint Swift (or set SKIP=swift-format)" >&2
	exit 1
else
	if [[ "${1:-}" == "--fix" ]]; then
		swift format --in-place --recursive Package.swift TimbreKit App
	fi
	swift format lint --strict --recursive Package.swift TimbreKit App
fi

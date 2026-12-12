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

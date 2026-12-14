#!/usr/bin/env bash
# Checks a built app binary against the AutoEq search flavour it was built as.
#
#   scripts/check_autoeq_linkage.sh <path to Timbre.app/Timbre> <AUTOEQ_SEARCH: 0|1>
#
# 1 (search on): the app must link NSURLSession, so the check below is not vacuous.
# 0 (the owner's kill switch): it must not; App/Makefile leaves the network
# adapters out, so the binary has no code that can reach AutoEq.
set -euo pipefail
app=$1
flavour=$2
test -f "$app" || { echo "no app binary at $app"; exit 1; }
count=$(nm -m "$app" | grep -c NSURLSession || true)
case $flavour in
1)
	[ "$count" -gt 0 ] || { echo "AUTOEQ_SEARCH=1 but the app does not link NSURLSession"; exit 1; }
	echo "AUTOEQ_SEARCH=1: the app links NSURLSession ($count symbol lines)"
	;;
0)
	[ "$count" -eq 0 ] || { echo "AUTOEQ_SEARCH=0 but the app still links NSURLSession"; exit 1; }
	echo "AUTOEQ_SEARCH=0: no network code in the app"
	;;
*)
	echo "AUTOEQ_SEARCH must be 0 or 1, not '$flavour'"
	exit 2
	;;
esac

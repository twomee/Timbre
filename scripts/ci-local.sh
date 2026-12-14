#!/usr/bin/env bash
# Run every check from .github/workflows/ci.yml and security.yml on this Mac,
# so GitHub Actions minutes are not needed. Keep it in step with those files.
#
#   scripts/ci-local.sh            all jobs
#   scripts/ci-local.sh lint swift  only the named jobs (lint test swift build security)
#
# Differences from GitHub CI, on purpose:
#   - build uses this Mac's Xcode iOS SDK for the tweak too (CI uses Theos'
#     patched 16.5 SDK, which is not installed here);
#   - swift uses whatever Xcode is selected (CI pins 26.6), so swift-format
#     output can differ if the toolchains disagree.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export THEOS=${THEOS:-$HOME/theos}
export PATH=/opt/homebrew/bin:$PATH

JOBS=("$@")
[ ${#JOBS[@]} -eq 0 ] && JOBS=(lint test swift build security)
RESULTS=()

step() { printf '\n==> %s\n' "$*"; }

run_job() {
	local name=$1
	shift
	if "$@"; then
		RESULTS+=("PASS  $name")
	else
		RESULTS+=("FAIL  $name")
		return 1
	fi
}

job_lint() {
	step "lint"
	./scripts/lint.sh
}

job_test() {
	step "C tests, sanitizers, coverage >= 80%"
	make -C tests run
	make -C tests sanitize
	make -C tests coverage MIN_COVERAGE=80
}

job_swift() {
	step "swift format, swift test, TimbreKit coverage >= 80%"
	swift format lint --strict --recursive Package.swift TimbreKit App
	swift test --enable-code-coverage
	local bin prof
	bin=$(find "$(swift build --show-bin-path)" -path '*.xctest/Contents/MacOS/*' -type f | head -1)
	prof=$(swift test --show-codecov-path | xargs dirname)/default.profdata
	xcrun llvm-cov report "$bin" -instr-profile "$prof" TimbreKit/Sources/TimbreKit/*.swift TimbreKit/Sources/TimbreKit/AutoEq/*.swift \
		>/tmp/timbre-coverage.txt
	python3 - <<'PY'
import sys
total = [l for l in open("/tmp/timbre-coverage.txt") if l.startswith("TOTAL")][0].split()
lines_cover = float(total[9].rstrip("%"))
print(f"TimbreKit line coverage: {lines_cover}%")
sys.exit(0 if lines_cover >= 80 else 1)
PY
}

job_build() {
	step "objc tests, package build, package checks"
	make objc-test
	rm -rf packages deb
	make package FINALPACKAGE=1 \
		TARGET="iphone:clang:$(xcrun --sdk iphoneos --show-sdk-version):15.0" \
		SYSROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
	local deb
	deb=$(ls packages/*.deb)
	mkdir -p deb/data
	(cd deb && ar -x "$ROOT/$deb")
	tar -xf deb/data.tar.* -C deb/data
	tar -tf deb/data.tar.* | sed 's|^\./||' | sort >deb/contents.txt
	for f in var/jb/Applications/Timbre.app/Timbre \
		var/jb/Applications/Timbre.app/Info.plist \
		var/jb/Library/MobileSubstrate/DynamicLibraries/Timbre.dylib; do
		grep -qx "$f" deb/contents.txt || { echo "missing from the .deb: $f"; return 1; }
	done
	if grep -E '^var/jb/Library/(PreferenceLoader|PreferenceBundles)/.' deb/contents.txt; then
		echo "the .deb still ships a Settings pane"
		return 1
	fi
	python3 scripts/check_arm64e_abi.py --tree deb/data --min-count 2 \
		--allow-arm64-only var/jb/Applications/Timbre.app/Timbre
	test "$(lipo -archs deb/data/var/jb/Applications/Timbre.app/Timbre)" = arm64
	ldid -e deb/data/var/jb/Applications/Timbre.app/Timbre >deb/ent.plist
	python3 - <<'PY'
import plistlib, re
want = {"platform-application", "com.apple.private.security.no-container",
        "com.apple.private.security.no-sandbox"}
docs = re.findall(rb"<\?xml.*?</plist>", open("deb/ent.plist", "rb").read(), re.S)
assert docs, "no entitlements"
for doc in docs:
    got = plistlib.loads(doc)
    assert set(got) == want and all(v is True for v in got.values()), got
print(f"{len(docs)} slice(s): exactly {sorted(want)}")
PY
	echo "package: $deb"
}

job_security() {
	step "gitleaks (full history), trivy (dependencies)"
	gitleaks git --redact --no-banner .
	trivy fs --quiet --exit-code 1 --severity HIGH,CRITICAL --skip-dirs .build --skip-dirs deb .
}

FAILED=0
for job in "${JOBS[@]}"; do
	case $job in
	lint | test | swift | build | security) run_job "$job" "job_$job" || FAILED=1 ;;
	*)
		echo "unknown job: $job (lint test swift build security)"
		exit 2
		;;
	esac
done

printf '\n==> summary\n'
printf '%s\n' "${RESULTS[@]}"
exit $FAILED

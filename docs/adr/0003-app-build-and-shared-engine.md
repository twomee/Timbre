# ADR 0003: Build the app with Theos and share the engine through SwiftPM symlinks

Status: accepted; implemented on branch feat/timbre-app, device verification pending (see `.claude/dev-docs/2026-12-12-globaleq-device-verification.md`, "Plan 3")

## Context

Plan 3 adds a SwiftUI app. It must use the same C engine (response math, gain
cap, profile resolve) and the same Objective-C store and publisher as the
tweak, or the curve it draws and the config it publishes could differ from what
the daemons apply. The package is a Theos project that builds an arm64e dylib,
a preference bundle and a `.deb`, and CI builds it on macOS. The app has to ship
in the same `.deb`. Its logic should also be testable without a device.

## Options

1. **A Theos `application.mk` target with Swift, plus a SwiftPM package for the
   shared code and the host tests.** Theos stays the one build system for the
   package and the `.deb`; SwiftPM is used only for the host tests and as the
   map of shared files. The engine files stay in `Shared/`.
2. **An Xcode project.** Native tooling for Swift and previews, but a second
   build system next to Theos. The `.deb` would need a hand-written bridge
   between the two, CI would need signing and project settings, and the engine
   would be listed in two places.
3. **Copy the engine sources into the app.** Simple to compile, but two copies
   of the DSP and store code drift apart. The gain cap and the schema are
   safety-relevant, so drift is not acceptable.
4. **An arm64e app.** Matches the tweak's slice. Rejected: arm64e is needed
   only by code injected into arm64e system processes. swiftc does not sign
   `class_ro` pointers and clang does, so an arm64e app links as a mixed image
   and the linker turns signing off while the ObjC classes keep signed fixups.
   An arm64 executable runs natively on an arm64e phone.

## Decision

Option 1.

* `Package.swift` defines `GEQCore` (C), `TimbreStoreObjC` (Objective-C) and
  `TimbreKit` (Swift). The C and Objective-C targets are directories of
  checked-in **symlinks into `Shared/`**, because SwiftPM wants a target's
  sources and public headers under one directory. `Shared/` stays the single
  source of truth, and `swift test` and the app compile the same files as the
  daemons.
* `App/Makefile` uses `application.mk`. Its Swift files are `App/Sources/**` and
  all of `TimbreKit/Sources/TimbreKit`, compiled into one module. Its C and
  Objective-C lists are derived with `wildcard` from the symlink directories.
* `App/Timbre-Bridging-Header.h` (picked up by name) exposes the C and store
  headers. It imports `Shared/` headers directly, not the SwiftPM umbrella
  headers, because clang would otherwise find the module map and try to build
  the SwiftPM module. Because it duplicates the umbrella headers' list,
  `scripts/check_bridging_header.py` runs in `scripts/lint.sh` and fails on
  drift.
* The app is **arm64 only**, and `scripts/check_arm64e_abi.py` has an explicit
  allow-list for it: every arm64e slice must use the ptrauth ABI, and only the
  app binary may have no arm64e slice.
* The app builds against **Xcode's iOS SDK**, not Theos' patched 16.5 SDK. Swift
  6 cannot rebuild SwiftUI's interface from an SDK built by Swift 5.8. The
  patched SDK is needed only for the pane's private `Preferences.framework`.
  The deployment target stays iOS 15.0.

## Consequences

* One build and one `.deb`. CI keeps the existing build job and adds the ABI
  tree check, the contents check, the arm64-only check and the entitlements
  check.
* The app needs Xcode's iOS SDK. The Makefile stops with a clear error if it
  finds none. A local build without a patched SDK can build the app but not the
  pane.
* The file list lives in two places (the symlink directories and the bridging
  header). The lint check covers the header. The app's own Swift files
  (`App/Sources`) are not part of the package and so have no unit tests; the
  logic sits in TimbreKit for that reason.
* Adding an engine file means adding a symlink, and the app picks it up with no
  Makefile edit.
* The app still needs a device check (launch, store access, pan versus pinch).

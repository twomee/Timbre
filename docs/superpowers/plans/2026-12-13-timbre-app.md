# Timbre app (plan 3 of 4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A standalone SwiftUI app, Timbre, in the "Studio" look. It edits each
output's Correction and Sound layers on a glowing curve you drag, manages user
presets and remembered outputs, imports AutoEq `ParametricEQ.txt` corrections
from a file or pasted text, and answers "Check my setup", CPU cost included.
The Settings pane shrinks to the basics.

**Architecture:** The app reuses the shared C engine and the ObjC store and
publisher, so it adds no second settings model. The C engine is the same code
the daemon runs; the store and publisher are `TMBStore` and `TMBPublisher`.
Everything testable lives in a Swift package, `TimbreKit`, at the repo root,
tested with `swift test` on macOS. It holds the models, the parser, the curve
math, the diagnostics advice and an observable `AppModel` behind two small
protocols, `SettingsStoring` and `Publishing`. The SwiftUI views are thin.
The app target is built with Theos (`application.mk`, Swift). It compiles the
same TimbreKit sources and reaches C/ObjC through a bridging header. It ships
in the same `.deb`, unsandboxed by entitlements.

**Tech Stack:** Swift 5.9+, SwiftUI (iOS 15+), SwiftPM + XCTest (macOS host
tests), Theos `application.mk`, ObjC/C shared code, `swift format`, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-12-globaleq-app-design.md` (§5.1, §5.2, §5.6, §5.7, §5.9)
**Builds on:** plan 2, `docs/superpowers/plans/2026-12-12-timbre-devices.md`
(branch `feat/timbre-devices`, PR #3). Store contract: `docs/STORE.md`.

**Deferred to plan 4:**
- AutoEq search, and the "Find a correction for <name>?" notification and
  `offerCorrectionForNewDevices` that deep-link into it. Both are blocked by
  the AutoEq-permission release blocker.
- The open-source release (§5.8).

## Global Constraints

- Everything in plans 1 and 2 still holds: rootless, arm64e ABI check on every
  binary in the package, `com.timbreeq.*` identifiers, 24 filters
  (`GEQ_MAX_FILTERS`), the value ranges in `Shared/geq_dsp.h`, event-driven
  only (no polling, no timers except the publish throttle while a gesture is
  live).
- **Single writer** (resolves the plan-2 known limitation):
  - the app is the only writer of `profile.*`, `presets.user` and every
    global key except `enabled`;
  - the Settings pane writes only `enabled`;
  - SpringBoard writes only `seen.*`.
  - Update `docs/STORE.md` and `docs/ARCHITECTURE.md` to say so.
- iOS deployment target 15.0. Dark only (`.preferredColorScheme(.dark)`,
  `UIUserInterfaceStyle` Dark).
  - Accent `#7c6cff`.
  - Secondary accent `#b9b0ff`.
  - Background: a radial gradient `#1d1b3a` → `#0b0b14`.
  - Cards: white at 6 % opacity, corner radius 16.
- Tabs, in order: **EQ · Find · Outputs · Settings**.
- App identity: bundle ID `com.timbreeq.app`, display name `Timbre`, URL
  scheme `timbre` (`timbre://` opens the app on the EQ tab), installed at
  `/var/jb/Applications/Timbre.app`.
- Entitlements: `platform-application`, `com.apple.private.security.no-container`,
  `com.apple.private.security.no-sandbox`. Nothing else.
- Publishing while a gesture is live is throttled to at most 30 per second
  (≥ 33 ms apart). The final value is always published (trailing edge). Each
  publish runs off the main thread (`publishForOutput:` blocks).
- **Filter budget:**
  - Peak filters at 0 dB don't count.
  - If Correction + Sound would exceed 24, the app refuses the change and
    says "Correction (N) + Sound (M) is more than 24 filters". This covers
    choosing a Sound preset, adding a point and importing a correction.
  - An imported correction with more than 24 enabled filters is rejected.
- Import limits: a file or pasted text is at most 64 KB (65536 bytes). Larger
  input is rejected before it is parsed.
- The curve is drawn from the C engine (`geq_profile_resolve` +
  `geq_filter_set_response_db`) at 48 kHz, so what's drawn is what plays.
- Main thread: only UI and store reads/writes (CFPreferences calls are fast).
  Never `publish*` synchronously on the main thread.
- Swift lint/format: `swift format lint --strict` on `TimbreKit/` and `App/`,
  wired into `scripts/lint.sh` / pre-commit.
- Swift coverage: `swift test --enable-code-coverage`; CI fails if TimbreKit's
  line coverage is below 80 %.

## Review Focus

1. **Fast drag, then release:** the curve, the store and the published config
   end on exactly the released value, never one throttle step behind.
   Covered in Task 3: `testThrottleAlwaysPublishesFinalValue`.
2. **The output changes while the app is open:** for example, AirPods connect
   mid-edit.
   - The header and the editing target move to the new output.
   - An edit already made stays saved on the device it was made for.
   - A call route edits the speaker profile, as the pane does
     (`editableOutputForCurrent:`).
   - Covered in Task 3: `testRouteChangeRetargetsEditing`.
3. **Real-world `ParametricEQ.txt` text:**
   - CRLF line endings, a UTF-8 BOM, `OFF` filters, `LS`/`HS` and
     `LSC`/`HSC` spellings, `Fc` with decimals, a missing `Q`, and junk
     lines.
   - Parsing never crashes. It yields the ON filters, or a precise error.
   - Covered in Task 2: `ParametricEQParserTests`.
4. **The 25th filter:** a double-tap that would make 25 filters is refused
   with the budget message, and nothing is written. So is choosing a Sound
   that overflows. Covered in Task 3: `testAddPointRefusedAtBudget`.
5. **No daemon or no route:**
   - With no route, the app shows and edits the speaker.
   - With no daemon answering, "Check my setup" says what to do; it never
     shows blank or crashes.
   - Covered in Task 6: `DiagnosticsAdviceTests`.

---

### Task 1: Store API for the app, and the single writer

**Files:**
- Modify: `Shared/TMBStore.{h,m}`, `docs/STORE.md`, `docs/ARCHITECTURE.md`
- Modify: `Prefs/GEQRootListController.m`, `scripts/gen_root_plist.py`, `Prefs/Resources/Root.plist`
- Test: `tests/objc/TMBStoreTests.m`

**Interfaces:**
- Produces, on `TMBStore`:
  - **User presets:**
    - `- (NSArray<NSDictionary *> *)userPresets`: the decoded entries,
      `{id, name, filters}`.
    - `- (nullable NSString *)addUserPresetNamed:(NSString *)name filters:(NSArray<NSDictionary *> *)filters` returns the new `user.<uuid>`.
      It returns nil when the name is empty after trimming, or when the
      filters don't decode.
    - `- (BOOL)renameUserPreset:(NSString *)presetId to:(NSString *)name`.
    - `- (BOOL)deleteUserPreset:(NSString *)presetId`. Any profile whose
      `soundPresetId` was this preset falls back to `newDeviceDefaultPresetId`
      (the key is removed).
  - **Corrections:**
    - `- (void)setCorrection:(nullable NSDictionary *)correction forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind`. Nil clears it.
    - `- (nullable NSDictionary *)correctionDictForDeviceId:(NSString *)deviceId`.
  - **Remembered outputs:**
    - `- (NSArray<NSDictionary *> *)seenDevices`: each entry is
      `{deviceId, kind, displayName, lastSeen}`, newest first.
    - `- (void)forgetDeviceId:(NSString *)deviceId`. This removes
      `profile.<id>` and records `hiddenDevices[<id>] = now`. `hiddenDevices`
      is a new app-owned global dict; the app can't delete `seen.*`, which
      belongs to SpringBoard. `seenDevices` leaves out an entry whose
      `lastSeen` is not newer than its hide time, so the device comes back
      the next time it connects. Document the key in STORE.md.
  - **Globals:** setters for `autoPreamp`, `preamp`, `target`, `audiomxd`,
    `mediaserverd`, `verbose` and `newDeviceDefaultPresetId`. Each setter
    clamps its value to the range in STORE.md.
  - **Custom profile filters:** `- (nullable NSArray<NSDictionary *> *)filterDictsForPresetId:(NSString *)presetId`.
    For a built-in it returns its ten PK dicts; for a user preset, its stored
    dicts.
- The pane now shows only these, and writes only `enabled`:
  - the master switch;
  - "Now playing through: <output>" and "Sound: <preset name>", read-only;
  - an **Open Timbre** button (`[[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"timbre://"] …]`);
  - the "Check my setup" diagnostics from the CPU-meter change.

- [ ] **Step 1: Write the failing tests** in `tests/objc/TMBStoreTests.m`. Each test uses a fresh suite.
  - `testAddRenameDeleteUserPreset`: add "Late night" with 2 filters → an id with prefix `user.`, one entry with that name; rename → name changed; delete → no entries.
  - `testAddUserPresetRejectsEmptyNameAndBadFilters`: the name `"  "` → nil; filters `@[@{@"type":@"XX"}]` → nil; nothing written.
  - `testDeletePresetResetsProfilesUsingIt`: the profile's `soundPresetId` = the deleted id → after delete, `profileForDeviceId:` reports `soundPresetId` nil and resolves to `builtin.flat`.
  - `testSetCorrectionRoundTripAndClear`: set a correction with 3 filters and preamp −4.2 → `hasCorrection` YES, `correction.count` 3; set nil → `hasCorrection` NO.
  - `testSeenDevicesNewestFirstAndForget`: record A, then B → `[B, A]`; forget A → `[B]`; record A again later → `[A, B]`.
  - `testGlobalSettersClamp`: `preamp` 99 → 6; `target` 9 → 0.
  - `testFilterDictsForBuiltinAndUser`: `builtin.bass-boost` → 10 PK dicts at the ISO bands; the user preset → its stored dicts.
  - `testPaneWritesOnlyEnabled`: grep-style guard. `GEQRootListController.m` contains none of `setProfileEnabled`, `setSoundPresetId`, `saveCustomBands`. Read the source file at a path relative to the test, in the way existing objc tests locate fixtures.
- [ ] **Step 2:** Run `make objc-test`. Expect FAIL (unknown selectors).
- [ ] **Step 3: Implement the TMBStore methods.**
  - Reuse the existing decode/clamp helpers; validate on write exactly as decode does on read.
  - Remove `saveCustomBands:`, `tenBandGains:` and `TMBPaneSupport sliderGains:`. They become unused once the pane stops editing; delete their tests.
- [ ] **Step 4: Shrink the pane.**
  - Regenerate `Root.plist` with `scripts/gen_root_plist.py`.
  - Keep the controller thin; name strings come from `TMBPaneSupport`.
- [ ] **Step 5: Docs.** Update the writer table in STORE.md and ARCHITECTURE.md to the single-writer rule above, and remove the known-limitation paragraph.
- [ ] **Step 6:** Run every gate: `make test`, `make objc-test`, `./scripts/lint.sh`, the Theos build, and a macOS stand-in link of the Prefs file set. Expect PASS. Commit: `Give the app sole write access to profiles and presets; shrink the pane`.

### Task 2: TimbreKit package: core models, parser and curve math

**Files:**
- Create: `Package.swift` (repo root)
- Create: `TimbreKit/Sources/TimbreKit/{Filter.swift, Preset.swift, Correction.swift, ParametricEQParser.swift, FilterBudget.swift, CurveMath.swift, EngineBridge.swift}`
- Create: `TimbreKit/Sources/GEQCore/` (module map and umbrella header over `Shared/`)
- Create: `TimbreKit/Sources/TimbreStoreObjC/` (module over the shared ObjC)
- Test: `TimbreKit/Tests/TimbreKitTests/{ParametricEQParserTests, FilterBudgetTests, CurveMathTests, EngineBridgeTests}.swift`
- Modify: `.github/workflows/ci.yml`, `scripts/lint.sh`, `.pre-commit-config.yaml`, `.gitignore` (`.build/`)

**Interfaces:**
- **SwiftPM targets:**
  - `GEQCore` (C): the Shared `.c` files the app needs: geq_dsp, geq_chain, geq_profile, geq_wire, geq_publish, geq_settings, geq_device, geq_status, geq_cpu.
  - `TimbreStoreObjC` (ObjC): `TMBStore`, `TMBOutput`, `TMBOutputs`, `TMBPublisher`, `TMBPaneSupport`. It depends on `GEQCore`.
  - `TimbreKit` (Swift): depends on both.
  - Point the targets at the existing files; never copy them. Keep `Shared/` the single source.
  - If SwiftPM path rules force it, use per-target directories of symlinks into `Shared/`, checked in. Ruling: symlinks keep one source of truth; their cost is Windows checkouts, which aren't supported anyway.
- **Models:**
  - `public struct EQFilter: Equatable, Codable { var type: FilterType; var freq: Double; var gain: Double; var q: Double; var enabled: Bool }`
  - `public enum FilterType: String, CaseIterable { case peak = "PK", lowShelf = "LSC", highShelf = "HSC", lowPass = "LP", highPass = "HP" }`
  - `EQFilter.init?(dict:)` and `var dict: [String: Any]` follow STORE.md exactly: same keys, clamps and defaults.
- **Parser:**
  - `public enum ParametricEQParser { static func parse(_ data: Data) throws -> ParsedCorrection }`
  - `ParsedCorrection { preampDb: Double; filters: [EQFilter] }`.
  - `public enum ParseError: Error, Equatable { case tooLarge, notText, noFilters, tooManyFilters(Int) }`.
  - Accepts `PK`; `LSC`/`LS`; `HSC`/`HS`; `LPQ`/`LP`; `HPQ`/`HP`. A missing Q gives 0.7071.
  - `OFF` filters are skipped. A line it can't read is skipped; the parser never throws for one bad line.
- **Budget:** `public enum FilterBudget { static let limit = 24; static func cost(_ f: [EQFilter]) -> Int; static func check(correction: [EQFilter], sound: [EQFilter]) -> BudgetResult }`.
  - `cost` excludes disabled filters and peaks with |gain| < 0.05.
  - `BudgetResult` is `.ok`, or `.over(correction: Int, sound: Int)`, with `message` giving the exact Global Constraints text.
- **Curve math:**
  - `public struct CurveMath`:
    - `x(forFreq:width:)` and `freq(forX:width:)` on a log axis from 20 Hz to 20 kHz;
    - `y(forDb:height:range:)` and `db(forY:height:range:)` with range ±24;
    - `nearestPoint(to:points:maxDistance:) -> Int?`;
    - `gridFrequencies` = [100, 1000, 5000, 10000], labelled "100", "1k", "5k", "10k".
  - `public enum EngineBridge`:
    - `static func responseDb(correction: [EQFilter], correctionPreamp: Double, sound: [EQFilter], autoPreamp: Bool, manualPreamp: Double, at freqs: [Double]) -> [Double]` calls `geq_profile_resolve` and then the chain response at 48 kHz.
    - `static func logFrequencies(count: Int) -> [Double]`.

- [ ] **Step 1: Write the failing tests.**
  - **Parser:**
    - `testParsesAutoEqSample`: the spec's three-line sample → preamp −6.5, 2 filters (LSC 105/−2.5/0.70, PK 224/−2.8/0.41).
    - `testCRLFAndBOM`: CRLF line endings and a UTF-8 BOM parse the same.
    - `testOffFiltersSkipped`: an `OFF` filter is skipped.
    - `testShortSpellings`: `LS`, `HS`.
    - `testMissingQDefaults`: a missing Q gives 0.7071.
    - `testJunkLinesIgnored`: junk lines are ignored.
    - `testTooLargeRejected`: 65537 bytes → `.tooLarge` (65536 bytes is accepted).
    - `testNoFilters`: text with no filters → `.noFilters`.
    - `test25FiltersRejected`: 25 ON filters → `.tooManyFilters(25)`.
    - `testNotUTF8`: invalid UTF-8 → `.notText`.
    - `testValuesClampedToRanges`: Fc 50000 → 20000; Gain 40 → 24.
    - Fixtures are synthetic, written in the test file.
  - **Budget:**
    - `testZeroGainPeaksAreFree`: Bass Boost as ten PK filters with 4 non-zero → cost 4.
    - `testOverBudgetMessage`: 20 + 5 → `.over(20, 5)` with the exact message.
    - `testDisabledFree`: disabled filters cost nothing.
  - **Curve:**
    - `testLogAxisRoundTrip`: 20 Hz → x 0; 20 kHz → x width; 632.46 Hz → width/2; round-trip within 1e-9.
    - `testDbAxis`: +24 → y 0; −24 → height.
    - `testNearestPointRespectsMaxDistance`: the nearest point is returned only within the max distance.
  - **Engine bridge:**
    - `testFlatIsZero`: no filters → all 0 dB, with auto preamp on.
    - `testSinglePeakMatchesC`: PK 1 kHz +6 dB Q 1, auto preamp off and manual 0 → 6.0 ± 0.01 at 1 kHz. With auto preamp on → 0.0 ± 0.05 at 1 kHz, because the auto preamp is −6.
- [ ] **Step 2:** Run `swift test`. Expect FAIL.
- [ ] **Step 3: Implement.** Write the package manifest, the module maps and the Swift sources.
- [ ] **Step 4:** Run `swift test --enable-code-coverage`. Expect PASS, with TimbreKit line coverage ≥ 80 %.
- [ ] **Step 5: CI and lint.**
  - Add a `swift` job to `ci.yml` on macOS: `swift test --enable-code-coverage`, then a coverage check that fails below 80 %, using `xcrun llvm-cov report` on the TimbreKit sources only.
  - Add `swift format lint --strict` to `scripts/lint.sh` and pre-commit, with the config in `.swift-format`.
  - Gates still pass. Commit: `Add the TimbreKit package: models, AutoEq parser, budget and curve math`.

### Task 3: AppModel: the observable app state

**Files:**
- Create: `TimbreKit/Sources/TimbreKit/{AppModel.swift, SettingsStoring.swift, Publishing.swift, OutputProviding.swift, PublishThrottle.swift, Layer.swift}`
- Create: `TimbreKit/Sources/TimbreKit/Live/{TMBStoreAdapter.swift, TMBPublisherAdapter.swift, TMBOutputsAdapter.swift}`
- Test: `TimbreKit/Tests/TimbreKitTests/{AppModelTests, PublishThrottleTests}.swift` and `Fakes.swift`

**Interfaces:**
- **Protocols:**
  - `protocol SettingsStoring`: exactly the TMBStore calls the app uses (Task 1's API plus profile reads). Write the protocol first, then the adapter.
  - `protocol Publishing { func publish(for output: OutputInfo, completion: @escaping (Bool) -> Void) }`
  - `protocol OutputProviding { func current() -> OutputInfo; var onChange: (() -> Void)? { get set } }`. The live provider observes `AVAudioSessionRouteChangeNotification` and maps call routes to the speaker through `TMBPaneSupport editableOutputForCurrent:`.
  - `struct OutputInfo: Equatable { deviceId; kind; displayName; isCallRoute }`.
- **`@MainActor public final class AppModel: ObservableObject`:**
  - Published state: `output`, `enabled` (this profile), `correction: CorrectionInfo?`, `soundPresetId`, `soundFilters`, `selectedLayer: Layer` (`.correction | .sound`), `selectedFilterIndex: Int?`, `presets: [PresetInfo]` (built-ins then user), `rememberedOutputs`, `alert: String?`.
  - Actions:
    - `toggleEnabled()`, `selectSound(_ id:)`, `saveSoundAs(name:)`, `renamePreset`, `deletePreset`;
    - `addPoint(at freq: Double, gain: Double)`, `movePoint(_ i:, freq:, gain:, phase: GesturePhase)`, `setQ(_ i:, q:, phase:)`, `setType`, `deletePoint`;
    - `applyCorrection(_ parsed: ParsedCorrection, source: String, model: String)`, `clearCorrection()`;
    - `forget(deviceId:)`, `reload()`.
  - Editing a built-in Sound creates or updates the device's `user.custom.<deviceId>` preset named "Custom", as the pane did, and selects it.
  - Editing the correction layer edits the stored correction in place.
  - Every successful write publishes via `PublishThrottle`.
- **`PublishThrottle`:** an injected clock and scheduler.
  - `.changed` calls are rate-limited to 1 per 33 ms, with a trailing call.
  - `.ended` publishes now and cancels any pending trailing call.

- [ ] **Step 1: Write the failing tests** with in-memory fakes: a store fake that implements STORE.md semantics, a recording publisher, a settable output provider and a manual clock.
  - `testThrottleAlwaysPublishesFinalValue`: 10 `.changed` calls in 100 ms, then `.ended` → ≤ 5 publishes; the last one is published after the final value is stored.
  - `testRouteChangeRetargetsEditing`:
    - edit on the speaker;
    - then switch the output to AirPods and fire `onChange` → `model.output` is AirPods;
    - the speaker's edit is still in the store;
    - the next edit goes to AirPods' profile;
    - a call route → the speaker.
  - `testAddPointRefusedAtBudget`: a correction of 20 plus a sound of 4 → `addPoint` sets `alert` to the budget message, and the store is unchanged.
  - `testSelectSoundOverBudgetRefused`: selecting a Sound that would overflow is refused the same way.
  - `testEditingBuiltinCreatesCustom`: dragging a point on Bass Boost → the profile's sound is `user.custom.<id>`, named "Custom".
  - `testDeletePresetFallsBack`: deleting the selected user preset → `soundPresetId` becomes `builtin.flat` and a publish happens.
  - `testApplyCorrectionStoresAndPublishes`: applying a correction stores it with source and model, and publishes.
  - `testNoRouteShowsSpeaker`: no route → the model shows and edits the speaker.
- [ ] **Step 2:** Run `swift test`. Expect FAIL.
- [ ] **Step 3: Implement** the model, the throttle and the live adapters. The adapters are thin, untested-by-design glue; mark them in a comment.
- [ ] **Step 4:** Run `swift test --enable-code-coverage`. Expect PASS, ≥ 80 %. Lint passes. Commit: `Add AppModel with throttled publishing and per-output editing`.

### Task 4: The app target, packaging and CI

**Files:**
- Create: `App/Makefile`, `App/Resources/{Info.plist, entitlements.plist}`, `App/Resources/AppIcon` (a simple generated icon: an accent-coloured curve on dark; a PNG made by a checked-in script, never downloaded)
- Create: `App/Sources/{TimbreApp.swift, RootView.swift, Theme.swift}`, `App/Timbre-Bridging-Header.h`
- Modify: `Makefile` (`SUBPROJECTS += App`), `layout/DEBIAN/postinst` and `postrm` (`uicache`), `scripts/check_arm64e_abi.py` invocation in CI (cover the app binary), `.github/workflows/ci.yml`

**Interfaces:**
- **The Theos `application.mk` target `Timbre`:**
  - Its Swift files are `App/Sources/*.swift` plus `TimbreKit/Sources/TimbreKit/**/*.swift`.
  - The C/ObjC sources are the same file set as the `GEQCore` and `TimbreStoreObjC` targets.
  - The bridging header imports the GEQ C headers and the TMB ObjC headers.
  - TimbreKit files guard their imports with `#if canImport(GEQCore)` / `#if canImport(TimbreStoreObjC)`, so they compile in both builds.
  - Signing: `CODESIGN_FLAGS = -Sentitlements.plist`.
- **The app shell:**
  - `RootView` is a `TabView` with the four tabs, each an empty placeholder until Tasks 5–7.
  - `Theme` holds the colours and the card style from Global Constraints.
  - `.onOpenURL` handles `timbre://`.
- **postinst:**
  - Keep the daemon restart.
  - Add `uicache -p /var/jb/Applications/Timbre.app` (rootless path).
  - postrm adds `uicache -u` for the same path. A failure is ignored with a log line, never an install failure.

- [ ] **Step 1: Build and package.**
  - Run the Theos build with the usual command, then `make package`.
  - Check that the `.deb` contains `var/jb/Applications/Timbre.app/Timbre` and its `Info.plist`.
  - Run `ldid -e` on the binary; it must show exactly the 3 entitlements.
- [ ] **Step 2: ABI check.** Run `python3 scripts/check_arm64e_abi.py` on the app binary. Its arm64e slice reports ptrauth-abi=yes. CI runs it over every Mach-O in the package; change the CI step to find them all instead of naming the dylib.
- [ ] **Step 3: CI.** The build job builds the app. If CI's Xcode lacks the iOS 15 Swift runtime support, record the deployment target actually used as a ruling. All gates pass. Commit: `Add the Timbre app target to the package`.

### Task 5: The EQ screen and the curve

**Files:**
- Create: `App/Sources/EQ/{EQView.swift, HeaderCard.swift, CurveView.swift, FilterDetail.swift, SoundChips.swift}`
- Modify: `TimbreKit/Sources/TimbreKit/CurveMath.swift` (only if a gesture needs a new pure function; test it there)
- Test: any new pure function, in `CurveMathTests`

**What it does** (mockups `home-layers-v2.html` and `app-screens-v1.html`):
- **Header card:**
  - "🎧 Now playing through <output>", with the profile switch on the right;
  - two rows, `CORRECTION <source> · <N> filters ›` (or "None ›") and `+ SOUND <preset> <N> filters ›`;
  - tapping a row selects that layer;
  - a call route adds "Changes apply after the call."
- **Curve (`Canvas`):**
  - the combined response as a 2.5 pt accent line with a blurred glow (a wider, blurred copy at 40 % opacity), filled below with a faint gradient;
  - the correction alone as a dashed `#b9b0ff` line at 50 % opacity;
  - grid labels 100 / 1k / 5k / 10k and a 0 dB line;
  - the points are the selected layer's filters; the selected point is larger.
  - **Gestures**, mapped only through `CurveMath`:
    - drag ↕ gain and ↔ frequency, `.changed`/`.ended` to the model;
    - pinch Q (`MagnificationGesture` on the selected point);
    - double-tap adds a PK filter there;
    - long-press opens a menu with Type (5 types) and Delete.
  - Recompute the response on a 256-point log grid at most once per frame while dragging.
  - `EngineBridge.responseDb` costs a few ms, because it applies the gain cap. Run it off the main thread, coalesced: the latest request wins, and a stale result is dropped. The main thread only draws.
- **Below the curve:**
  - the selected filter's values ("Peak · 6.57 kHz +3.6 dB Q 0.38");
  - the Sound chips (None = Flat, the built-ins, user presets, "＋ Save as…" with a name prompt);
  - the footer "Tap a layer to edit its points on the curve. <total> of 24 filters."
- Haptics: a light selection tick when a point is grabbed and when a value crosses 0 dB.
- The `model.alert` text is shown in an alert.

- [ ] **Step 1:** Implement the views. Keep logic in `AppModel` and `CurveMath`; views only map gestures and draw.
- [ ] **Step 2:** Add tests for any new pure function. Run `swift test`; it passes. Run the Theos build; it passes.
- [ ] **Step 3:** Commit: `Add the EQ screen with the draggable curve`.

### Task 6: Outputs, Settings and "Check my setup"

**Files:**
- Create: `App/Sources/Outputs/{OutputsView.swift, OutputDetailView.swift}`, `App/Sources/Settings/{SettingsView.swift, CheckSetupView.swift, AboutView.swift}`
- Create: `TimbreKit/Sources/TimbreKit/{Diagnostics.swift, DiagnosticsAdvice.swift}`, `TimbreKit/Sources/TimbreKit/Live/StatusClient.swift`
- Test: `TimbreKit/Tests/TimbreKitTests/DiagnosticsAdviceTests.swift`

**Interfaces:**
- `struct DaemonReport { name; status: geq_status?; cpu: geq_cpu_report? }`. A nil status means no reply.
- `enum DiagnosticsAdvice { static func lines(reports: [DaemonReport], previous: [DaemonReport]?, elapsed: Double?) -> [AdviceLine] }`.
  - `AdviceLine { symbol: ok|warn|info; text }`.
  - It reuses `geq_cpu_share_percent` and the age buckets.
- `StatusClient`:
  - posts the request;
  - waits 300 ms asynchronously (`Task.sleep`), never blocking the main actor;
  - reads the words through `notify_get_state`;
  - is the same protocol as the pane's diagnostics (status and CPU names):
    clear the reply words, post, then wait for the replies with a 300 ms
    deadline;
  - shows "Another check is running" rather than clearing replies while a
    check is in flight. Two askers, the pane and the app, clear each other's
    replies. Use a cross-process lock or a flag in the store; record which
    as a ruling.

**Advice texts:**
- `audiomxd is processing through 2 mixers ✓`.
- `audiomxd answered but isn't processing: the EQ for this output is off` when `active` is 0 and the profile is disabled.
- `No audio daemon answered: reinstall Timbre or respring` when every status is nil.
- `Timbre used 0.2 % of one core since the last check (audiomxd total 3.1 %)`.
- `audiomxd restarted since the last check`.

**Screens:**
- **Outputs:**
  - the connected output (switch, layers summary);
  - "Remembered" (each with a switch; a detail view with the correction and sound and "Forget");
  - "New devices start with: <preset>" (a picker over the presets, writing `newDeviceDefaultPresetId`).
- **Settings:**
  - auto preamp, and with it off a manual preamp slider from −24 to +6 in 0.1 dB steps;
  - Check my setup;
  - Advanced: target (Auto / Mixer / Output / All), the audiomxd and mediaserverd switches, verbose;
  - About: MIT licence, an AutoEq credit with a link to github.com/jaakkopasanen/AutoEq, and "Corrections you import keep their source name". No third-party brand is used as ours.

- [ ] **Step 1: Write the failing advice tests.**
  - `testNoDaemonAnswered`: no daemon answered → advice to reinstall or respring.
  - `testProcessingMixers`: a daemon processing through mixers → the ✓ line.
  - `testInactiveBecauseProfileOff`: inactive because the profile is off → the warn line.
  - `testCpuShareLine`: CPU share since the last check, e.g. before {1000 ms, 10 ms}, after {7000, 70}, 60 s → "0.1 % … 10.0 %".
  - `testRestartDetected`: a daemon restart → the restart line.
  - `testFirstCheckShowsTotalsOnly`: the first check shows only the totals.
- [ ] **Step 2:** Implement until the tests pass (`swift test`, ≥ 80 %).
- [ ] **Step 3:** Build the views. Run the Theos build. Commit: `Add Outputs, Settings and Check my setup`.

### Task 7: Find: import a correction

**Files:**
- Create: `App/Sources/Find/{FindView.swift, ImportPreview.swift}`
- Test: `AppModelTests.testImportFlow` (extend the Task 3 file)

**What it does:**
- Two actions, "Import a ParametricEQ.txt file" (`.fileImporter`, plain text) and "Paste text" (a `TextEditor` sheet).
- Both feed `ParametricEQParser`.
- A preview shows the curve of the parsed correction alone, its filter count and preamp, and fields for the model name (prefilled from the file name without " ParametricEQ.txt") and the source (free text, default "Imported").
- "Apply to <current output>" calls `model.applyCorrection`.
- Errors show the exact `ParseError` text: "This file is larger than 64 KB", "This isn't a text file", "No filters found", "N filters is more than 24".
- Search isn't shown at all until plan 4. There's no placeholder for unbuilt features.
- A file over 64 KB is rejected before it is read whole: check the size from the file attributes.

- [ ] **Step 1:** Write a failing `testImportFlow`: parse the sample, apply it → the store has the correction, the source and model are saved, one publish happens, and `correction.count` is 2.
- [ ] **Step 2:** Implement the views and the model glue. `swift test` passes, and the Theos build passes.
- [ ] **Step 3:** Commit: `Add Find: import or paste an AutoEq correction`.

### Task 8: Docs, device checklist, version

**Files:**
- Modify: `docs/ARCHITECTURE.md` (the app, TimbreKit, the build, the single writer), `README.md` (open the app; what the pane still does), `.claude/dev-docs/2026-12-12-globaleq-device-verification.md` (add a Plan 3 section), `control` (Version `1.0.0~app1`; `Depends` unchanged)
- Create: `docs/adr/0003-app-build-and-shared-engine.md`. It records the choices: Theos `application.mk` with Swift, not an Xcode project; TimbreKit compiled into the app; the bridging header; the symlinks ruling, if one was used.

**Plan 3 device checklist:**
1. Timbre appears on the home screen after install, opens dark, and has the four tabs.
2. Dragging a point changes the sound with no clicks; releasing leaves exactly the shown curve.
3. Switching between the speaker and AirPods while the app is open moves the header; an edit lands on the right device.
4. A Sound that would make 25 filters is refused, with the message.
5. Import the file and paste text with an AutoEq correction; the curve shows the dashed correction; the sound changes.
6. In Check my setup, the advice is correct with music playing and idle, and the CPU line shows a small share (record the numbers).
7. The pane shows only the master switch, the current output and sound, Open Timbre and Check my setup.
8. Reboot: the EQ comes back without opening the app.

- [ ] **Step 1:** Write the docs, the ADR and the checklist; bump the version.
- [ ] **Step 2:** Run all gates: `make test`, sanitize, coverage, `make objc-test`, `swift test --enable-code-coverage` (≥ 80 %), `./scripts/lint.sh`, the Theos build, and the ABI check on every Mach-O. All pass. Commit: `Document the app and add the plan-3 device checklist`.

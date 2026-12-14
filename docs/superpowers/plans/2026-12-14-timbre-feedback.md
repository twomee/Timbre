# Timbre device-feedback changes: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Act on the user's first device test of `1.0.0~app1`:
- move every setting into the app;
- remove "New devices start with";
- give each output several named headphones;
- make an empty CORRECTION row lead to Find;
- recolour the app neon blue to cyan.

**Architecture:** The store's one resolution point, `-[TMBStore profileForDeviceId:kind:]`, learns about the active headphones. The publisher, the SpringBoard route watcher and the app all go through it, so they follow without change. The Settings pane bundle is deleted, and the app becomes the writer of `enabled`. Home-screen quick actions replace the pane as the "turn it off" safety net.

**Tech Stack:** As in plan 3: ObjC/C shared code, a SwiftPM TimbreKit with XCTest, a Theos SwiftUI app, and GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-14-timbre-feedback-design.md`, which has the decisions and exact values. The older spec, `docs/superpowers/specs/2026-12-12-globaleq-app-design.md`, still holds wherever this one is silent.

**Builds on:** plan 3, `docs/superpowers/plans/2026-12-13-timbre-app.md`, on the branch `feat/timbre-app`, PR #4. This branch is `feat/timbre-feedback`.

## Global Constraints

- Everything in plan 3's Global Constraints still holds, except as changed below. That covers:
  - rootless installs;
  - the ABI check, where only the app is arm64;
  - 24 filters;
  - the ranges in `geq_dsp.h`;
  - event-driven only;
  - publishing throttled to 30 Hz;
  - a non-modal status line, where the only modals are destructive confirmations;
  - iOS 15.0;
  - dark only;
  - the three entitlements;
  - tabs in the order EQ · Find · Outputs · Settings;
  - the `timbre://` URL scheme;
  - the TimbreKit coverage gate of at least 80 %.
- **Colours** (they replace plan 3's):
  - Accent `#2F6BFF`.
  - Secondary `#22E4F0`.
  - Background: a radial gradient from `#06303C` to `#020509`.
  - Sound curve: a gradient from `#2F6BFF` to `#22E4F0`.
  - Correction: a dashed `#22E4F0` line.
  - Warning: `#FFB454`.
  - Cards: white at 6 %, radius 16.
- **Single writer.**
  - The app writes every key except `seen.*`, and that now includes `enabled`.
  - SpringBoard writes only `seen.*`.
  - Nothing else writes the domain.
- **Headphones data:** `profile.<deviceId>` has two new keys:
  - `headphones`: an array of `{id: "hp.<uuid>", name, soundPresetId?, correction?}`. `name` is trimmed and capped at `TMBMaxPresetNameLength` (64).
  - `activeHeadphones`: a string, or absent.

  An id that names no entry means Default, that is, the profile's own keys. Entries with a malformed id or a non-string name are skipped.
- **Each headphones entry's Custom preset id:**
  - Default keeps `user.custom.<deviceId>`.
  - A headphones entry uses `user.custom.<deviceId>/<hpId>`.

  One class method builds it: `+[TMBStore customPresetIdForDeviceId:headphonesId:]`, where a nil `headphonesId` means Default.
- **Switcher:** it is shown for the wired, USB and other kinds. It is never shown for the speaker or Bluetooth.
- **Version:** `control` must read `Version: 1.0.0~app2`.

## Review Focus

1. A stale `activeHeadphones` pointing at an entry that was deleted, or edited out by hand. It must resolve to Default and never crash.
2. Upgrading from `app1` with a stored `newDeviceDefaultPresetId` of `user.x`: a device without a Sound must play Flat.
3. Upgrading over a package that shipped the Prefs bundle: dpkg removes the old bundle and the PreferenceLoader plist, and nothing references it afterwards.
4. A quick action used while the app is not running: it is handled on a cold launch, before the UI, exactly once.
5. Switching headphones mid-drag: the gesture is cancelled (the same rule as an output change), and the edit is not saved to the newly chosen headphones.

---

### Task 1: The look, no new-device default, the correction row

**Files:**
- Modify:
  - `App/Sources/Theme.swift`
  - `App/Sources/EQ/CurveView.swift`
  - `App/Sources/EQ/HeaderCard.swift`
  - `App/Sources/Outputs/OutputsView.swift`
  - `App/Sources/Find/FindView.swift`
  - `App/Sources/RootView.swift`
  - `App/Sources/TimbreApp.swift`
  - the app icon PNGs in `App/Resources`
  - `Shared/TMBStore.{h,m}`
  - `TimbreKit/Sources/TimbreKit/{SettingsStoring,AppModel}.swift`
  - `TimbreKit/Sources/TimbreKit/Live/TMBStoreAdapter.swift`
  - `docs/STORE.md`
- Test:
  - `tests/objc/TMBStoreTests.m`
  - `TimbreKit/Tests/TimbreKitTests/*`

**Interfaces:**
- Produces:
  - `AppModel.openFindRequested`: a one-shot signal, or a callback the root view observes, that switches the tab to Find.
  - `GlobalSettings` without `newDeviceDefaultPresetId`.

- [ ] **Step 1: Write the failing tests.**
  - ObjC `testNoSoundPlaysFlat`: with `newDeviceDefaultPresetId = @"user.x"` stored, `profileForDeviceId:@"n" kind:GEQ_DEVICE_WIRED` has `soundPresetId` equal to `builtin.flat`.
  - ObjC `testDeletedPresetFallsBackToFlat`.
  - Swift `testEmptyCorrectionTapRequestsFind`: with no correction, the row action asks for Find and does not change `selectedLayer`.
- [ ] **Step 2: Run the tests and see them fail.** Run `make objc-test` and `swift test`. Expect the new tests to FAIL.
- [ ] **Step 3: Implement.**
  - Remove the `newDeviceDefaultPresetId` getter and setter from TMBStore, the adapter, `SettingsStoring`, AppModel (`setNewDeviceDefault`, `newDeviceDefaultName`, `newDeviceDefaultChoices`) and `NewDeviceDefaultCard`. A missing Sound resolves to `builtin.flat`.
  - The empty CORRECTION row reads "Add a correction", with the detail "Fixes your headphones' sound ›". Tapping it opens Find.
  - Find gets a one-line intro: "A correction is AutoEq's measured fix that makes a headphone model sound neutral. Your Sound is applied on top."
  - Apply the palette from the Global Constraints, and regenerate the icon in it.
- [ ] **Step 4: Run all the gates.** Then check on the simulator that:
  - the new colours show;
  - the Outputs tab has no "start with" card;
  - tapping an empty CORRECTION opens Find.
- [ ] **Step 5: Commit.**

### Task 2: Everything in the app

**Files:**
- Delete:
  - `Prefs/`
  - the pane-only shared code and its tests (`Shared/TMBPaneSupport.*`, and `Shared/TMBDiagnostics.*` if only the pane uses them; check before deleting)
  - their entries in the `Makefile`, the CI, the lint and the ABI check
- Modify:
  - `Shared/TMBStore.{h,m}`: add `- (void)setMasterEnabled:(BOOL)enabled;`
  - the adapter, `SettingsStoring` and AppModel: `setMasterEnabled(_:)`, which saves and then publishes through the coalescing publisher
  - `App/Sources/Settings/SettingsView.swift`: the master switch is live
  - `App/Sources/TimbreApp.swift`, plus a `UIApplicationDelegateAdaptor`: the quick actions
  - `App/Resources/Info.plist`
  - `docs/{STORE,ARCHITECTURE}.md`, `README.md`
  - `.claude/dev-docs/2026-12-12-globaleq-device-verification.md`
- Create:
  - `docs/adr/0004-app-is-the-only-settings-ui.md`
  - `TimbreKit/Sources/TimbreKit/QuickAction.swift`
- Test:
  - `TimbreKit/Tests/TimbreKitTests/QuickActionTests.swift`
  - `tests/objc/TMBStoreTests.m`

**Interfaces:**
- Produces:
  - `enum QuickAction: String { case turnOff = "com.timbreeq.app.off", turnOn = "com.timbreeq.app.on" }`
  - `static func items(enabled: Bool) -> [QuickAction]`, which returns `[.turnOff]` when enabled and `[.turnOn]` otherwise.
  - `AppModel.perform(_ action: QuickAction)`
  - Shortcut titles: "Turn EQ off" and "Turn EQ on".

- [ ] **Step 1: Write the failing tests.**
  - `testItemsFollowEnabled`.
  - `testPerformTurnOffWritesAndPublishesOnce`: a fake store and publisher show `enabled == false` and exactly one publish.
  - `testPerformIsIdempotent`.
  - ObjC `testSetMasterEnabledRoundTrips`.
- [ ] **Step 2: Run the tests and see them fail.**
- [ ] **Step 3: Implement.**
  - Handle the quick action in `application(_:didFinishLaunchingWithOptions:)` (cold launch, before the UI) and in `windowScene(_:performActionFor:)` or the app-delegate equivalent (warm). Return `false` from the launch method when the launch handled it, so it doesn't run twice.
  - Refresh `UIApplication.shared.shortcutItems` whenever `enabled` changes.
  - Delete the pane, and every reference to it in the build, CI and ABI allow-list. The local `make package` no longer needs the patched SDK for Prefs. Say so in the README.
  - The ADR records three things:
    - the pane was removed, and why: one place for every setting;
    - the safety net is now the quick action plus uninstalling;
    - the rejected alternative was keeping a minimal pane.
  - Add to the checklist: no Settings > Timbre entry after the upgrade; both quick actions work from cold and warm.
- [ ] **Step 4: Run all the gates.** The full Theos `make package` must now succeed locally with no accepted error. Check on the simulator that the master switch toggles.
- [ ] **Step 5: Commit.**

### Task 3: Headphones in the store

**Files:**
- Modify:
  - `Shared/TMBStore.{h,m}`
  - `docs/STORE.md`
- Test:
  - `tests/objc/TMBStoreTests.m`
  - `tests/objc/TMBPublisherTests.m`

**Interfaces:**
- Produces, on TMBStore:
  - `- (NSArray<NSDictionary *> *)headphonesForDeviceId:(NSString *)deviceId;` returns `[{id, name}]` in stored order, without Default.
  - `- (nullable NSString *)activeHeadphonesIdForDeviceId:(NSString *)deviceId;` returns nil for Default or a stale id.
  - `- (nullable NSString *)addHeadphonesNamed:(NSString *)name forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;` creates `hp.<uuid>` and makes it active. Returns nil for a blank name or an empty `deviceId`.
  - `- (BOOL)renameHeadphones:(NSString *)hpId to:(NSString *)name forDeviceId:(NSString *)deviceId;`
  - `- (BOOL)deleteHeadphones:(NSString *)hpId forDeviceId:(NSString *)deviceId;` also deletes that entry's Custom preset. If the entry was active, Default becomes active.
  - `- (BOOL)setActiveHeadphones:(nullable NSString *)hpId forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;` where nil means Default, and an unknown id returns NO.
  - `+ (NSString *)customPresetIdForDeviceId:(NSString *)deviceId headphonesId:(nullable NSString *)hpId;`
- Changed behaviour:
  - `profileForDeviceId:kind:`, `setSoundPresetId:…`, `setCorrection:…`, `correctionDictForDeviceId:` and the clear-correction path all act on the active headphones.
  - `TMBProfile` gains `@property(readonly, copy, nullable) NSString *headphonesId;`.

- [ ] **Step 1: Write the failing tests.**
  - `testHeadphonesResolveActiveSoundAndCorrection`.
  - `testStaleActiveIdResolvesDefault`.
  - `testDeleteActiveFallsBackToDefaultAndRemovesItsCustom`.
  - `testSettersWriteToActiveHeadphones`.
  - `testEnabledStaysOnTheOutput`.
  - `testMalformedEntriesSkipped`.
  - `testCustomPresetIdShape`.
  - Publisher `testPublishUsesActiveHeadphones`.
- [ ] **Step 2: Run the tests and see them fail.**
- [ ] **Step 3: Implement.** Only `profileForDeviceId:kind:` resolves; the publisher and route watcher are unchanged. Document the keys and rules in STORE.md.
- [ ] **Step 4: Run all the gates.** Run `make test`, sanitize, `objc-test` and lint.
- [ ] **Step 5: Commit.**

### Task 4: Headphones in the app, docs, version

**Files:**
- Modify:
  - `TimbreKit/Sources/TimbreKit/{SettingsStoring,AppModel}.swift`
  - `TimbreKit/Sources/TimbreKit/Live/TMBStoreAdapter.swift`
  - `App/Sources/EQ/HeaderCard.swift`, or a new `App/Sources/EQ/HeadphonesSwitcher.swift`
  - `App/Sources/Outputs/OutputDetailView.swift`
  - `App/Sources/Find/*`
  - `docs/ARCHITECTURE.md`, `README.md`
  - the device checklist
  - `control`
- Test: `TimbreKit/Tests/TimbreKitTests/HeadphonesTests.swift`

**Interfaces:**
- Consumes: Task 3's TMBStore API.
- Produces, on AppModel:
  - `headphones: [HeadphonesInfo]` (`id: String?`, `name: String`, with Default first as `id == nil`, named "Default");
  - `activeHeadphonesId: String?`;
  - `showsHeadphonesSwitcher: Bool`, true for wired, USB and other kinds;
  - `selectHeadphones(_ id: String?)`;
  - `addHeadphones(named:)`;
  - `renameHeadphones(_:to:)`;
  - `deleteHeadphones(_:)`.

  Each publishes after the save; a failure goes to the status line.

- [ ] **Step 1: Write the failing tests.**
  - `testSwitcherOnlyForWiredUSBOther`.
  - `testSelectReloadsSoundAndCorrectionAndPublishes`.
  - `testSelectCancelsLiveGesture`, which covers Review Focus 5.
  - `testAddMakesActiveAndFlat`.
  - `testDeleteActiveShowsDefault`.
  - `testFindApplyTitleNamesHeadphones`: the title is "Apply to USB-C Adapter · KZ ZSN", and only the output name when Default is active.
- [ ] **Step 2: Run the tests and see them fail.**
- [ ] **Step 3: Implement.**
  - The EQ header shows "Listening on: <name> ▾". Its menu holds the list, "Add headphones…", "Rename…" (not offered for Default) and "Delete…" (with a confirmation; not offered for Default).
  - The output detail page lists the headphones.
  - Update the docs.
  - Set `control` to `Version: 1.0.0~app2`.
  - Add to the checklist: two earphones on one USB-C adapter keep separate EQs across replugs.
- [ ] **Step 4: Run all the gates and the CI.** On the simulator, add headphones, switch between them, rename them and delete them.
- [ ] **Step 5: Commit.**

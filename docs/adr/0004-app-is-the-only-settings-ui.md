# ADR 0004: The app is the only settings UI; quick actions are the safety net

Status: accepted; implemented on branch feat/timbre-feedback, device verification pending (see `.claude/dev-docs/2026-12-12-globaleq-device-verification.md`, "Device feedback")

## Context

The first device test of `1.0.0~app1` found settings in two places: the app,
and a Settings > Timbre pane (a PreferenceLoader bundle) that held the master
switch, the playing output, "Open Timbre" and its own "Check my setup". The
user wants every setting in the app.

The pane also had a second job. It ran inside the Settings app, so it was the
way to turn the EQ off if the Timbre app ever failed to open. Removing it
needs a replacement for that.

The pane cost more than its UI. It linked the private `Preferences.framework`,
so a local `make package` needed Theos' patched 16.5 SDK and failed without
it. It was a third arm64e binary to check. And it held the master switch,
which made `enabled` the one key the app could not write.

## Options

1. **Remove the pane. The app writes `enabled`. Home Screen quick actions on
   the app icon ("Turn EQ off" / "Turn EQ on") are the safety net.** A quick
   action on a cold launch takes effect before the model or any UI is built:
   it writes `enabled` and publishes. Uninstalling the package from Sileo
   always works as the last resort.
2. **Keep a minimal pane: only the master switch.** It keeps a safety net that
   lives outside the app's process. Rejected: settings stay in two places,
   which is what the user asked to remove. `enabled` keeps two writers (the
   pane and, for the quick actions, the app). The patched SDK and the third
   arm64e binary stay. The pane would also be a second publisher in another
   process for one bit.
3. **Remove the pane with no replacement.** Uninstalling is the only way out.
   Rejected: removing the package to silence a bad EQ is too blunt, and it
   loses nothing only because the store survives.

## Decision

Option 1.

* `Prefs/`, the PreferenceLoader entry, `scripts/gen_root_plist.py` and the
  pane's build wiring are deleted. `control` no longer depends on
  `preferenceloader`.
* Shared code that only the pane used goes: the ObjC "Check my setup" wording
  (`TMBDiagnostics`, duplicated by TimbreKit's `DiagnosticsAdvice` and
  `DiagnosticsHistory`) and two pane-only `TMBPaneSupport` methods.
  `TMBDaemonSample` moves into `TMBStatusProbe`, which the app uses.
  `TMBPaneSupport` keeps its name: the app's route reading uses the rest of it.
* `-[TMBStore setMasterEnabled:]`, `SettingsStoring.setMasterEnabled(_:)` and
  `AppModel.setMasterEnabled(_:)`: save, then publish through the coalescing
  publisher; a failure goes to the status line. The Settings tab shows the
  switch first.
* **"Turn EQ off" is a static item** (Info.plist `UIApplicationShortcutItems`),
  so it is on the icon from install on, before the first launch and even for
  a build that crashes at launch. The dynamic items add only "Turn EQ on",
  while the EQ is off: `QuickAction.items(enabled:)` returns `[]` when enabled
  and `[.turnOn]` otherwise. The app sets `UIApplication.shared.shortcutItems`
  from it when the model is built and whenever `enabled` changes, with SF
  Symbols icons. While the EQ is off the menu shows both; re-sending "off" is
  harmless. A test reads Info.plist so the static item cannot drift from
  `QuickAction.turnOff`.
* **A cold action runs before the model and the UI** (`ColdQuickAction`): it
  writes `enabled` through the store, then publishes with the blocking
  `+[TMBPublisher publishForCurrentOutput]` on a global queue while the main
  thread waits at most 0.5 s. That entry point never uses the main queue, so
  the wait cannot deadlock; a publish still waiting for the lock finishes in
  the background. Only then is the model built, lazily, by the first view; it
  reads the saved state. So a crash in the model or a view cannot undo the
  action. A warm action goes through `AppModel.perform(_:)`, which always
  writes and publishes, even when the switch already matches, so it also
  repairs a publish that failed earlier.
* **Where a quick action arrives.** A SwiftUI `App` is scene-based. UIKit
  then hands a cold launch's shortcut to the scene's connection options, not to
  `launchOptions`, and a warm one to the scene delegate's
  `windowScene(_:performActionFor:completionHandler:)`; the app delegate's
  `application(_:performActionFor:)` is never called. So the app installs a
  `UIApplicationDelegateAdaptor` and a `SceneDelegate` (the SwiftUI window is
  still SwiftUI's). The scene delegate is declared in Info.plist
  (`UISceneConfigurations`, `Timbre.SceneDelegate`) **and** returned from
  `application(_:configurationForConnecting:options:)`. Both are needed:
  SwiftUI's own app delegate answers that call with its default configuration
  unless ours does, which overrides the plist (on the Simulator, the plist
  alone gave no scene callbacks and the action was lost). The cold path is
  handled in `scene(_:willConnectTo:options:)`, the warm path in
  `windowScene(_:performActionFor:)`. The app delegate also reads
  `launchOptions[.shortcutItem]` and returns `false` when it handled one;
  `QuickActionDispatcher` performs a cold launch's action once, and only the
  first scene connection can echo the launch. Checked on the iOS 18.5
  Simulator: the cold launch arrived at the scene connection only, the log
  order was store write, bounded publish, then "model built", and each use ran
  once. Where SwiftUI's scene delegate forwards relative to building the view
  is not documented, so the model is built lazily rather than relying on it.

## Consequences

* One place for every setting. The app is the single writer of every key
  except `seen.*` (SpringBoard's).
* A local `make package` needs no patched SDK: the tweak links public
  frameworks only and the app uses Xcode's SDK. Two Mach-Os ship; the ABI
  check expects at least two.
* Upgrading over a package that shipped the pane: dpkg deletes the old
  package's files that the new one does not list, so `TimbrePrefs.bundle` and
  `PreferenceLoader/Preferences/Timbre.plist` go, and no maintainer script
  refers to them. PreferenceLoader reads its directory each time Settings
  starts and keeps no cache on disk. A Settings app left running in the
  background keeps showing the row until it is closed; tapping it then finds no
  bundle and shows an empty page.
* "Turn EQ off" exists from install on. "Turn EQ on" (dynamic) exists only
  once the app has run with the EQ off. Uninstalling stays the last resort for
  a crash before the store write. A quick action used during a call is stored
  but published when the call ends, like any edit made during a call; the
  master switch shows "Changes apply after the call." then.
* A scene session kept from a build without `SceneDelegate` (the system killed
  the app instead of the user swiping it away) would not get the scene
  callbacks. On the iOS 18.5 Simulator a killed app kept no session
  (`openSessions` was empty at launch, and every launch asked
  `configurationForConnecting`). The app logs each open session's delegate
  class at launch, so a device run shows which case it hit.
* Still device-only: both quick actions from cold and warm on iOS 15–17, the
  static item after install and after an upgrade, and no Settings > Timbre
  entry after the upgrade.

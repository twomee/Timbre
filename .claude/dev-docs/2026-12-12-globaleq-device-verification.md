# Dev Doc: GlobalEQ — first on-device verification

**Date:** 2026-12-12
**Branch:** feat/global-eq-tweak (PR #1)
**Follows:** 2026-12-12-globaleq-initial.md
**Status:** works on device; one open question (double EQ through two mixers)

## What Was Done

- CI: security jobs fixed (gitleaks needed `pull-requests: read`; trivy-action
  v0.28.0 referenced the deleted `setup-trivy@v0.2.1` tag, bumped to v0.36.0
  SHA-pinned). The ABI check now also runs on `GlobalEQPrefs` (loads into the
  arm64e Settings app).
- Installed the CI artifact on iPhone 15 Pro / 17.1.1. Both binaries
  `ptrauth-abi=yes`.
- Verified: Treble Boost audibly brightens playback; settings reach both
  daemons within ~0.3 ms; per-daemon and Target switches behave as encoded.
- Tests added: `test_device_settings_words_decode` (real words from the log →
  Bass Boost / Rock + flags) and `test_ios17_1_1_audiomxd_layout` (two
  aumx/mcmx planar-float mixers at 44.1 kHz, no output stage). 484 checks pass,
  also under ASan/UBSan. Mutation check: switching the preset to Treble
  Reducer makes the layout test fail.
- Docs: ARCHITECTURE.md "Observed on device" section; ADR 0001 status updated.

## Key Discoveries

- 17.1.1: only `audiomxd` renders playback, through two `aumx/mcmx` units on
  bus 0 (flags 0x29 = float | packed | non-interleaved). No `auou` unit passes
  through the hooked `AudioUnitRender`. `mediaserverd` renders nothing.
- Auto already resolves to the mixers, so no default change was needed.
  mediaserverd stays enabled by default: iOS 15/16 render there, and the switch
  only gates processing (injection happens anyway).
- "Bass Boost sounds muffled" on the built-in speaker is physics, not a bug:
  the speaker cannot reproduce < ~150 Hz, auto preamp drops the overall level,
  and +2 dB at 250 Hz reads as boxy. Judge bass on headphones.
- Logs: Console.app on the Mac (iPhone over USB, filter `GlobalEQ`, Start).
  Unit lines only appear for units described while Verbose is on → restart
  the daemons after enabling it (`sudo killall -9 audiomxd mediaserverd`).

## Open Questions

- **Are the two mixers chained?** Nested-render detection is now implemented
  (render frames linked through a pthread key; Auto skips a render nested in
  one that equalizes; Mixer/All stay raw). Not yet run on the device. Next
  install: Verbose on, restart daemons, look for `renders inside unit` lines,
  and compare Auto vs Mixer with 1 kHz at +6 dB (Mixer louder ⇒ chained).
  No line + same loudness ⇒ parallel, or a pull the hook cannot see.
- Local builds: resolved by ADR 0004. With the prefs bundle gone, `make package`
  builds against Xcode's SDK (see README); no patched SDK is needed.
- Bass behaviour on headphones/AirPods not yet checked (a route change may
  also change the unit layout: re-capture logs on AirPods).

## Engine v2 (Timbre) - pending device verification

Branch feat/timbre-engine. Uninstall `com.globaleq.tweak`, install the new
`.deb` (CI artifact `Timbre-rootless`), respring, then check each item and
record the result next to it.

- [x] 1. Settings > Timbre > Bass Reducer, music playing: the bass drops.
- [x] 2. Drag a band slider continuously: no clicks.
- [x] 3. Master off and on: no click, and it fades.
- [ ] 4. Verbose on: Console shows the settings line with `settings generation N count k` (no commas; it also shows `enabled`, `selected`, `target`), and a `renders inside unit` line answers the nesting question.
- [ ] 5. Flat with 1 kHz +6 dB, Auto vs Mixer: Auto is one step quieter if the mixers are chained.
- [ ] 6. CPU: `ps -o %cpu= -p $(pgrep audiomxd)` sampled 10x during playback, EQ on vs off: difference under 1 %.
- [x] 7. Reboot: the EQ is still applied without opening Settings.
- [ ] 8. Status: `notifyutil -p com.timbreeq.v2.status-request`, then `notifyutil -g com.timbreeq.v2.status.audiomxd` gives a non-zero word (if `notifyutil` is missing, use the verbose log line).
- [ ] 9. AirPods with Spatial Audio: still equalized.
- [x] 10. Drag one band slowly through 0 dB (e.g. -2 to +2) with music playing: listen for a blip as the band drops out of and back into the filter list.
- [ ] 11. Toggle audiomxd off and on in the app (Settings tab, Advanced; was the pane) with music playing: no click; it fades out and back in (status `active` follows).
- [ ] 12. (Optional) Play a file containing a NaN sample: audio continues after at most one muted block; the EQ fades back in.

Results 2026-12-12 (owner, iPhone 15 Pro, iOS 17.1.1, build 1.0.0~engine1 from PR #2 CI): installed and working; no clicks dragging a band through 0 dB; master off/on fades smoothly; EQ still applied after reboot without opening Settings. Items 4-6, 8, 9, 11, 12 not yet run.

## Plan 2 (devices) - pending device verification

Branch feat/timbre-devices. Install the CI artifact `Timbre-rootless`, respring,
then check each item and record the result next to it.

- [ ] 1. Speaker after install: no EQ until "EQ on this output" is on.
- [ ] 2. AirPods connected: the app's EQ header shows them (the pane is gone, ADR 0004). Set Bass Boost, then disconnect: the speaker sound is unaffected.
- [ ] 3. Reconnect the AirPods: Bass Boost comes back without opening Settings.
- [ ] 4. Wired or USB: gets its own profile.
- [ ] 5. A phone call on AirPods: the EQ doesn't switch or glitch, and music after the call still has the AirPods profile.
- [ ] 6. Reboot with the AirPods connected: their profile is applied.
- [ ] 7. Console: one publish per route change ("new device ..." once per device). No publishes while idle (battery).
- [ ] 8. Plan-1 leftovers: checks 4 (nesting log), 6 (CPU), 8 (status), 9 (Spatial Audio), 11 (daemon toggle) of the Engine v2 list above.
- [ ] 9. The very first install shows "Now playing through: iPhone Speaker" with "EQ on this output" off.
- [ ] 10. Console with Verbose on shows no device names or UIDs in plain text (they appear as <private>).
- [ ] 11. Bluetooth UID normalisation: with Verbose on and the private-data logging profile installed, connect AirPods, play music, then start a call / Siri. In Console, the "[routewatcher]" debug lines ("output port=... uid=... id=...") show the raw A2DP, HFP and LE UIDs (private) - confirm they all normalise to the same `bt.` id (the A2DP "-tacl" and HFP "-tsco" suffixes are dropped).
- [ ] 12. During a call on the iPhone earpiece (Receiver) the app edits the iPhone Speaker profile, and during any call route (AirPods HFP or earpiece) the EQ header and the master switch read "Changes apply after the call." (was the pane's footer; ADR 0004)
- [ ] 13. CPU meter: in the app, Settings tab > "Check my setup" twice (was the pane's Diagnostics; ADR 0004), 10 min apart, once with the phone idle and once with music playing. Record the "Since last check" percentages for audiomxd and Timbre (idle: ______ / ______, music: ______ / ______). Timbre's figure is an upper bound (wall time).

## Plan 3 (the Timbre app) - pending device verification

Branch feat/timbre-app. Install the CI artifact `Timbre-rootless` (version
1.0.0~app1), respring, then check each item and record the result next to it.

- [ ] 1. Timbre appears on the home screen after install, opens dark, and has the four tabs.
- [ ] 2. Dragging a point changes the sound with no clicks; releasing leaves exactly the shown curve.
- [ ] 3. Switching between the speaker and AirPods while the app is open moves the header; an edit lands on the right device.
- [ ] 4. A Sound that would make 25 filters is refused, with the message.
- [ ] 5. Import the file and paste text with an AutoEq correction; the curve shows the dashed correction; the sound changes.
- [ ] 6. In Check my setup, the advice is correct with music playing and idle, and the CPU line shows a small share (record the numbers: idle ______ / ______, music ______ / ______).
- [ ] 7. ~~The pane shows only the master switch...~~ Superseded: the pane was removed (ADR 0004); see "Device feedback" below.
- [ ] 8. Reboot: the EQ comes back without opening the app.
- [ ] 9. Pan versus pinch on a real device: one finger drags a point, two fingers pinch the Q, and neither gesture fires the other.
- [ ] 10. (Pane removed in ADR 0004: now only two app instances can race; keep as a low-priority check.) The pane and the app do not run Check my setup at the same time: start one in each; one of them reports "Another check is running", and neither shows the other's old answer.
- [ ] 11. The file picker imports a real ParametricEQ.txt (from Files) and the curve shows its correction.
- [ ] 12. The arm64-only platform app launches on the arm64e phone under Dopamine and stays open (not killed by AMFI or the trust cache). Check this before anything else in the app.
- [ ] 13. Uninstall removes the icon: `apt remove com.timbreeq.tweak` (or Sileo) leaves no Timbre icon on the home screen, and the install log shows no `uicache -u` error. Reinstall afterwards.
- [ ] 14. Toggle the master switch (now in the app's Settings tab), then run Check my setup: its answer agrees with the switch (no false "your last change wasn't applied").
- [ ] 15. Changes made in the app reach the daemons without a respring: drag a point, rename a preset's Sound, remove a correction, and hear each one at once (cfprefsd carries the writes; nothing calls `synchronize`).
- [ ] 16. Rename and delete a user preset from its chip's long-press menu; delete asks first. Remove a correction from the Correction row's sheet ("Remove correction"); the dashed line goes away and the sound changes.

## Device feedback (feat/timbre-feedback) - pending device verification

Branch feat/timbre-feedback. Install the CI artifact over the `1.0.0~app1`
package (an upgrade, not a fresh install), then check each item. The build is
`1.0.0~app3`, so `dpkg -i` (or Filza) installs it as an upgrade over
`1.0.0~app1` and removes the old pane's files. (Builds of this branch before
Task 4 still said `1.0.0~app1`.)

**Respring after installing or upgrading, before item 1.** SpringBoard keeps
the old store code loaded until it restarts: it ignores the active headphones
and replays the old new-device default on every replug, so items 5 and 5a would
fail for a reason unrelated to the code under test.

- [ ] 1. No Settings > Timbre entry after the upgrade. Close the Settings app from the app switcher first: a Settings app left running keeps its old list until it restarts. `ls /var/jb/Library/PreferenceBundles /var/jb/Library/PreferenceLoader/Preferences` shows no Timbre files.
- [ ] 2. The master switch at the top of the app's Settings tab turns the EQ off and on with music playing, and Check my setup agrees.
- [ ] 3. Quick action, warm: with the app open in the background, touch and hold the icon. It offers "Turn EQ off" while the EQ is on; choosing it silences the EQ at once and the app's switch shows off. The icon then offers "Turn EQ on", which brings it back.
- [ ] 4. Quick action, cold: close the app from the switcher, then use "Turn EQ off" from the icon. The EQ goes off before the app's UI appears, exactly once (Console, `com.timbreeq` / `quick-actions`: "shortcut delivered at scene connection", one "quick action ... (cold): published", then "model built"). Repeat with "Turn EQ on" (shown only while the EQ is off).
- [ ] 4a. Kept session (ADR 0004): after the upgrade, open the app by tapping the icon, then `killall Timbre` over SSH (do not swipe it away), then use "Turn EQ off" from the icon. It works, and the launch log's "open session ... delegate ..." lines show whether a session was kept and with which delegate. Also try the warm path without ever swiping the app away. A restored scene session must show the app's UI (the EQ tab), not a black screen: after the quick action, look at the app, then also open it again from the icon and check the UI draws.
- [ ] 4b. Static item: right after the upgrade, before opening the app, touch and hold the icon: "Turn EQ off" is there. (On the Simulator it is there on a fresh install before the first launch.)
- [ ] 5. Two earphones on one USB-C adapter keep separate EQs across replugs. Plug in the adapter with earphones A. On the EQ tab, "Listening on: Default ▾" shows under the output name; choose "Add headphones…", name it A, pick a Sound (for example Bass Boost) and import a correction in Find (the button reads "Apply to <adapter> · A"). Add B the same way with a different Sound and no correction. Unplug and replug the adapter: the last choice (B) is still active and plays B's Sound. Switch to A: A's Sound and correction play at once. Unplug, replug with A: A is still active and sounds like A. Both stay separate after a respring.
- [ ] 5a. Headphones menu: "Rename…" and "Delete…" are absent while Default is active. Rename A; Delete B asks for confirmation, then Default (or the remaining choice) is active and plays its own Sound. The switcher is not shown for the speaker or for AirPods. Outputs > the adapter (when it is not playing) lists Default, A and B with the active one checked.
- [ ] 5b. Switching headphones mid-drag: start dragging a point, and with the other hand switch headphones from the menu (or let go only after the switch). The curve shows the new headphones' Sound, and the drag did not change it.
- [ ] 5c. Correction row, palette, Outputs: with no correction, tapping the empty CORRECTION row ("Add a correction") opens the Find tab. The app shows the blue-to-cyan colours. The Outputs tab has no "New devices start with" card.
- [ ] 5d. One place per action: the SOUND row has no "›" and does nothing when tapped. A loaded correction's row opens its sheet (name, filter count, source and model), and both buttons work: "Replace from Find" closes the sheet and opens Find, "Remove correction" removes it. The "Editing: Correction | Sound" switch above the curve appears only when a correction is loaded, and switching it changes which points the curve shows; it disappears after the correction is removed.
- [ ] 6. Record the iOS version these ran on (target: 17.1.1; iOS 15–16 if available): ______.

## Plan 4 Task 3: new-device prompt (feat/timbre-autoeq) - pending device verification

Not testable on the Simulator: SpringBoard posts the notification, through
the private `-[UNUserNotificationCenter initWithBundleIdentifier:]`. Respring
after installing. Logs: Console, subsystem `com.timbreeq`, categories
`routewatcher` ("new device ...") and `newdevice` (at most one "new-device
notification not posted: ..." line per SpringBoard run). Use devices never
connected to this phone since Timbre was installed: one seen before (even
before permission was granted) is never offered again, by design.

- [ ] N1. Open Timbre, Settings: the "Get notified when new headphones connect" card shows (no system alert by itself). Tap Allow and allow notifications.
- [ ] N2. Plug in a USB-C adapter or DAC never connected before. A notification "Find a correction for <adapter name>?" appears. Tap it: Timbre opens on Find with the name in the search field. Repeat with never-paired Bluetooth headphones.
- [ ] N3. Unplug and replug the same adapter, then respring and replug again: no notification either time (a device seen before). The speaker, wired headphones on the Lightning/3.5 mm adapter, AirPlay, CarPlay, a call (Bluetooth HFP or the earpiece) never notify.
- [ ] N4. Turn "Offer a correction for new headphones" off, connect another never-seen USB or Bluetooth device: no notification. Turn it back on: that device still never notifies (it is now known).
- [ ] N5. Deny notifications in iOS Settings > Notifications > Timbre, connect a never-seen device: nothing appears, SpringBoard keeps running, and Console shows one `newdevice` line ("not authorized"), not one per device.
- [ ] N6. EQ tab with a device that has no correction: there is no banner. Tapping the CORRECTION row ("Add a correction") opens Find searching for: the active named headphones (USB adapter with "Listening on: <name>"); else the Bluetooth headphones' name; else nothing (USB adapter on Default, wired, speaker). Also with AutoEq search off: turning search on then shows the query. A search with no match keeps the field editable and says "Try the headphones' model name."
- [ ] N7. Record whether `initWithBundleIdentifier:` worked on this iOS (N2 worked, or the `newdevice` log says "unavailable" or "raised"): ______.

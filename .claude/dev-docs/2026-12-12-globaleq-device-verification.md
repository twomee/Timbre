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
- Local builds: `~/theos/sdks/iPhoneOS26.5.sdk` is a dangling symlink (Xcode
  now ships 27.2). Building against Xcode's SDK compiles the tweak but not the
  prefs bundle (no private Preferences.framework). Use CI for the .deb, or
  install a patched SDK into ~/theos/sdks.
- Bass behaviour on headphones/AirPods not yet checked (a route change may
  also change the unit layout: re-capture logs on AirPods).

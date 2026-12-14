# Timbre 1.0: parametric engine, per-device EQ, AutoEq search and app

**Date:** 2026-12-12
**Status:** design, pending approval
**Builds on:** `docs/ARCHITECTURE.md`, `docs/adr/0001-hook-audio-server.md`,
`.claude/dev-docs/2026-12-12-globaleq-device-verification.md`

## 1. Intent

GlobalEQ, the working prototype, is going public as **Timbre**, a **free,
open-source tweak on GitHub**. Today it is
a 10-band graphic EQ controlled from a Settings pane, verified on a single
phone (iPhone 15 Pro, iOS 17.1.1, Dopamine).

What the owner wants a stranger to feel after installing it, in their words:
"wow, it's an amazing EQ, the UI is amazing, with great performance audio";
"the EQ does what it should, changes the sound as others want"; and "others
also like the AutoEq and Crinacle ones".

So success is:

1. **Wow on first open.** The UI itself is the impression.
2. **Great audio performance.** No glitches, no clicks, no noticeable
   battery cost.
3. **It works on other people's phones,** not just the one it was built on.
4. **AutoEq / Crinacle corrections are loved:** easy to find, and they sound
   exactly as AutoEq intends (parametric, not approximated).

## 2. Goals, non-goals, anti-goals

**Goals (1.0)**

- Parametric engine: up to **24 filters** (peak, low/high shelf, low/high pass),
  0.1 dB gain steps, free frequency and Q, plus preamp.
- **Per-device EQ** with automatic switching: speaker, each Bluetooth device,
  wired, USB devices. The speaker defaults to **off**.
- **Two layers per device:** an optional *Correction* (AutoEq) plus a *Sound*
  layer (built-in or user preset) stacked on top.
- **AutoEq search in the app** (on-demand download, nothing bundled) plus a
  file/paste import as fallback.
- **User presets:** save, rename, delete. A preset applies to the current
  device and is remembered for that device.
- A standalone **SwiftUI app** in the "Studio" style (dark, glowing curve you
  drag) with an output-first header. The Settings pane shrinks to the basics.
- **Click-free changes** while dragging the curve or switching devices.
- In-app **"Check my setup"** diagnostics for users on firmware we never tested.
- An open-source release: license, README, contributor docs, a Sileo repo.

**Non-goals (1.0)**

- Light theme (the Studio look is dark by design), iPad-specific layout,
  localization (English only).
- Per-app EQ, convolution/FIR (AutoEq's `.wav` impulse responses), the
  127-band GraphicEQ format.
- Authenticated settings channel (XPC). It stays a documented limitation, and
  XPC is the upgrade path.
- Rootful jailbreaks and iOS < 15.

**Anti-goals: a failure even if everything technically works**

- Any audible glitch, click or dropout caused by Timbre.
- Measurable battery drain: anything running while no audio plays, any
  polling or timers.
- A crash loop in `audiomxd`, `mediaserverd` or SpringBoard.
- Bundling or redistributing third-party measurement data, or using
  Crinacle's (or anyone's) name or brand as our own.
- "It does nothing" with no way for the user to find out why.

## 3. Constraints

- Rootless jailbreak (Dopamine, palera1n rootless), iOS 15–17, arm64e. Release
  binaries are built only with Apple clang (macOS CI); `check_arm64e_abi.py`
  gates every binary in the package.
- The audio daemons are **sandboxed**. Proven channel into them: notifyd
  (`notify_set_state` / `notify_get_state`, 64 bits per name).
- Render-thread rules (ARCHITECTURE.md): no malloc, no locks, no Objective-C,
  no IPC, no logging except one-time verbose diagnostics; per-thread state via a
  pthread key, never `_Thread_local`.
- Verified layout so far: on 17.1.1 `audiomxd` mixes through two `aumx/mcmx`
  units; there's no output stage, and `mediaserverd` doesn't render playback.
  Nested-render detection is implemented but **not yet verified on device**.
- AutoEq: the code is MIT, but the measurement data has **no stated license**.
  It comes from ~25 sources (crinacle, oratory1990, Rtings, …). Results live in
  `jaakkopasanen/AutoEq` under `results/<source>/<rig>/<model>/`; the index is
  `results/INDEX.md` (~850 KB of Markdown); the correction is
  `<model> ParametricEQ.txt`:
  ```
  Preamp: -6.5 dB
  Filter 1: ON LSC Fc 105 Hz Gain -2.5 dB Q 0.70
  Filter 2: ON PK Fc 224 Hz Gain -2.8 dB Q 0.41
  ```

## 4. Approaches considered (decided with the owner)

| Decision | Options | Chosen | Why |
|---|---|---|---|
| Scope of 1.0 | A: app on today's 10 bands, parametric later · B: new parametric engine now | **B** | Corrections that sound exactly as AutoEq intends are a success criterion; A would build the curve UI twice |
| Settings transport | 1: several notifyd names + generation counter · 2: XPC service · 3: shared file | **1** | Reuses the channel already proven inside the sandbox. XPC very likely needs sandbox workarounds in a system daemon (highest risk). Files depend on sandbox paths that change between iOS versions |
| Getting corrections | A: import file only · B: in-app search (+ import) | **B with import** | Search is the "wow"; import covers offline use and unlisted models |
| Correction vs preset | A: replace · B: stack (Correction + Sound) | **B** | "Neutral + my taste" is what AutoEq users expect; cap raised from 16 to 24 filters |
| Look | A Studio · B Console sliders · C Native | **A, with C's output-first header** | Matches "wow" and the parametric engine; sliders fight free filters |
| Distribution | free/OSS on GitHub · paid store | **Free, OSS, GitHub** | Owner's choice |
| Name | keep "GlobalEQ" · rename before release (Contour, CurveEQ, Tonefield, Soundshape, Voicing, Timbre checked) | **Rename to "Timbre"** | Owner's choice. "GlobalEQ" says what it does but is a common audio-hardware term, hard to search and to remember. Contour (an open-source Android EQ for the same audience), CurveEQ (Voxengo plugin) and Tonefield are taken; Soundshape is close to Sony's *Sound Shapes*; Voicing reads as speech. A web and GitHub search found no EQ app or tweak called Timbre. Renaming is cheap only before the first public release |

## 5. Design

### 5.1 Components and data flow

```
 Timbre.app (SwiftUI)            SpringBoard (tweak)              audiomxd / mediaserverd (tweak)
 ┌───────────────────────┐       ┌────────────────────────┐       ┌───────────────────────────────┐
 │ edit curve, presets,  │       │ route watcher (events) │       │ dispatch handler (off-thread):│
 │ AutoEq search/import  │       │ boot republish         │       │  seqlock-read 25 names →      │
 └─────────┬─────────────┘       └──────────┬─────────────┘       │  build config → atomic swap   │
           │ writes                         │ reads                │ render hook: crossfade to new │
           ▼                                ▼                      │  config, nested-render policy │
     Settings store (com.timbreeq.prefs) ◀──┘                      └───────────────▲───────────────┘
           │                                                                       │
           └──── both use GEQPublisher (Shared, C) ──▶ notifyd: hdr + f00…f23 ─────┘
```

- **Settings store** = the preferences domain `com.timbreeq.prefs` (today's
  `com.globaleq.prefs`, renamed)
  (cfprefsd keeps concurrent writers consistent). It is the single source of
  truth. The app and the Settings pane never keep their own copy; they re-read
  when they appear.
- **Publisher** (shared C + a thin Obj-C wrapper, evolved from
  `GEQPrefsBridge`): given the store and the *current output*, it resolves the
  device's profile, merges Correction + Sound into one filter list, computes the
  preamp, packs, and publishes. Both the app (live edits) and SpringBoard
  (output changes, boot) call it. Because it always computes from the store and
  the current output at publish time, the last publisher is always right.
- **Daemons** know nothing about devices, layers or presets: they receive "≤ 24
  filters + preamp + flags".

### 5.2 Settings model (store)

- `Filter { type: PK|LSC|HSC|LP|HP, freqHz, gainDb, q, enabled }`
- `Preset { id, name, kind: builtin|user, filters[] }`. The 13 built-ins become
  10 peak filters each at the ISO bands (Q 1.41), so they sound as they do
  today.
- `Correction { source, model, rig, fetchedAt, preampDb, filters[] }`, stored by
  value (works offline, survives AutoEq changes).
- `DeviceProfile { deviceId, kind: speaker|bluetooth|wired|usb|other,
  displayName, enabled, correction?, soundPresetId?, lastSeen }`.
  Device ID: Bluetooth = the route's unique ID; USB = its unique ID if stable,
  else its name; wired = one shared `wired`; speaker = `speaker`.
- Global: `newDeviceDefaultPresetId` (Flat), `offerCorrectionForNewDevices`
  (on), `autoPreamp` (on), advanced: target, per-daemon switches, verbose.
- Defaults: speaker profile **disabled**; new devices start with the default
  preset and no correction.
- **Filter budget:** the merged list is at most 24 filters. Peak filters at
  0 dB are dropped before counting, so built-in presets cost only their
  non-zero bands (Bass Boost = 4). If Correction + Sound still exceed 24, the
  app refuses to apply the Sound preset and says why; an imported correction
  with more than 24 filters is rejected at import. *(My call.)*
- **Manual preamp:** with auto preamp off, Settings shows a preamp slider
  (−24…+6 dB). *(My call.)*
- **No migration:** v1 was never published; the owner's phone is reset to
  defaults on upgrade. *(My call.)*
- Writers: the app writes everything. SpringBoard writes only
  `DeviceProfile.lastSeen` / creates the profiles of newly seen devices,
  each under its own key, so it never overwrites an edit made in the app.

### 5.3 Wire format v2 (notifyd)

Names: `com.timbreeq.v2.hdr`, `com.timbreeq.v2.f00` … `f23`; change signal
`com.timbreeq.v2.changed`. v1 names are retired (the tweak and the daemons ship
in one package, so mixed versions can't happen).

Header word (64 bits): `valid(1) · version(3) · generation(16) · count(5) ·
preamp(9, −25.5…+25.5 dB in 0.1 dB) · enabled · verbose · audiomxd ·
mediaserverd · target(2)` plus spare bits for future use.

Filter word: `valid(1) · type(3) · freq(12, log scale 20 Hz–20 kHz) ·
gain(9, −24.0…+24.0 dB in 0.1 dB) · q(10, log scale 0.1–10)`; the rest is spare.

Protocol: the publisher writes f00…f(count−1), then the header with
generation+1, then posts `changed`. The daemon reads hdr → filters → hdr; if the
generation changed, it retries (max 3, then keeps the previous config and logs).
Unpacking clamps every field, as today (bounded impact of the open channel).

The **preamp is computed by the publisher** (shared C): the peak of the
merged response on a log grid, as today's auto preamp does (auto); with auto off, the correction's preamp plus the
manual preamp. The daemon applies exactly what it is given, so the
curve in the app and the sound always match.

### 5.4 Daemon engine

- **Off the render thread** (dispatch handler): read the names, unpack the
  filter *parameters* into a new config, and publish it through a single-writer
  seqlock / double buffer. No malloc on either side. Each stream computes its
  own coefficients for its own sample rate when it sees a new generation, on
  the render thread, as `geq_eq_configure` does today (bounded math, no
  allocation).
- **Render thread:** a stream notices the new generation and **crossfades**
  from the old filter set to the new one over ~20 ms, running both chains
  during the fade. This is my call over interpolating coefficients: biquad
  coefficient interpolation can go unstable during fast sweeps, and the
  crossfade is always stable. It costs 2× CPU for 20 ms. Each stream keeps the
  state of both chains.
- Filters above ~0.45 × sample rate are skipped (existing Nyquist guard). Zero
  filters + 0 dB preamp → bypass, bit-exact, with no math.
- Everything else stays: role policy, nested-render detection, per-stream
  state, format support, clamps.
- **CPU budget:** 24 filters ≈ 20 M ops/s per mixer. Acceptance: the audiomxd
  CPU difference between EQ on and off while playing is < 1 % of one core.

### 5.5 Output switching (SpringBoard)

- Event-driven route-change observer: no polling, no timers. On a change it
  identifies the current output (kind, unique ID, name), creates its profile if
  new, and publishes through the publisher.
- If the device is new and `offerCorrectionForNewDevices` is on, it posts a
  local notification "Find a correction for <name>?" that deep-links into
  Find with the name filled in.
- Must stay cheap and crash-proof: no work on the main thread beyond reading
  the route; any failure → log and publish nothing (the daemons keep the
  previous config).

### 5.6 The app

- SwiftUI, iOS 15+, rootless app bundle in `/var/jb/Applications`, installed by
  the same `.deb` (postinst runs `uicache`). Unsandboxed via entitlements so it
  can use the preferences domain. Dark only.
- **Tabs:** EQ · Find · Outputs · Settings (mockups:
  `.superpowers/brainstorm/*/content/app-screens-v1.html`, `home-layers-v2.html`).
  - **EQ:** header card "Now playing through <device>" with the on/off switch and
    two rows, Correction and + Sound. Below that, the curve: the combined
    response, glowing, with the correction alone as a faint dashed line. Points
    are the filters of the selected layer: drag ↕ gain, ↔ frequency, pinch Q,
    double-tap to add, long-press for type/delete. Below the curve: the values
    of the selected filter, then Sound chips (None, built-ins, user presets,
    "Save as…").
  - **Find:** search AutoEq models. Each result shows its measurement source
    and rig type. "Apply" stores it as the Correction of the current device.
    Also: import a `ParametricEQ.txt` file or paste its text.
  - **Outputs:** connected device, remembered devices (each with its layers and
    switch, editable, deletable), new-device rules.
  - **Settings:** auto preamp, "Check my setup", advanced (target, daemons,
    verbose), About (license, AutoEq credit, every measurement source).
- **The curve uses the same C code as the daemon** (`Shared/` via a bridging
  header), so what's drawn is exactly what plays.
- Live publishing while dragging is throttled to ~30 Hz (the crossfade makes
  each step click-free).
- **AutoEq client:** HTTPS from `raw.githubusercontent.com` only. Downloads
  `INDEX.md` on first search, caches it with ETag, refreshes at most daily.
  Parses defensively (`- [Model](./source/rig/Model)` lines). Size limits:
  index ≤ 5 MB, correction ≤ 64 KB. A parse failure keeps the last good
  index; the import path always works.
- **Check my setup:** the app posts `com.timbreeq.v2.status-request`. Each
  daemon's dispatch handler answers on `com.timbreeq.v2.status.<daemon>` with
  a word: loaded, active, units seen per role, nesting seen, last render
  (coarse). Event-driven, zero cost when not asked. The app turns that into
  plain advice ("audiomxd is processing through 2 mixers ✓",
  "no audio daemon answered: reinstall / respring").

### 5.7 Settings pane

Keeps: master switch, current device + preset (read-only), "Open Timbre".
Everything else moves to the app.

### 5.8 Open-source release

- `LICENSE` (MIT), `CONTRIBUTING.md`, README rewritten for users (install,
  screenshots, supported versions, known limitations including the open
  settings channel and "tested on …" list).
- `control`: package `com.timbreeq.tweak`, Name "Timbre EQ", version 1.0.0,
  real Maintainer/Author fields. The old `com.globaleq.tweak` package is never
  published; its `Conflicts`/`Replaces` cover the owner's test phone.
- Rename the GitHub repo `GlobalEQ` → `Timbre` (GitHub redirects the old URL);
  the tweak, prefs bundle, dylib and Swift module names follow.
- Distribution: a Sileo/Zebra repo on GitHub Pages, built by CI from a release
  tag (Packages, Release). Later, optionally, submit to a large repo.
- **Release blockers:** (1) written OK from the AutoEq maintainer for in-app
  fetching (and ideally from Crinacle); without it, ship Find showing only
  sources that allow it, or import only; (2) the device checklist below passes;
  (3) the name: no "Timbre" package in Sileo's search across the default repos
  and no conflicting registered mark in the USPTO search for audio software.

### 5.9 Testing and verification

- Host unit tests (C, existing harness, ASan/UBSan, coverage gate): wire v2
  pack/unpack + clamping; seqlock read with a torn write; each filter type's
  magnitude at known points; merge of layers; preamp computation; crossfade
  continuity (no sample step above a threshold during a switch); nested policy
  unchanged; the v1 device-observed tests updated.
- App logic (models, AutoEq index/file parsers, profile resolution) lives in a
  Swift package tested with `swift test` on macOS CI. Parser fixtures are
  **synthetic** files in the AutoEq format (no third-party data in the repo).
- **Device checklist** (each a release blocker): nested-render result;
  Spatial Audio on AirPods still equalized; CPU budget; automatic switching
  speaker ↔ AirPods ↔ wired; no clicks while dragging; reboot → settings
  republished; "Check my setup" correct; at least one community beta on
  iOS 15/16 and another 17.x.

## 6. Left to the builder

- Exact bit positions and code points within the formats above (keep the
  ranges and the generation/seqlock protocol).
- Which route-change API SpringBoard uses (AVAudioSession notification,
  MediaRemote or another private signal), as long as it is event-driven and
  gives kind + unique ID + name. Verify on device.
- Crossfade length and shape (≈20 ms, equal-gain), as long as the continuity
  test passes.
- App internals: architecture (e.g. MVVM with an observable store), file
  layout, animation details, haptics. The project structure should follow
  current SwiftUI conventions.
- How the app target is built (Theos with Swift, or an Xcode project packaged
  into the `.deb`), as long as CI builds it on macOS and the ABI check covers
  it.
- Index cache location and refresh policy within the limits above.

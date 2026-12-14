# Timbre architecture

## Goal

One equalizer that affects every app (Music, Spotify, YouTube, Safari, games)
on a rootless jailbreak (Dopamine, iOS 15–17, arm64e), configurable live from
Settings, without ever risking the system audio service.

## Where the audio is

```
 App process                        Audio server (sandboxed daemon)
 ┌──────────────┐  XPC / shm       ┌──────────────────────────────────────────┐
 │ AVPlayer,    │ ───────────────▶ │ per-client converters  (aufc)  ─┐        │
 │ AudioQueue,  │                  │ mixer                  (aumx)  ◀┘ ── ▶ ① │
 │ RemoteIO ... │                  │ output stage           (auou bus 0) ── ▶ ② │
 └──────────────┘                  │ microphone             (auou bus 1)  ✗   │
                                   └──────────────────────────────────────────┘
                                     iOS 17: audiomxd   (older: mediaserverd)
```

Apps do not drive the speaker themselves. On iOS their audio is shipped to a
system daemon that mixes all clients and feeds the hardware. Hooking that daemon
gives a *global* EQ with a single injection point; per-app injection would need
a hook in every process and would miss apps that bypass the hooked API.

On iOS 17 the audio server was split out of `mediaserverd` into `audiomxd`.
Sources disagree on which daemon renders which path on each 17.x build, so the
tweak loads into **both** and each one is independently switchable.

## Components

| Component | Runs in | Responsibility |
|---|---|---|
| `Shared/geq_dsp.*` | daemons, publishers | filter types, RBJ biquad designs (double precision), response math |
| `Shared/geq_chain.*` | daemons | up to 24 biquad sections + one linear preamp, validation of every field |
| `Shared/geq_xfade.*` | daemons | two chains and a 20 ms linear crossfade between them |
| `Shared/geq_wire.*` | everywhere | wire format v2: pack/unpack, seqlock read and write |
| `Shared/geq_config_slot.*` | daemons | lock-free hand-off of the current config to the render threads |
| `Shared/geq_publish.*` | publishers, daemons | layer merge, preamp rule, cross-process publish lock, the daemon gain cap (`geq_config_limit_gain`) |
| `Shared/geq_device.*` | publishers | output port strings -> device id and kind; which routes are call routes |
| `Shared/geq_profile.*` | publishers | global settings + one device's correction and sound layers -> `geq_config` |
| `Shared/geq_status.*` | daemons, app | the status word of "Check my setup" |
| `Shared/geq_cpu.*` | daemons, app | the CPU meter's word and share math |
| `Shared/TMBStatusProbe.*` | app | the "Check my setup" request/reply and its cross-process check lock (host-tested) |
| `Shared/TMBPaneSupport.*` | app | the no-route -> speaker and call-earpiece -> speaker rules, generic output names (host-tested; the name predates ADR 0004) |
| `Shared/geq_settings.*` | everywhere | preference domain, target policy enum, presets |
| `Shared/geq_policy.*` | daemons | which `AudioUnitRender` calls to touch (pure logic) |
| `Shared/geq_stream.*` | daemons | lock-free per-(unit, bus) registry + the render step |
| `Shared/TMBStore.*` | SpringBoard, the app | typed access to `com.timbreeq.prefs` (`profile.*`, `seen.*`, presets, globals); the app writes every key except `seen.*`; schema in [STORE.md](STORE.md) |
| `Shared/TMBPublisher.*` | the app, SpringBoard | current output's profile -> merged config -> notifyd (Objective-C; the only publisher) |
| `Shared/TMBOutput.*` | the app, SpringBoard | an output port's strings -> stable device id (host-tested) |
| `Shared/TMBOutputs.*` | the app, SpringBoard | the current route, via AVAudioSession looked up at runtime (never linked) |
| `Tweak/TMBRouteWatcher.*` | SpringBoard | route change / media-services reset -> record the device in `seen.*` -> republish |
| `Tweak/TMBNewDeviceNotifier.*` | SpringBoard | first sight of a USB/Bluetooth output -> local notification "Find a correction for <name>?" opening `timbre://find?q=` |
| `TimbreKit/.../AutoEq/` | the app | AutoEq client: path validation, index parser, ETag cache policy, search (pure, behind `Fetching`) |
| `Tweak/Tweak.x` | daemons, SpringBoard | the only CoreAudio/Logos code: hooks, settings queue, status reply |
| `TimbreKit/` | the app | Swift logic of the app (state, curve math, import, advice) plus `GEQCore` and `TimbreStoreObjC` SwiftPM targets over symlinks into `Shared/` |
| `App/` | the app | the SwiftUI views and the Theos app build |

Everything under `Shared/` except the bridge is plain C with no OS dependencies
so it is unit tested on Linux in CI (`make test`).

## Data flow for a settings change

1. User changes a setting -> the Timbre app writes `com.timbreeq.prefs` via cfprefsd.
2. `TMBPublisher` reads the current output (`TMBOutputs`; none = the
   speaker), resolves that device's profile from `TMBStore` with
   `geq_profile_resolve` into a `geq_config` (merged filters, preamp, flags),
   takes the publish lock, writes the header with `generation + 1` marked
   WRITING, the filter words `f00..f(n-1)`, then the header again with the
   mark cleared, then posts `com.timbreeq.v2.changed`.
3. Each daemon's dispatch handler (a serial settings queue) runs
   `geq_wire_read`, and on success stores the config in its `geq_config_slot`.
4. On its next render block each stream sees a new slot generation, loads the
   config and starts a 20 ms crossfade to the new filters (see below).

Why notifyd instead of reading the plist: the daemons are sandboxed and cannot
reliably read `/var/mobile/Library/Preferences`. notifyd is reachable from every
sandbox. notifyd state is lost on reboot, so `TMBRouteWatcher` publishes once
unconditionally when SpringBoard starts, and again on every route change or
audio-server restart (see the next section).

## Per-device profiles (plan 2)

The EQ follows the output that is playing. Data flow:

1. The audio route changes (AirPods connect, headphones unplug) or the audio
   server restarts. `TMBRouteWatcher` in SpringBoard, on a private serial
   queue (never main, no timers), reads the current output.
2. It records the device in the store as `seen.<deviceId>` (kind, display
   name, last seen) and logs "new device" the first time it sees one.
3. `TMBPublisher` resolves the **current** output's profile
   (`profile.<deviceId>`: enabled flag, correction layer, sound preset) with
   `geq_profile_resolve` and publishes it on the wire as in the section above.
   The correction and sound are the output's **active headphones'**
   (below); `-[TMBStore profileForDeviceId:kind:]` is the one place that
   resolves them, so the publisher and SpringBoard need no code of their own.
4. Each daemon applies `geq_config_limit_gain` to what it read (below), then
   crossfades to it and renders.

Who writes which prefs key: the Timbre app is the single writer of every key
except `seen.*`, the master switch `enabled` included; SpringBoard writes
`seen.*` only. With one writer per key, the app's read-modify-write of a whole
profile or of the `presets.user` array can never lose an update, and a route
change can never overwrite an edit in progress ([STORE.md](STORE.md)). The app
shows the profile of whatever is playing (with no route it falls back to the
speaker). The speaker profile starts with the EQ off; every other new device
starts on.

### Headphones on one output

An analog plug has no chip and reports no identity: a USB-C to 3.5 mm adapter
is the same output whichever earphones are plugged into it. So a wired, USB or
other output holds a list of named **headphones**, and the user picks the
active one; each has its own Sound and Correction (and its own Custom preset,
`user.custom.<deviceId>/<hpId>`). "Default" is the profile's own keys and is
not an entry. `enabled` always belongs to the output. A Bluetooth headset is
already its own output and the speaker is fixed, so neither shows the
switcher. Keys and rules: [STORE.md](STORE.md#headphones).

In the app, the EQ header shows "Listening on: <name> ▾" (`HeadphonesSwitcher`)
with the list, "Add headphones…", "Rename…" and "Delete…" (the last two not
for Default; delete asks first). `AppModel.selectHeadphones(_:)`,
`addHeadphones(named:)`, `renameHeadphones(_:to:)` and `deleteHeadphones(_:)`
save, then publish through the coalescing publisher; a failure goes to the
status line. Changing the active headphones is handled like an output change:
a live gesture is cancelled and the selection cleared, so nothing of a drag
lands on the new headphones. New headphones start Flat with no correction and
become active; deleting the active ones falls back to Default. Find applies
to "<output> · <headphones>", and an output's page in Outputs lists its
headphones.

Call routes (BluetoothHFP, Receiver) never switch the playback EQ: the
watcher ignores them and the publisher skips publishing for them
(`geq_device_is_call_route`), so music after a call still has the headset's
profile and the call audio is not glitched by a config swap.

`AVAudioSession` is looked up at runtime (`NSClassFromString`) and never
linked, so `audiomxd` and `mediaserverd`, which also load the tweak, do not
pull in AVFAudio. Only SpringBoard and the app ask for the route
(`TMBOutputs`).

Device names and UIDs identify a person's headphones, so they are logged with
`%{private}`: Console shows `<private>` unless the device is set up to reveal
them.

### The daemon gain cap

The daemons do not trust the wire (the channel is open, see the threat
model): after reading a config each applies `geq_config_limit_gain`, which
keeps the filters' worst response plus the preamp at or below
+12 dB (`GEQ_MAX_PEAK_GAIN_DB`) with a 0.5 dB margin, as measured on its sample
grid. The response is checked
at every standard sample rate (8 kHz to 192 kHz) on a log grid, and each local
maximum is refined by golden-section search, so a narrow peak between grid
points is not missed. If lowering the preamp is not enough, it scales all
boosts by one common factor; if that still fails (resonant pass filters) or
the preamp is not finite, it disables the config. It never raises anything.
This is a numerical bound verified by dense scans in the tests, not an
analytic guarantee; the margin absorbs the residual sampling error. It runs on
the settings queue, never on a render thread.

## The Timbre app (plan 3)

The app is where a person edits sound. It is SwiftUI, installed at
`/var/jb/Applications/Timbre.app`, opens dark, and has four tabs: EQ, Find,
Outputs and Settings. It is the only settings UI: the Settings > Timbre pane
was removed ([ADR 0004](adr/0004-app-is-the-only-settings-ui.md)).

### Who writes what

One writer per key, so no read-modify-write can lose an update:

| Writer | Writes |
|---|---|
| The app | every key except `seen.*`: `profile.*`, `presets.user`, `hiddenDevices` and every global, the master switch `enabled` included |
| SpringBoard (the tweak) | `seen.*` only |

The app reads `seen.*` but never writes it. Details are in
[STORE.md](STORE.md).

### The master switch and the quick actions

The Settings tab starts with the master switch. It calls
`AppModel.setMasterEnabled(_:)`: save `enabled`, then publish through the
coalescing publisher; a failure goes to the status line, and a write the store
did not keep publishes nothing. During a call it shows "Changes apply after
the call."

The Home Screen quick actions on the app icon are the safety net for an app
that will not open; uninstalling in Sileo is the last resort.

* "Turn EQ off" is static (Info.plist), there from install on. "Turn EQ on" is
  dynamic (`QuickAction.items(enabled:)`), set while the EQ is off.
* The app delegate (`App/Sources/QuickActions/AppDelegate.swift`, installed
  with `UIApplicationDelegateAdaptor`) builds the model lazily, when the first
  view asks for it.
* A SwiftUI app is scene-based, so UIKit delivers a shortcut to the scene: a
  cold launch in the connection options (`scene(_:willConnectTo:options:)`), a
  warm one in `windowScene(_:performActionFor:completionHandler:)`.
  `SceneDelegate` is declared in Info.plist and returned from
  `application(_:configurationForConnecting:options:)`; SwiftUI ignores the
  plist unless the app delegate answers that call.
* Cold: `ColdQuickAction` writes `enabled` through the store, then runs the
  blocking `+[TMBPublisher publishForCurrentOutput]` on a global queue while
  main waits at most 0.5 s. Then the model is built and reads the saved state.
* Warm: `AppModel.perform(_:)`.
* `launchOptions[.shortcutItem]` is read too and the delegate then returns
  `false`; `QuickActionDispatcher` (TimbreKit, tested) performs a cold
  launch's action exactly once whichever path sees it.

### Layers

```
 SwiftUI views (App/Sources)       UI only, no logic
        |
 AppModel and friends (TimbreKit)  state, edits, curve math, import, advice
        |   protocols: SettingsStoring, Publishing, OutputProviding
 EngineBridge / Live (TimbreKit)   the only Swift that touches the C engine and TMBStore
        |
 GEQCore (C) + TimbreStoreObjC     the same files the tweak builds, from Shared/
```

The views hold no business logic. The model talks to the store, the publisher
and the output watcher through protocols, so the unit tests use fakes and run
with `swift test` on a Mac or a CI runner, without a device.

### TimbreKit and the SwiftPM targets

The engine and the store stay in `Shared/`, the single source of truth that
Theos and the Makefiles also build. `Package.swift` has three targets:

* `GEQCore` (C) and `TimbreStoreObjC` (Objective-C) are directories of
  checked-in symlinks into `Shared/`, because SwiftPM wants a target's sources
  and public headers under one directory. Each has an `include/` with an
  umbrella header and a module map.
* `TimbreKit` (Swift) holds the app logic and imports the two targets.

So the host tests and the app compile the same engine code as the daemons.

### The app build

Theos has no SwiftPM package support for apps, so `App/Makefile` uses
`application.mk` and compiles everything into one module:

* the Swift files are `App/Sources/**` plus every file in
  `TimbreKit/Sources/TimbreKit`;
* the C and Objective-C file lists are taken from the two symlink directories
  with `wildcard` (the SwiftPM targets are the source of truth);
* `App/Timbre-Bridging-Header.h` (found by name) imports the C and store
  headers. `scripts/check_bridging_header.py`, run by `scripts/lint.sh`, fails
  if the header and the umbrella headers name different headers, and
  `scripts/gen_app_icon.py --check` fails if the icon drifts from its script;
* the app is built against Xcode's iOS SDK, not the 16.5 SDK that CI passes
  for the tweak. Swift 6 cannot rebuild SwiftUI's interface from the older
  SDK. The deployment target is still iOS 15.0;
* it is signed with `App/entitlements.plist` (platform-application, no
  container, no sandbox), so it can reach `/var/mobile` preferences and the
  notifyd names.

### The ABI allow-list for the arm64-only app

The app is **arm64 only**. arm64e is needed only by code injected into arm64e
system processes (the tweak dylib). An arm64 main
executable runs natively on an arm64e phone. An arm64e app would also mix
images: swiftc does not sign `class_ro` pointers and clang does, so the
linker turns signing off for the image while the Objective-C classes keep
signed fixups.

`scripts/check_arm64e_abi.py` keeps the rule exact. Every arm64e slice in any
Mach-O must use the ptrauth ABI. A Mach-O with no arm64e slice passes only if
it is on `--allow-arm64-only` (the app binary alone), and it must then have an
arm64 slice. An allow-list entry that matches no file is an error. CI runs it
over every Mach-O in the extracted `.deb` (`--tree`, at least 3 files).

### Live editing: coalesced publishing

Dragging a point must change the sound without clicks and without flooding
the publish lock. The app does not publish from the gesture. Each touch event
updates the model in memory (the curve follows it); the edited layer is
written to the store only right before a publish and at the release, so a
120 Hz drag costs about 30 cfprefsd writes a second, not 120. An event that
changes nothing writes nothing. After writing, the app asks `TMBPublisher` to
`publishForCurrentOutputAsync:`. That
call runs on the publisher's own queue, never on main, and coalesces to the
latest state. On top of that, `PublishThrottle` limits live drags to 30
publishes per second, with a trailing publish so the last value always goes
out. When the finger lifts, the final state is published, so the sound is
exactly the curve that is shown. If the output changes mid-drag, the model
writes what the gesture changed to the old device, then cancels the gesture,
so an edit never lands on the new device.

Edits made while a call route is current are saved but not published ("Changes
apply after the call.").

### Status without alerts

Every screen shows problems as non-modal status text (on the EQ tab, a status
line in the values card under the curve; the same in Find, Outputs and
Settings). A modal alert during a
drag would cancel the gesture, so the app never raises one for a publish
failure. A typed status enum (`AppStatus`) carries the message. The one
exception is deleting a user preset, which asks for confirmation first,
because it cannot be undone and no gesture is live then.

### The curve

The graph draws the **shape** of the response: the filters' summed response
with the daemon gain cap applied (as `geq_config_limit_gain` would), but
without the preamp level. The preamp moves the whole curve up or down and
would hide the shape a person is editing. The correction layer is drawn
dashed. The response is computed off the main thread, because the cap's
search can cost milliseconds (tens of them for stacked big boosts). One
computation runs at a time and only the latest waiting request is kept, so
requests that arrive while one runs are dropped, never queued; this is not
tied to the display's frames.

### Check my setup in the app

The app asks the daemons through `TMBStatusProbe` (see "The status reply"
below): it zeroes the two reply words, posts the request and waits up to
300 ms. A `flock` check lock (`com.timbreeq.check.lock`, tried once) stops two
askers from clearing each other's replies. `DiagnosticsAdvice` in TimbreKit turns the
words into advice, and it trusts the daemon over the store:

* the daemon's report is the truth, and the store only explains it;
* "applied" is decided by comparing the wire header's generation and enabled
  bit with the generation the daemon reports, so a failed switch-off publish
  is not mistaken for a working EQ;
* the CPU line is Timbre's wall time in the hook as a share of one core. It
  is an upper bound on its CPU cost.

### Failure modes of the app

| Failure | Behaviour |
|---|---|
| Publish fails mid-drag | non-modal status text; the gesture goes on; the profile is already saved |
| Output changes mid-drag | the gesture is cancelled, nothing is written to the new device |
| Headphones switched mid-drag | the same: the drag so far stays on the old headphones, the rest is ignored |
| A Sound that would make more than 24 filters | refused, with a message; nothing is saved |
| Another check is running (another asker) | "Another check is running"; the words are not touched |
| A daemon does not reply within 300 ms | shown as "not responding", never as its old answer |

### AutoEq search (plan 4)

Find searches AutoEq by model name and applies the chosen correction. The data
is never in the repo: the app fetches it on demand from
`https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/`
(option A of the plan-4 design; see the README's "AutoEq data and credits").

| Piece | Where | Does |
|---|---|---|
| `AutoEqPath` | TimbreKit | the only two URLs (`INDEX.md`, `<path>/<model> ParametricEQ.txt`); validates an index path (decoded, 2-3 segments, no `.`/`..`/`/`/`\`/control characters, <= 512) and re-encodes it, so no URL leaves the base |
| `AutoEqIndex` | TimbreKit | parses `INDEX.md` bullets into entries (model, source, rig, path); a bad line is skipped and counted, never fetched |
| `AutoEqClient` | TimbreKit | the cache policy: a cached index younger than 24 h is used as is; otherwise a conditional GET (`If-None-Match`); a 304 keeps the cache; a failed, oversized (> 5 MB) or empty refresh keeps the last good index and backs off 5 minutes; concurrent callers share one refresh |
| `AutoEqSearch` | TimbreKit | local, synchronous search: every word must match, exact > prefix > rest, at most 50 results |
| `URLSessionFetcher`, `FileIndexCache` | TimbreKit `Live/` | thin adapters: ephemeral session, 15 s timeout, no cookies, no redirects, `Timbre/<version>` user agent; the index cached in the app's caches folder |
| Find (`App/Sources/Find`) | the app | debounced (150 ms) search field, result rows crediting `<source> · <rig>`, the existing import preview; only the latest preview shows |

The "AutoEq search" setting is app-local (`UserDefaults.standard`) and defaults
to on; off means nothing is fetched and import still works. An applied
correction stores `source` = `AutoEq · <source>`, plus rig and model. Settings
> About lists AutoEq and every source in the cached index.

**The owner's kill switch.** `make package AUTOEQ_SEARCH=0` compiles the app
with `TIMBRE_NO_AUTOEQ_SEARCH`: Find gets `DisabledAutoEqLoader` and
`DisabledSearchSetting` (always off, refuses on), `URLSessionFetcher` and
`FileIndexCache` are left out of the binary, Settings hides search and the
new-headphones offer, and the notifier offers nothing. CI builds this variant
and checks that its app does not link `NSURLSession`.

**Why a protocol boundary.** The index is untrusted input from the network.
Keeping parsing, validation and the cache policy pure (scripted `Fetching`
fakes in tests) means the hostile cases (`../`, an encoded `%2F`, a 10 KB
line, a truncated body, a 5xx) are unit tested on macOS CI without a network.

### The new-device notifier (plan 4)

`TMBRouteWatcher` already records every output in `seen.*`, and
`-[TMBStore recordSeenDeviceId:kind:name:]` reports whether the device is new.
Only then does `TMBNewDeviceNotifier` run, so it fires once per device id ever
(`seen.*` outlives resprings) and costs nothing otherwise: no timers, no
polling.

- It offers only for USB and Bluetooth outputs with a real id (not
  `usb.unknown` / `bt.unknown`), never for a call route, and only while the
  shared global `offerCorrectionForNewDevices` (default YES, written only by
  the app) is on.
- It posts a local notification for the app's bundle id through the private
  `-[UNUserNotificationCenter initWithBundleIdentifier:]`, looked up at runtime
  behind `respondsToSelector:` checks. UserNotifications is not linked: the
  same dylib is injected into the audio daemons. If the API is missing, raises,
  or the app has no notification permission, nothing is posted and one log
  line is written, once.
- Posting goes through `TMBNotificationPosting`, so the decision is
  host-tested with a fake poster. The poster comes from a provider that is
  called only after every check above passes, so the private API is never
  started for an output that is not offered, nor with the setting off. The
  `AUTOEQ_SEARCH=0` build compiles the live poster out and never offers. The notification opens
  `timbre://find?q=<name>` (query capped at 128 characters), which opens Find
  with the name filled in.

## Wire format v2 and the seqlock read

`notify_set_state` carries one `uint64_t` per notify name, so a config of up
to 24 filters is 25 names: `com.timbreeq.v2.hdr`, `com.timbreeq.v2.f00` ..
`f23`, plus the signal `com.timbreeq.v2.changed`. The bit layout is documented
in `Shared/geq_wire.h`; in short:

* **Header:** valid bit, version (must be 2), 16-bit generation, filter count
  (0..24), preamp (0.1 dB steps, -25.5..+25.5), enabled, verbose, per-daemon
  flags, target policy.
* **Filter word:** valid bit, type (0..4), 12-bit log frequency (20 Hz-20 kHz),
  9-bit gain (-24..+24 dB, 0.1 dB steps), 10-bit log Q (0.1-10).
* Unpacking clamps every field; a fresh notifyd returns 0 for a name, and a
  word without the valid bit means "no data yet" (`GEQ_WIRE_EMPTY`).

Why several names and not one: a notifyd state slot is exactly 64 bits, and a
parametric filter needs about 35. The price is that a config is not written
atomically, so readers need a consistency check. That is a **seqlock** on the
generation counter:

* The writer (`geq_wire_write`) makes three steps: (1) the header with the
  new generation (`generation + 1`) and the **WRITING** bit (header bit 23)
  set, (2) the filter words, (3) the same header with WRITING clear. It stops
  at the first failed `notify_set_state`, which leaves the header WRITING.
* The reader reads header -> filters -> header again. It retries if the first
  header has WRITING set or the two headers differ (`GEQ_WIRE_MAX_RETRIES` = 3
  attempts). After that it reports `GEQ_WIRE_TORN`, leaves its output
  untouched, and the daemon keeps the config it has. The publisher posts
  `changed` only after step 3, so a read that gave up because of a live write
  is always followed by another notification.
* The guarantee: with writers serialised by the publish lock, a filter word
  only changes while the header says WRITING. A read that saw the same clean
  header before and after its filter reads therefore returns exactly one
  publisher's complete set, never a mix. That covers a writer that is stalled
  part-way, a writer that runs a whole publish during the read, and a write
  that failed part-way (the header stays WRITING until the next successful
  publish, so daemons keep the previous config). The only gap is ABA: 65536
  publishes inside one read would wrap the generation back to the same value.
* Generations wrap at 16 bits by design; daemons only compare for "different
  from the one I applied".

## The publish lock

Two processes publish: the Timbre app (user edits, quick actions) and
SpringBoard (boot publish, route changes). Without coordination their
25-word writes can interleave and a reader can see a header from one config
with filters from another, with the generation unchanged between two reads.
The seqlock only protects against a writer that is mid-write when the reader
looks; it cannot tell two writers apart.

`geq_publish_lock` is an `flock` on
`/var/mobile/Library/Caches/com.timbreeq.publish.lock`, taken for the whole
read-generation / write / post sequence (`geq_publish_write`, then the post),
with a bounded wait of about 2 s (200 tries, 10 ms apart). If the lock cannot
be taken the publish **fails** (logged, `NO`): writing without it could
interleave two writers, which the seqlock cannot detect. Because the wait can
block, publishing never runs on a main thread: SpringBoard publishes from a
utility-QoS queue and the app publishes asynchronously, coalesced
to the latest state. Inside one process, `TMBPublisher` additionally
serialises on a private dispatch queue.
`flock` is released by the kernel if a publisher dies, so a crash cannot wedge
publishing.

A write that fails part-way (a `notify_set_state` error) leaves the header
WRITING: daemons read it as torn and keep their current config until the next
successful publish rewrites all 25 words. A failed write posts no
`com.timbreeq.v2.changed`, so running daemons are not even woken. A daemon that
restarts while the header shows WRITING stays transparent (passes audio
through untouched) until the next successful publish.

## The config slot (daemon hand-off)

The settings queue is a normal thread; render threads are realtime. They must
never wait for each other, or a descheduled queue thread holding a lock would
glitch audio (priority inversion). `geq_config_slot` is a second seqlock, in
memory, with one writer (the settings queue) and many readers:

* The writer makes `seq` odd, copies the `geq_config`, makes `seq` even, then
  bumps `generation`.
* A render thread first compares the slot's `generation` with the one its
  stream has applied (one atomic load per block). Only on a difference does it
  `load`: copy between two reads of `seq`, accept only if both are equal and
  even.
* If the copy keeps tearing (3 attempts) the load fails and the stream **keeps
  its current filters** for this block; it tries again on the next one, because
  `applied_generation` was not updated. The render thread never blocks, never
  writes shared state, and never allocates.
* Generation 0 means "never published": streams stay bit-exact bypass.

## The crossfade

On a new generation a stream designs the new filter set into the chain that is
not current, seeds it with the current chain's filter history (warm start), and
mixes the output from old to new with a linear gain over 20 ms
(`GEQ_XFADE_MS`). A set that arrives mid-fade is queued (latest wins) and
starts when the fade ends. Disabling fades to an empty set, then to bit-exact
bypass; zero filters and 0 dB means no processing at all. Deselecting a daemon
in settings (the per-daemon switches) does the same: the daemon stores the
config with `enabled = enabled && selected` (`geq_config_for_process`), so the
hook keeps running and the streams fade out instead of cutting off mid-block.
The hook is gated only on "a config has been applied"; until the first
publish (or if the wire reads EMPTY) every render passes through untouched.

Why crossfade instead of interpolating coefficients:

* Interpolating biquad coefficients between two stable filters does not
  guarantee a stable filter in between; fast slider sweeps can ring or blow up.
  A crossfade only ever runs two filters that are each stable.
* The warm start avoids a transient from an empty history.
* The cost is two chains running for 20 ms, per stream, only during a change.

NaN/Inf recovery: an IIR filter that ever takes a NaN or Inf into its history
keeps recirculating it, so one bad sample would silence (or blast) a stream
until the daemon restarts. After each block `geq_stream_render` checks that the
history of every processed channel is finite (a few dozen `isfinite` per
block). If not, it mutes that block, resets the crossfade to identity and
clears `applied_generation`, so the current config fades back in from the next
block. The warm start also never copies a non-finite history row into the new
chain; that channel starts from silence instead.

## The status reply ("Check my setup")

The app asks the daemons what they are doing without any polling or logging:

1. The app posts `com.timbreeq.v2.status-request`.
2. Each daemon, via a `notify_register_dispatch` handler on its settings
   queue, packs a 64-bit word (loaded, active, nesting seen, how long ago it
   last rendered as a bucket, mixer and output stream counts, applied
   generation, and two plumbing bits: `tokens_ok` (the wire names are
   registered) and `listening` (the settings-changed handler is registered);
   layout in `geq_status.h`), sets it as state on
   `com.timbreeq.v2.status.<process name>` and posts that name.
3. The app reads the state. A zero word means "no reply" (daemon not loaded).

The asking side is `Shared/TMBStatusProbe`, used by the app: it zeroes both reply words (notifyd keeps a name's last state), posts the
request and waits up to 300 ms for the replies on its own serial queue. The
reply names are device-wide, so two askers would clear each other's replies:
a check holds `flock` on `/var/mobile/Library/Caches/com.timbreeq.check.lock`
(tried once, never waited for) from clearing to reading, and a second asker
reports "Another check is running" without touching the words. The app turns
the words into advice in TimbreKit (`DiagnosticsAdvice`).

The reply is registered even if the wire names could not be registered (the
daemon then stays transparent and never installs its hooks): that is the case
where a reply with `tokens_ok = 0, active = 0` is most useful.

It is event-driven: no timer, nothing runs unless a request arrives. The
render thread only does relaxed atomic stores (last-render time and a nesting
flag); counting streams happens on the settings queue. One word, so the read
is atomic.

## The CPU meter

The same request also yields CPU numbers, so the cost of Timbre can be measured
on the phone (`ps` cannot read other processes and `top` is not installed).
Each daemon counts the wall time spent in Timbre's own code only: the
`AudioUnitRender` hook from entry to just before `%orig` plus from just after
`%orig` to return (so the audio server's own work, including nested renders,
is excluded; the early return with no config is not timed), and `pull_settings`
on the settings queue. That is a `ticks` counter in mach ticks and a
`renders` count (one `gTimbreMeter` struct on its own cache line). On a request the daemon adds `getrusage(RUSAGE_SELF)`
(user + system) and sets a second word, `geq_cpu_pack` (process ms in the high
32 bits, Timbre ms in the low 32), on `com.timbreeq.v2.cpu.<process name>`,
posted before the status name. It is event-driven: nothing runs unless asked,
and the render thread pays about three timestamp reads (the hook's own entry
read is reused) and two relaxed atomic adds per render. The meter adds no locks,
syscalls or logging there. The app's "Check my setup" reads both words; two
checks give the share of one core in between (`geq_cpu_share_percent`; a
counter that went backwards means the daemon restarted). Before each request
the app zeroes both reply words, then waits for both status posts (300 ms
timeout), so a daemon that does not answer shows as "not responding" rather
than with its previous answer. Timbre's figure is wall time, an upper bound on
its CPU cost.

## Registry memory

Every stream owns a `geq_xfade` (two chains with 24 sections and 8 channels of
history each, about 9 KB). The registry has 64 slots, so about 600 KB of static
zero-fill memory per daemon, reserved in the image (no malloc on any path, no
allocation when a stream appears). The daemon does not clear it at load
(static storage is already zero, which is a valid empty registry). Pages are
not resident until first touched, but the acquire scan reads `slot_state` in
all 64 slots, and those words are spread across the array, so once audio has
played most pages become resident: budget up to ~575 KB per daemon, not tens
of KB. If memory matters, keep the slot metadata in a separate dense array
(state words together, `geq_xfade` bodies apart) so the scan touches one page
and bodies are touched only when claimed. The fixed size is what makes the
slot claim a plain CAS.
When all 64 slots are in use, extra streams pass through and slots untouched
for 10 s are recycled.

## Choosing which render calls to equalize

`AudioUnitRender` fires dozens of times per IO cycle on different units. The
policy (`geq_policy.c`) classifies each unit once (cached, re-done on
`AudioUnitInitialize` / stream-format changes):

* **Mixer output (bus 0)** → candidate ①
* **Output-type unit, bus 0** → candidate ② (final stage)
* **IO unit bus 1** → microphone: never touched
* converters/effects/anything else → skipped (per client, not the mix)

`Auto` processes ② when it has rendered in the last 1.5 s, otherwise ①, so the
same audio is never equalized twice. `Mixer`/`Output`/`All` exist for
diagnosis on firmware where Auto picks the wrong stage.

### Nested renders (chained mixers)

Two units of the *same* role can also be in series: mixer A pulls its input
by rendering mixer B, so A's output already contains B's. Equalizing both
doubles the EQ. The role policy cannot see this; the call nesting can.

* Each hooked `AudioUnitRender` builds a `geq_render_frame` on its own C stack
  **before** `%orig` (role, and whether it will equalize), and publishes it
  through a pthread key; the frame links to the enclosing render's frame.
* A render nested inside a render that equalizes is skipped in **Auto**
  (`geq_should_process_in_frame`). Mixer / Output / All stay raw, so comparing
  Auto with Mixer on a device tells by ear whether the mixers are chained.
* Why a pthread key and not `_Thread_local`: a dylib's thread-local variables
  are allocated lazily, with malloc, on first access in each thread. That
  would happen on the render thread. The built dylib imports no `_tlv_*`.
* Blind spot: a pull that bypasses the exported `AudioUnitRender` (internal
  dispatch) is invisible, and then behaviour is exactly as without nesting
  detection. With Verbose on, every detected nesting is logged once per unit
  (`renders inside unit …`), so "no such line" means none was seen.

### Observed on device: iOS 17.1.1 (iPhone 15 Pro, Dopamine)

Captured with Verbose Logging on 2026-12-12 with the v1 engine, pinned by
`test_ios17_1_1_audiomxd_layout`. The unit layout does not depend on the
engine, but it has not been re-captured with v2 yet (see the device checklist):

* **audiomxd** renders the playback mix through two `aumx/mcmx`
  (MultiChannelMixer) units on bus 0, 44.1 kHz, 32-bit float, planar stereo
  (format flags `0x29`). Both are re-described together whenever playback
  restarts.
* **No output-type unit** passes through the hooked `AudioUnitRender`, so Auto
  resolves to ① (mixers), and `Output` alone has no effect on this firmware.
* **mediaserverd** loads and receives settings but renders no units during
  playback. It stays enabled by default because iOS 15/16 still render there,
  and the tweak is injected regardless of the switch (the switch only gates
  processing), so turning it off would not reduce risk.
* Audible check (v1): a treble boost brightens playback on the built-in speaker. Bass
  Boost mostly sounds "muffled" there. That is expected: the speaker cannot
  reproduce the boosted bands below ~150 Hz, while auto preamp lowers the whole
  signal. Bass changes need headphones to judge.

**Open:** whether the two mixers run in parallel or in a chain. Nested-render
detection (above) equalizes a chain once in Auto; to find out which it is,
check the Verbose log for `renders inside` lines and compare Auto with Mixer by
ear (Mixer louder ⇒ chained).

## Realtime rules (render thread)

* no Objective-C messaging, no malloc, no locks (slot claim is a CAS)
* the only blocking-capable call is one `AudioUnitGetProperty(StreamFormat)` per
  unit, on its first render or after a format change
* per-thread state uses a pthread key (fixed TSD slot), never `_Thread_local`
* no logging except one line per newly described unit (and one if it renders
  nested), and only when Verbose is on
* each stream has its own filter state: sharing state between streams (one
  global filter) corrupts both signals
* the config is loaded only when the slot's generation differs from the
  stream's applied one, never per block; the load is the seqlock copy above,
  and a torn load keeps the current filters
* filter design happens on the render thread when a new config is applied
  (bounded math, no allocation); status counting does not
* unsupported formats (24-bit packed, big-endian, compressed) pass through

## Failure modes

| Failure | Behaviour |
|---|---|
| No settings published yet | daemon stays transparent (bit-exact) |
| notifyd unreachable | logged once, daemon keeps its current config (transparent if it never had one) |
| Header changes during a read (3 attempts) | `TORN`: daemon keeps its current config, the next `changed` retries |
| Config slot load keeps tearing | stream keeps its current filters this block, retries next block |
| Publish lock not taken in ~2 s | the publish fails (logged); the previous config stays in effect |
| A publish fails part-way | header stays WRITING: daemons read it as torn and keep the previous config until the next publish (ADR 0002) |
| Config exceeds +12 dB peak (forged or odd profile) | the daemon cap lowers the preamp, then scales boosts, then disables |
| Call route (HFP / Receiver) | publisher skips; the playback EQ is unchanged |
| Unknown sample format | stream passes through untouched |
| > 64 concurrent streams | extra streams pass through; stale slots recycled after 10 s |
| > 8 channels | channels 9+ pass through |
| Crash in the hook | the daemon is respawned by launchd and re-crashes; uninstall via Sileo. This is why the render path is kept small and tested under ASan/UBSan |

## Scaling / future work

* Authenticated channel (see the threat model) if the open notifyd channel ever
  matters.

## Threat model: the notifyd channel is unauthenticated

Any process on the device can call `notify_set_state` on the
`com.timbreeq.v2.*` names, so any installed app could change or disable the EQ.
Accepted, because (see ADR 0002):

* **Impact is bounded.** `geq_wire_unpack_*` and `geq_chain_configure` clamp
  every field (gain to +-24 dB, preamp to +-25.5 dB, Q, frequency, type, count
  to 24), and invalid filters are dropped. A forged word can only produce a
  configuration the UI could also produce. No word can cause out-of-range
  memory access; this path is covered by the clamping tests.
* **A MAC does not help here.** The daemons are sandboxed: any key they can
  read, the same class of sandboxed app can usually read too, and notifyd state
  itself is world-readable.
* **Proper fix, if this ever matters:** a SpringBoard-hosted XPC service that
  checks the caller's audit token/entitlements, with the daemons pulling the
  config from it instead of from notifyd.

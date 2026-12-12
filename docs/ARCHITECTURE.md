# GlobalEQ architecture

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
| `Shared/geq_dsp.*` | daemons | 10 RBJ peaking biquads (double precision), auto preamp, int/float kernels |
| `Shared/geq_settings.*` | everywhere | 64-bit wire format of the settings, presets |
| `Shared/geq_policy.*` | daemons | which `AudioUnitRender` calls to touch (pure logic) |
| `Shared/geq_stream.*` | daemons | lock-free per-(unit, bus) state + the render step |
| `Shared/GEQPrefsBridge.*` | Settings, SpringBoard | prefs → settings word → notifyd |
| `Tweak/Tweak.x` | daemons, SpringBoard | the only CoreAudio/Logos code: hooks + wiring |
| `Prefs/` | Settings app | UI only |

Everything under `Shared/` except the bridge is plain C with no OS dependencies
so it is unit tested on Linux in CI (`make test`).

## Data flow for a settings change

1. User moves a slider → PSListController writes `com.globaleq.prefs` via cfprefsd.
2. `GEQPrefsBridge` packs all settings into one `uint64_t` and calls
   `notify_set_state("com.globaleq.state")`, then posts `com.globaleq.state-changed`.
3. Each daemon's dispatch handler reads the word with `notify_get_state` and
   stores it in an atomic.
4. On the next render block each stream sees a new word and recomputes its
   coefficients (filter history kept → no click).

Why notifyd instead of reading the plist: the daemons are sandboxed and cannot
reliably read `/var/mobile/Library/Preferences`. notifyd is reachable from every
sandbox, and its state slot is exactly 64 bits; 10 bands × 5 bits plus flags fits.
notifyd state is lost on reboot, so SpringBoard republishes once at launch.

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

Captured with Verbose Logging on 2026-12-12, pinned by
`test_ios17_1_1_audiomxd_layout` and `test_device_settings_words_decode`:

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
* Audible check: Treble Boost brightens playback on the built-in speaker. Bass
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
* unsupported formats (24-bit packed, big-endian, compressed) pass through

## Failure modes

| Failure | Behaviour |
|---|---|
| No settings published yet | daemon stays transparent |
| notifyd unreachable | logged, daemon stays transparent |
| Unknown sample format | stream passes through untouched |
| > 64 concurrent streams | extra streams pass through; stale slots recycled after 10 s |
| > 8 channels | channels 9+ pass through |
| Crash in the hook | the daemon is respawned by launchd and re-crashes; uninstall via Sileo. This is why the render path is kept small and tested under ASan/UBSan |

## Scaling / future work

* Parametric bands and AutoEq import need more than 64 bits: move to a shared
  memory page (`shm_open` is not sandbox-friendly; an XPC service or a
  `mach_make_memory_entry` handoff via SpringBoard would be the next step).
* Per-route EQ (speaker vs. AirPods): read the current route in the daemon and
  keep one settings word per route.
* Coefficient interpolation to make fast slider sweeps fully click-free.

## Threat model: the notifyd channel is unauthenticated

Any process on the device can call `notify_set_state("com.globaleq.state")`,
so any installed app could change or disable the EQ. Accepted, because:

* **Impact is bounded.** `geq_settings_unpack` clamps every field (gains and
  preamp to ±12 dB, target to 0–3), so a forged word can only produce a
  configuration the UI could also produce. No word can cause out-of-range
  memory access; this path is covered by the clamping tests.
* **A MAC does not help here.** The daemons are sandboxed: any key they can
  read, the same class of sandboxed app can usually read too, and notifyd state
  itself is world-readable.
* **Proper fix, if this ever matters:** a SpringBoard-hosted XPC service that
  checks the caller's audit token/entitlements, with the daemons pulling the
  word from it instead of from notifyd.

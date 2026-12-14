# Timbre devices (plan 2 of 4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per-device EQ with automatic switching. Each output (speaker,
each Bluetooth device, wired, USB) gets its own profile with a Correction
layer and a Sound layer. SpringBoard republishes when the route changes,
and the Settings pane edits the profile of the output that's playing now.

**Architecture:** Pure C decides what a device is and what config a
profile produces (`geq_device`, `geq_profile`), host-tested like plan 1.
A small Objective-C store (`TMBStore`) owns the preferences schema. A
documented schema (`docs/STORE.md`) is the contract the Swift app (plan 3)
will follow. `TMBOutputs` reads the current route. `TMBPublisher`
publishes the current device's resolved profile. An event-driven route
watcher in SpringBoard calls the publisher. The daemons stay unaware of
devices; they get one new guard, a cap on total gain.

**Tech Stack:** C11 (host tests), Objective-C with ARC (Foundation and
AVFAudio's AVAudioSession), a new macOS host test target for the ObjC
store, Logos/Theos, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-12-globaleq-app-design.md` (§5.1, §5.2, §5.5, §5.7)
**Builds on:** `docs/superpowers/plans/2026-12-12-timbre-engine.md`
(branch `feat/timbre-engine`, PR #2)

**Deferred to plan 3 (the app):** saving, renaming and deleting user presets
beyond the per-device "Custom" one; importing corrections and searching
AutoEq (the store already decodes `correction`); the "Find a correction for
<name>?" notification and `offerCorrectionForNewDevices`; shrinking the
Settings pane to the basics.

## Global Constraints

- Everything in plan 1's Global Constraints still holds: rootless, arm64e
  ABI check, render-thread rules, `com.timbreeq.*` identifiers, the 24-filter
  limit and the value ranges.
- Device IDs: Bluetooth is the route's unique ID; USB is its unique ID if
  non-empty, else its name; wired is the shared ID `wired`; speaker is
  `speaker`.
- Defaults: the speaker profile is **disabled**. A new device starts
  enabled, with preset Flat (`builtin.flat`) and no correction.
- Writers: SpringBoard writes **only** `seen.<deviceId>` keys. It never
  writes `profile.*`, `presets.user` or global keys, so it can never
  overwrite an edit made in the pane or the app.
- If Correction + Sound exceed 24 filters, the publisher sends the
  correction alone and logs it. (The app will refuse such a combination
  up front, in plan 3.)
- Manual preamp mode: the correction's preamp plus the manual preamp
  (−24…+6). Auto mode: −max(0, peak of the merged curve).
- New daemon guard: the peak of the merged response plus the preamp never
  exceeds **+12 dB**. The daemon lowers the preamp to enforce this, whatever
  the publisher sent. This bounds what a forged message on the open
  channel can do.
- Event-driven only: no polling and no timers in SpringBoard. Any failure
  is logged, and nothing is published (the daemons keep the previous
  config).
- `+publishConfig:` and `+publishFromPreferences` block. Never call them on
  the main thread, and never on the publisher's own queue (deadlock).
- No migration of plan-1 global band keys. The prefs domain is reset on upgrade.
- Branch `feat/timbre-devices`, cut from `feat/timbre-engine`. The PR is
  stacked on PR #2. Commits end with the repo's Co-Authored-By line.
- Every task: `make test`, `make -C tests sanitize`, `make -C tests clean && make coverage` (≥ 80 %),
  `./scripts/lint.sh`, and (from Task 4 on) `make objc-test` all pass before its commit.

## Review Focus

1. **The same headphones over different ports.** AirPods first connect as
   BluetoothA2DP, then appear as BluetoothHFP during a call or Siri, with
   the same UID. They must keep one profile. HFP is call audio; it must
   not create a second profile or switch the playback EQ. Test:
   `test_device_hfp_shares_bluetooth_id` (Task 2).
2. **A USB DAC with no UID, then a second one with the same name.** The
   ID falls back to the name; two identical DACs share a profile, which is
   acceptable. An empty name too must not produce an empty ID. Test:
   `test_device_usb_without_uid_or_name` (Task 2).
3. **A corrupted or hand-edited preferences file** (a wrong type for a
   key, filters with strings, 40 filters): the store must skip the bad
   entries, never crash SpringBoard, and never return more than 24
   filters. Test: `testCorruptProfileIsSkippedNotFatal` (Task 4).
4. **A route-change storm** (connecting AirPods fires several
   notifications within ~100 ms): publishes must coalesce, and the final
   route must win. Test: `testPublishForCurrentOutputCoalesces` (Task 5).
5. **A forged message on the open channel asking for +24 dB × 24
   filters.** The daemon caps the result at +12 dB peak. Test:
   `test_limit_gain_caps_forged_config` (Task 1).

---

### Task 1: Daemon total-gain cap + plan-1 doc fixes

**Files:**
- Modify: `Shared/geq_publish.h/.c`, `Tweak/Tweak.x` (`pull_settings`),
  `tests/test_publish.c`, `docs/ARCHITECTURE.md` (registry residency text,
  the seqlock caveats), `Shared/TMBPublisher.h` (deadlock note),
  `docs/adr/0002-notifyd-multi-slot-wire-format.md` (consequence: the gain
  cap bounds forged configs)

**Interfaces:**
- Produces:

```c
#define GEQ_MAX_PEAK_GAIN_DB 12.0
/* Lowers c->eq.preamp_db so geq_peak_gain_db(&c->eq) + preamp_db <= max_peak_db.
 * Never raises it. Returns 1 if it changed the preamp. Not realtime (≈5k biquad
 * magnitude evaluations): call on the settings queue, never on the render thread. */
int geq_config_limit_gain(geq_config *c, double max_peak_db);
```

- [ ] **Step 1: Branch.** `feat/timbre-devices` already exists (cut from `feat/timbre-engine` with this plan committed); work on it.
- [ ] **Step 2: Write the failing tests** in `tests/test_publish.c`:

```c
test_limit_gain_leaves_safe_config        /* PK 1k +6, preamp -6 -> returns 0, preamp unchanged */
test_limit_gain_caps_forged_config        /* 24 x PK 1k +24 Q1, preamp +25.5 -> returns 1,
                                             geq_filter_set_response_db at 1 kHz (48k) <= 12.0 + 0.1 */
test_limit_gain_never_raises              /* all cuts, preamp -20 -> unchanged */
test_limit_gain_result_within_wire_range  /* preamp after cap >= -25.5 even for the extreme set
                                             (the cap clamps to the wire range; the residual is logged by the caller) */
```

- [ ] **Step 3: Run and see them fail.**
- [ ] **Step 4: Implement `geq_config_limit_gain`.** In `pull_settings`
  (Tweak.x), call it after `geq_wire_read` returns OK and before
  `geq_config_slot_store`. Log once when it changes the preamp (settings
  queue, not the render thread).
- [ ] **Step 5: Docs.**
  - ARCHITECTURE: the registry acquire scan reads `slot_state` in all 64
    slots, so most pages do become resident once audio has played. Say
    "up to ~575 KB resident", and give the dense-metadata array as the fix
    if memory matters.
  - ARCHITECTURE: a failed write posts nothing. A daemon that restarts
    while the header shows WRITING stays transparent until the next
    successful publish.
  - TMBPublisher.h: add the deadlock note (never call the blocking methods
    on the publisher's own queue).
- [ ] **Step 6: Run all checks, the local Theos build and the ABI check.**
- [ ] **Step 7: Commit**: "Cap total gain in the daemons; doc fixes from the plan-1 review".

---

### Task 2: Device identity (C)

**Files:**
- Create: `Shared/geq_device.h`, `Shared/geq_device.c`, `tests/test_device.c` (`run_device_tests`)
- Modify: `tests/check.h`, `tests/Makefile`, `tests/test_main.c`, `Makefile` (`Timbre_FILES`), `Prefs/Makefile`

**Interfaces:**
- Produces:

```c
#define GEQ_DEVICE_ID_MAX 128
typedef enum {
	GEQ_DEVICE_SPEAKER = 0, GEQ_DEVICE_BLUETOOTH = 1, GEQ_DEVICE_WIRED = 2,
	GEQ_DEVICE_USB = 3, GEQ_DEVICE_OTHER = 4,
} geq_device_kind;

/* Maps an AVAudioSession output port to a stable profile ID. `port_type` is the
 * AVAudioSessionPort string value (e.g. "Speaker", "Headphones",
 * "BluetoothA2DPOutput", "BluetoothLE", "BluetoothHFP", "USBAudio", "Receiver",
 * "AirPlay", "CarAudio", "HDMIOutput", "LineOut"). NULL strings are treated as "".
 * Writes a NUL-terminated ID (truncated to GEQ_DEVICE_ID_MAX - 1 bytes, never
 * empty) and the kind. Returns 0 only when port_type is NULL/empty. */
int geq_device_identify(const char *port_type, const char *uid, const char *name,
                        char id_out[GEQ_DEVICE_ID_MAX], geq_device_kind *kind_out);

/* 1 for ports that carry call audio only (BluetoothHFP, Receiver): the route
 * watcher ignores them, so a call never switches the playback EQ. */
int geq_device_is_call_route(const char *port_type);
```

  The ID mapping:

  | Port | ID | Kind |
  |---|---|---|
  | Speaker | `speaker` | SPEAKER |
  | Headphones, LineOut | `wired` | WIRED |
  | BluetoothA2DPOutput, BluetoothLE, BluetoothHFP | `bt.<uid>` (`bt.name.<name>` if the uid is empty) | BLUETOOTH |
  | USBAudio | `usb.<uid>`, else `usb.name.<name>`, else `usb.unknown` | USB |
  | AirPlay, CarAudio, HDMIOutput, Receiver and anything else | `other.<type>.<uid or name>` | OTHER |

- [ ] **Step 1: Write the failing tests:**

```c
test_device_speaker_and_wired        /* "Speaker"->"speaker"/SPEAKER; "Headphones" and "LineOut" -> "wired"/WIRED */
test_device_bluetooth_uses_uid       /* A2DP uid "AA:BB-tacl" -> "bt.AA:BB-tacl" */
test_device_hfp_shares_bluetooth_id  /* Review Focus 1: HFP and A2DP with the same uid -> same id; HFP is a call route */
test_device_usb_without_uid_or_name  /* Review Focus 2: uid "" name "DAC" -> "usb.name.DAC"; both "" -> "usb.unknown" */
test_device_other_ports              /* "AirPlay" uid "x" -> "other.AirPlay.x" */
test_device_truncates_long_ids       /* 300-char uid -> strlen == 127, NUL-terminated */
test_device_null_inputs              /* port NULL -> returns 0; uid/name NULL treated as "" */
```

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement.** Use `snprintf` into `id_out`; never return an empty ID.
- [ ] **Step 4: Run all checks.**
- [ ] **Step 5: Commit**: "Add device identity for output routes".

---

### Task 3: Profile resolution (C)

**Files:**
- Create: `Shared/geq_profile.h`, `Shared/geq_profile.c`, `tests/test_profile.c` (`run_profile_tests`)
- Modify: harness files as in Task 2, `Makefile`, `Prefs/Makefile`

**Interfaces:**
- Consumes: `geq_merge_layers`, `geq_compute_preamp_db`, `geq_config`, `geq_config_default` (plan 1).
- Produces:

```c
typedef struct {
	/* global */
	int enabled;               /* master switch */
	int auto_preamp;
	double manual_preamp_db;   /* -24..+6, used when !auto_preamp */
	geq_target target;
	int process_audiomxd, process_mediaserverd, verbose;
	/* device profile (already resolved by the caller, defaults applied) */
	int profile_enabled;
	const geq_filter_set *correction;   /* NULL = none; its preamp_db is the correction's preamp */
	const geq_filter_set *sound;        /* NULL = none */
} geq_profile_input;

typedef enum { GEQ_PROFILE_OK = 0, GEQ_PROFILE_SOUND_DROPPED = 1 } geq_profile_status;

/* Builds the config to publish. enabled = enabled && profile_enabled. On
 * OVER_BUDGET the sound layer is dropped (correction kept) and SOUND_DROPPED
 * returned. Preamp per Global Constraints. */
geq_profile_status geq_profile_resolve(const geq_profile_input *in, geq_config *out);
```

- [ ] **Step 1: Write the failing tests:**

```c
test_profile_disabled_device_is_disabled   /* profile_enabled 0 -> out.enabled 0 (filters may be present) */
test_profile_master_off_wins
test_profile_stacks_correction_then_sound  /* 2 + 4 non-zero -> count 6, correction first */
test_profile_over_budget_drops_sound       /* 22-filter correction + Bass Boost (4) -> SOUND_DROPPED, count 22 */
test_profile_auto_preamp_ignores_correction_preamp
test_profile_manual_preamp_adds_correction_preamp /* manual -2, correction preamp -6.5 -> -8.5 */
test_profile_copies_global_flags           /* target, daemons, verbose pass through */
test_profile_no_layers_is_flat             /* both NULL -> count 0, preamp 0 (auto) */
```

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run all checks.**
- [ ] **Step 5: Commit**: "Add profile resolution (correction + sound → config)".

---

### Task 4: Settings store (ObjC) + schema doc + macOS host tests

**Files:**
- Create: `docs/STORE.md` (the schema, which is the contract for plan 3),
  `Shared/TMBStore.h`, `Shared/TMBStore.m`, `tests/objc/TMBStoreTests.m`,
  `tests/objc/Makefile`
- Modify: top-level `Makefile` (an `objc-test` target that runs
  `make -C tests/objc run`), `.github/workflows/ci.yml` (a step in the
  macOS `build` job, before packaging: `make objc-test`), the Theos
  `Makefile` and `Prefs/Makefile` (add `TMBStore.m`)

**Schema (write it into `docs/STORE.md` verbatim, then expand each line):**
- Domain `com.timbreeq.prefs`. Global keys: `enabled` (bool, default YES),
  `autoPreamp` (bool, YES), `preamp` (number, 0, −24…+6), `target` (int
  0–3, 0), `audiomxd` and `mediaserverd` (bool, YES), `verbose` (bool, NO),
  `newDeviceDefaultPresetId` (string, `builtin.flat`).
- `profile.<deviceId>` is a dict written by the pane and app only:
  `enabled` (bool), `soundPresetId` (string or absent), `correction`
  (dict or absent: `source`, `model`, `rig` as strings, `fetchedAt` as a
  date, `preampDb` as a number, `filters` as an array of filter dicts).
- `seen.<deviceId>` is a dict written by SpringBoard only: `kind` (int, a
  geq_device_kind), `displayName` (string), `lastSeen` (date).
- `presets.user` is an array of `{id: "user.<uuid>", name, filters}`.
  Built-in IDs are `builtin.<slug>` from the `geq_presets` names, lowercase
  with spaces as `-`; Flat is `builtin.flat`.
- A filter dict is `{type: "PK"|"LSC"|"HSC"|"LP"|"HP", freq, gain, q, enabled}`.
  A disabled filter is skipped when decoded.

**Interfaces:**
- Consumes: `geq_filter_set`, `geq_presets`, `geq_filters_from_bands`, `geq_device_kind`.
- Produces:

```objc
@interface TMBProfile : NSObject            /* resolved, defaults applied */
@property (nonatomic, readonly, copy) NSString *deviceId;
@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly, copy, nullable) NSString *soundPresetId;
@property (nonatomic, readonly) BOOL hasCorrection;
@property (nonatomic, readonly) geq_filter_set correction; /* valid when hasCorrection */
@end

@interface TMBStore : NSObject
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;   /* tests inject a suite */
+ (instancetype)shared;                                         /* com.timbreeq.prefs */
- (TMBProfile *)profileForDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;
- (BOOL)soundFilters:(geq_filter_set *)out forPresetId:(nullable NSString *)presetId; /* NO for unknown id */
- (void)setProfileEnabled:(BOOL)enabled forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;
- (void)setSoundPresetId:(NSString *)presetId forDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind;
- (NSString *)saveCustomBands:(const int *)gains forDeviceId:(NSString *)deviceId; /* upserts user preset "user.custom.<deviceId>" named "Custom", returns its id */
- (BOOL)tenBandGains:(int *)gains forPresetId:(nullable NSString *)presetId; /* YES only for 10 ISO peaks (built-ins, customs) */
- (BOOL)recordSeenDeviceId:(NSString *)deviceId kind:(geq_device_kind)kind name:(NSString *)name; /* returns YES if new */
- (geq_profile_input)globalInput;                               /* global fields of geq_profile_input; layers NULL */
@end
```

  `profileForDeviceId:kind:` applies the defaults when the key is absent:
  `enabled = (kind != GEQ_DEVICE_SPEAKER)` and `soundPresetId =
  newDeviceDefaultPresetId`. Decoding is defensive: a wrong type means the
  key's default; bad filter entries are skipped; a list longer than 24 is
  truncated and logged.

- [ ] **Step 1: Write the macOS host test harness.** `tests/objc/Makefile`
  builds `TMBStoreTests.m`, `../../Shared/TMBStore.m` and the C sources it
  needs with `clang -fobjc-arc -framework Foundation`, and runs the binary.
  It reuses `tests/check.h` (CHECK macros), with a `main` that runs the
  test functions. Each test uses a fresh suite,
  `com.timbreeq.tests.<pid>`, removed afterwards
  (`removePersistentDomainForName:`).
- [ ] **Step 2: Write the failing tests:**

```objc
testSpeakerDefaultsDisabled          /* no profile key, kind SPEAKER -> enabled NO; BLUETOOTH -> YES, preset builtin.flat */
testBuiltinPresetIdsResolve          /* "builtin.bass-boost" -> 10 filters, tenBandGains equal geq_presets Bass Boost */
testUnknownPresetIdIsNo
testCustomBandsRoundTrip             /* saveCustomBands -> id user.custom.<dev>; tenBandGains returns them; set as sound preset */
testCorrectionDecodes                /* 3 filters, preampDb -6.5 -> hasCorrection, count 3, preamp_db -6.5 */
testCorruptProfileIsSkippedNotFatal  /* Review Focus 3: profile.<id> is a string; filters contain strings;
                                        40 filters -> no exception, defaults or truncated to 24 */
testDisabledFilterSkipped
testRecordSeenIsNewOnlyOnce          /* first YES, then NO; never writes profile.* (assert key absent) */
testGlobalInputDefaultsAndClamps     /* empty domain -> enabled 1, auto 1, manual 0, AUTO, both daemons; preamp 40 -> 6 */
```

- [ ] **Step 3: Run and see them fail.** `make objc-test`. Expected: build failure (TMBStore missing).
- [ ] **Step 4: Implement `TMBStore`** and write `docs/STORE.md`.
- [ ] **Step 5: Run all checks**, including `make objc-test`.
- [ ] **Step 6: Commit**: "Add the settings store and its schema; macOS host tests in CI".

---

### Task 5: Current output + publishing from profiles

**Files:**
- Create: `Shared/TMBOutputs.h`, `Shared/TMBOutputs.m`
- Modify: `Shared/TMBPublisher.h/.m` (replace the global-band build with
  profile resolution), `tests/objc/` (publisher tests with an injected io),
  the Makefiles (add `TMBOutputs.m`; link AVFAudio in Theos targets only)

**Interfaces:**
- Consumes: `geq_device_identify`, `geq_device_is_call_route` (Task 2);
  `geq_profile_resolve` (Task 3); `TMBStore` (Task 4).
- Produces:

```objc
@interface TMBOutput : NSObject
@property (nonatomic, readonly, copy) NSString *deviceId;
@property (nonatomic, readonly) geq_device_kind kind;
@property (nonatomic, readonly, copy) NSString *displayName;
@property (nonatomic, readonly) BOOL isCallRoute;
+ (nullable instancetype)outputWithPortType:(NSString *)type uid:(NSString *)uid name:(NSString *)name;
@end

@interface TMBOutputs : NSObject
/* First output port of AVAudioSession.sharedInstance.currentRoute; nil if none. */
+ (nullable TMBOutput *)currentOutput;
@end

/* TMBPublisher additions */
+ (BOOL)publishForOutput:(TMBOutput *)output;          /* blocking; resolve + publishConfig: */
+ (void)publishForCurrentOutputAsync:(nullable void (^)(BOOL ok))completion; /* coalesced like
                                                         publishFromPreferencesAsync; reads the
                                                         current output when it runs */
/* For tests: the config publishForOutput: would send, without publishing. */
+ (geq_profile_status)resolveConfig:(geq_config *)out forOutput:(TMBOutput *)output store:(TMBStore *)store;
```

  `publishFromPreferences` and `publishFromPreferencesAsync:` become thin
  wrappers over the current-output versions. A nil current output
  publishes with the speaker profile. `TMBOutputs` is the only file that
  imports AVFAudio, so `tests/objc` can test `TMBOutput` and
  `resolveConfig:` without it (keep `TMBOutputs.m` out of the host test
  build).

- [ ] **Step 1: Write the failing tests** (`tests/objc`):

```objc
testResolveSpeakerDefaultIsDisabled        /* fresh store, speaker -> config.enabled 0 */
testResolveBluetoothWithCorrectionAndSound /* correction 3 + bass-boost -> count 7, enabled 1 */
testResolveOverBudgetDropsSound            /* SOUND_DROPPED */
testOutputFromPortStrings                  /* A2DP uid "u1" -> deviceId "bt.u1", kind BLUETOOTH, !isCallRoute;
                                              HFP -> isCallRoute */
testPublishForCurrentOutputCoalesces       /* Review Focus 4: 20 async calls in a burst -> at most 2 publishes run,
                                              and the last one resolves the most recent output.
                                              Use a test hook: +setOutputProviderForTesting:(TMBOutput *(^)(void))
                                              and +setPublishHookForTesting:(BOOL (^)(const geq_config *)) */
```

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement.** The test hooks are compiled in only when
  `TMB_TESTING` is defined (the objc test Makefile defines it; Theos does
  not).
- [ ] **Step 4: Run all checks**, the local Theos build and the ABI check.
- [ ] **Step 5: Commit**: "Publish the current output's profile".

---

### Task 6: SpringBoard route watcher

**Files:**
- Create: `Tweak/TMBRouteWatcher.h`, `Tweak/TMBRouteWatcher.m`
- Modify: `Tweak/Tweak.x` (the SpringBoard branch starts the watcher instead of the one-shot publish), `Makefile`

**Interfaces:**
- Consumes: `TMBOutputs`, `TMBStore recordSeenDeviceId:kind:name:`, `TMBPublisher publishForCurrentOutputAsync:`.
- Produces: `+[TMBRouteWatcher start]` (idempotent). It observes
  `AVAudioSessionRouteChangeNotification` and
  `AVAudioSessionMediaServicesWereResetNotification` (to re-publish after an
  audio-server restart) on a private serial queue. On each event: read the
  current output; if it's nil or a call route, do nothing. Otherwise
  record seen (logging "new device <name>" when new) and call
  `publishForCurrentOutputAsync:`. At `start`, run the same handler once
  (the boot publish).

- [ ] **Step 1: Implement** (thin glue; its logic is tested through Tasks 2–5).
  The handler never runs on the main queue, and every failure is logged
  without being rethrown.
- [ ] **Step 2: Build locally**, then run the ABI check. Check with `nm`
  that `Timbre.dylib` references `AVAudioSessionRouteChangeNotification`.
- [ ] **Step 3: Commit**: "SpringBoard: republish when the audio route changes".

---

### Task 7: Settings pane edits the current output's profile

**Files:**
- Modify: `Prefs/GEQRootListController.m`, `scripts/gen_root_plist.py` +
  `Prefs/Resources/Root.plist`, `Prefs/Makefile` (link AVFAudio)

**Behaviour:**
- A top group "Now playing through: <displayName>" (a static text cell
  with id `currentOutput`) and a switch "EQ on this output" bound to the
  current profile's `enabled` (custom get/set, not a plist key).
- The band sliders show `tenBandGains:` of the current profile's sound
  preset (0 if it isn't a 10-band preset). Moving one calls
  `saveCustomBands:forDeviceId:` and `setSoundPresetId:` with the custom
  ID, then `publishForCurrentOutputAsync:`.
- "Choose Preset…" sets `soundPresetId` to the chosen `builtin.<slug>` for
  the current device and reloads the sliders.
- Master, auto preamp, preamp, target, daemons and verbose stay global, as today.
- On `viewWillAppear`, and on route change while the pane is visible
  (observe the same notification), re-read the current output and reload
  the specifiers.

- [ ] **Step 1: Generator and plist.** Remove the `band<i>` plist keys
  (sliders become custom-bound: give them `id`s `band0`…`band9` and no
  `key`/`defaults`). Add the current-output group and the "EQ on this
  output" switch with id `profileEnabled`. Regenerate the plist.
- [ ] **Step 2: Controller.** Override
  `readPreferenceValue:`/`setPreferenceValue:specifier:` for the ids
  `band*` and `profileEnabled`. Everything else goes through `super`.
- [ ] **Step 3: Build locally.** The prefs bundle can't link locally:
  check that it compiles with `-fsyntax-only` against the SDK, using a
  stub header for the PSListController/PSSpecifier methods used. CI does
  the real link.
- [ ] **Step 4: Commit**: "Pane: edit the profile of the output that's playing".

---

### Task 8: Docs, device checks, PR (controller + owner)

**Files:** `docs/ARCHITECTURE.md` (route watcher, store, profiles, the
gain cap), `README.md` (one line: per-device EQ, speaker off by default),
`.claude/dev-docs/2026-12-12-globaleq-device-verification.md` (a new
section)

- [ ] **Step 1: Docs** (implementer).
- [ ] **Step 2: Push and draft PR** against `feat/timbre-engine`, with the
  owner's OK. Wait for CI and download `Timbre-rootless`.
- [ ] **Step 3: Device checks (owner).**
  1. Speaker after install: no EQ until "EQ on this output" is on.
  2. AirPods connected: the pane shows them. Set Bass Boost, then
     disconnect: the speaker sound is unaffected.
  3. Reconnect the AirPods: Bass Boost comes back without opening Settings.
  4. Wired or USB: gets its own profile.
  5. A phone call on AirPods: the EQ doesn't switch or glitch, and music
     after the call still has the AirPods profile.
  6. Reboot with the AirPods connected: their profile is applied.
  7. Console: one publish per route change ("new device …" once per
     device). No publishes while idle (battery).
  8. Plan-1 leftovers: checks 4 (nesting log), 6 (CPU), 8 (status), 9
     (Spatial Audio), 11 (daemon toggle).
- [ ] **Step 4: Record the results.** Push, and mark the PR ready.

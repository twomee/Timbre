# Timbre engine (plan 1 of 4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rename the tweak to Timbre and replace the 10-band engine with the
24-filter parametric engine, the v2 notifyd wire format, click-free crossfades
and the status reply. The existing Settings pane drives it, so it can be
verified on the phone before any app exists.

**Architecture:** Pure C in `Shared/` holds all logic and is unit-tested on the
host. New modules, each with one job: filter designs (`geq_dsp`), a filter chain
(`geq_chain`), a crossfade between two chains (`geq_xfade`), the wire format
and its seqlock protocol (`geq_wire`), the publisher's math (`geq_publish`), the
daemon's config hand-off (`geq_config_slot`) and the status word
(`geq_status`). The new modules are built next to the v1 code (Tasks 2–6). The
daemon switches in Task 7 and the publishers in Task 8. Each of those tasks
deletes the v1 code it replaces, so every commit builds.

**Tech Stack:** C11 (host tests with cc, ASan/UBSan, gcov), Logos/Theos,
Objective-C (publisher, Settings pane), notifyd, macOS GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-12-globaleq-app-design.md`

**The four plans:** (1) this engine; (2) devices: the settings store model
(profiles, layers, presets), the SpringBoard route watcher, and publishing
from profiles; (3) the SwiftUI app and AutoEq client; (4) the open-source
release. Each one ships working software. Plans 2–4 are written once the plan
before them is done, because they build on its real interfaces.

## Global Constraints

- Rootless only (`THEOS_PACKAGE_SCHEME=rootless`), iOS 15–17, arm64 + arm64e.
  Every Mach-O in the package passes `scripts/check_arm64e_abi.py`
  (`ptrauth-abi=yes`); release builds use Apple clang on macOS.
- Code reached from the render thread uses no malloc, no locks, no
  Objective-C, no IPC, no logging (except one-time verbose diagnostics), and no
  `_Thread_local` (use the pthread key).
- Identifiers: package `com.timbreeq.tweak`, prefs domain `com.timbreeq.prefs`,
  notifyd names `com.timbreeq.v2.hdr`, `com.timbreeq.v2.f00` … `com.timbreeq.v2.f23`,
  `com.timbreeq.v2.changed`, `com.timbreeq.v2.status-request`,
  `com.timbreeq.v2.status.<daemon>`; os_log subsystem `com.timbreeq`.
- Package Name "Timbre EQ". The version stays below 1.0.0 until the release
  plan (`1.0.0~engine1`).
- Limits: at most 24 filters; gain −24.0…+24.0 dB in 0.1 dB steps; frequency
  20 Hz–20 kHz (log); Q 0.1–10 (log); wire preamp −25.5…+25.5 dB in 0.1 dB;
  manual preamp −24…+6 dB; seqlock retries max 3; crossfade ≈ 20 ms.
- Filters above 0.45 × sample rate are skipped. No filters and 0 dB preamp is
  a bit-exact bypass.
- Peak filters with |gain| < 0.05 dB are dropped before the 24-filter budget
  is counted.
- No v1 settings migration. The C prefix `geq_` and the `Shared/geq_*` file
  names stay (they're internal; renaming them is churn with no user value).
- Every task: `make test`, `make -C tests sanitize`, `make coverage`
  (≥ 80 % of `Shared/`), and `./scripts/lint.sh` pass before its commit.
- Work happens on branch `feat/timbre-engine`, cut from `feat/v2-design`.
  Commit messages end with the attribution line in the repo's convention.

## Review Focus

1. **Sample rate changes during a crossfade** (switching from the speaker at
   48 kHz to AirPods at 44.1 kHz while dragging): the stream re-describes
   mid-fade and must produce finite output with no leftover fade state.
   Test: `test_xfade_reset_mid_fade_is_clean` (Task 4).
2. **Two publishers at once** (SpringBoard publishes on a route change while
   the pane is mid-drag): the publish lock must serialize them, or the daemon
   reads one writer's header with the other writer's filters. Test:
   `test_publish_lock_is_exclusive` (Task 6).
3. **Hostile or extreme settings from the open channel** (24 filters at
   +24 dB, Q 10, 20 Hz, at 8 kHz or 44.1 kHz): output must stay finite, and
   s16 saturates. Test: `test_chain_extreme_set_stays_finite` (Task 3).
4. **The daemon starts before anything was published** (fresh boot, empty
   notifyd): audio must pass bit-exact. Test:
   `test_render_without_published_config_is_bit_exact` (Task 7).
5. **Stale filter slots:** a 24-filter publish followed by a 5-filter publish
   leaves f05…f23 holding old words. Only `count` filters may be used. Test:
   `test_wire_ignores_slots_beyond_count` (Task 5).

---

### Task 1: Rename GlobalEQ → Timbre

**Files:**
- Rename: `GlobalEQ.plist` → `Timbre.plist`;
  `layout/Library/PreferenceLoader/Preferences/GlobalEQ.plist` → `.../Timbre.plist`
- Modify: `Makefile`, `Prefs/Makefile`, `control`, `Shared/geq_settings.h`
  (the three `#define`s for names), `Shared/GEQPrefsBridge.m` (log subsystem),
  `Tweak/Tweak.x` (log subsystem, header comment, "loaded" line),
  `Prefs/GEQRootListController.m` (alert title), `scripts/gen_root_plist.py`
  plus the regenerated `Prefs/Resources/Root.plist`, `Prefs/Resources/Info.plist`,
  `.github/workflows/ci.yml` (ABI paths, artifact name `Timbre-rootless`),
  `README.md` (title and install name only; the user README comes in plan 4)

**Interfaces:**
- Produces: `TWEAK_NAME = Timbre`, `BUNDLE_NAME = TimbrePrefs`; the dylib
  `.theos/_/var/jb/Library/MobileSubstrate/DynamicLibraries/Timbre.dylib`;
  the bundle `.theos/_/var/jb/Library/PreferenceBundles/TimbrePrefs.bundle/TimbrePrefs`.

- [ ] **Step 1: Create the branch**

```bash
git switch feat/v2-design && git switch -c feat/timbre-engine
```

- [ ] **Step 2: Rename the identifiers.** Use `git mv` for the two plists.
  `control` becomes:

```
Package: com.timbreeq.tweak
Name: Timbre EQ
Version: 1.0.0~engine1
Architecture: iphoneos-arm64
Description: System-wide parametric equalizer. Hooks the audio server (audiomxd / mediaserverd), so every app is affected. Configure in Settings > Timbre.
Depends: ellekit | mobilesubstrate, preferenceloader, firmware (>= 15.0)
Conflicts: com.globaleq.tweak
Replaces: com.globaleq.tweak
Maintainer: Timbre
Author: Timbre
Section: Tweaks
```

  `GEQ_PREFS_DOMAIN` becomes `"com.timbreeq.prefs"`. The v1 names
  `GEQ_NOTIFY_STATE` / `GEQ_NOTIFY_CHANGED` become `"com.timbreeq.state"` /
  `"com.timbreeq.state-changed"` (they're deleted in Task 8). The pane title,
  the PreferenceLoader `label` and `bundle` keys, and the generated Root.plist
  title all become "Timbre".

- [ ] **Step 3: Check that no old name is left**

Run: `git grep -n -i "globaleq" -- . ':!docs' ':!.claude'`
Expected: matches only in `control` (`Conflicts`/`Replaces` lines).

- [ ] **Step 4: Run the checks.** `make test && make -C tests sanitize && ./scripts/lint.sh` all pass, unchanged.

- [ ] **Step 5: Build the package locally (macOS).** On this Mac the Theos
  16.5 SDK is missing, so build the tweak with the installed SDK:
  `make clean && make TARGET=iphone:clang:27.2:15.0 SYSROOT=$(xcrun --sdk iphoneos --show-sdk-path)`.
  Expected: `Timbre.dylib` builds. The prefs bundle may fail with "framework
  'Preferences' not found", which is a known local limit; CI builds it with
  the 16.5 SDK.
  Then run `python3 scripts/check_arm64e_abi.py .theos/obj/arm64e/Timbre.dylib`
  (or the staged path). Expected: `ptrauth-abi=yes`.

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "Rename GlobalEQ to Timbre (identifiers, package, CI paths)"
```

---

### Task 2: Test harness split + all five filter designs

**Files:**
- Create: `tests/check.h` (the CHECK/CHECK_NEAR/RUN macros, `extern int g_failures, g_checks;`, `double to_db(double)`)
- Create: `tests/test_filters.c` (`void run_filter_tests(void);`)
- Modify: `tests/test_main.c` (includes `check.h`, defines the counters, calls `run_filter_tests()`), `tests/Makefile` (`TESTS := test_main.c test_filters.c`; later tasks append their file here)
- Modify: `Shared/geq_dsp.h`, `Shared/geq_dsp.c`

**Interfaces:**
- Produces (in `geq_dsp.h`):

```c
#define GEQ_MAX_FILTERS 24
typedef enum {
	GEQ_FILTER_PEAK = 0,
	GEQ_FILTER_LOW_SHELF = 1,
	GEQ_FILTER_HIGH_SHELF = 2,
	GEQ_FILTER_LOW_PASS = 3,
	GEQ_FILTER_HIGH_PASS = 4,
} geq_filter_type;
#define GEQ_FILTER_TYPE_COUNT 5

typedef struct {
	geq_filter_type type;
	double freq_hz;
	double gain_db; /* ignored by LOW_PASS / HIGH_PASS */
	double q;
} geq_filter;

typedef struct {
	int count;                            /* 0..GEQ_MAX_FILTERS */
	geq_filter filters[GEQ_MAX_FILTERS];
	double preamp_db;                     /* applied as one linear gain */
} geq_filter_set;

/* RBJ cookbook designs (Q form for the shelves, as AutoEq uses). */
void geq_design_filter(geq_biquad_coefs *c, double fs, const geq_filter *f);

/* dB response of the whole set (filters + preamp) at f, for sample rate fs.
 * Filters at or above GEQ_NYQUIST_GUARD * fs are skipped, as in the chain. */
double geq_filter_set_response_db(const geq_filter_set *set, double fs, double f);
```

  Move `#define GEQ_NYQUIST_GUARD 0.45` from `geq_dsp.c` into the header.
  `geq_design_peaking` stays and becomes the PEAK case.

- [ ] **Step 1: Extract the harness.** Move the macros and `to_db` into
  `tests/check.h`, and the counter definitions into `test_main.c`. Run
  `make test`. Expected: the same number of checks, 0 failures.

- [ ] **Step 2: Write the failing tests** in `tests/test_filters.c`. All use
  fs = 48000 and `geq_biquad_magnitude` on the designed coefficients:

```c
static double mag_db(geq_filter_type t, double f0, double gain, double q, double f)
{
	geq_biquad_coefs c;
	const geq_filter flt = {t, f0, gain, q};
	geq_design_filter(&c, 48000.0, &flt);
	return to_db(geq_biquad_magnitude(&c, 48000.0, f));
}

static void test_filter_peak_matches_legacy_design(void)
{   /* PEAK must be bit-identical to geq_design_peaking (presets sound as before) */
	geq_biquad_coefs a, b;
	const geq_filter f = {GEQ_FILTER_PEAK, 1000.0, 6.0, 1.41};
	geq_design_filter(&a, 48000.0, &f);
	geq_design_peaking(&b, 48000.0, 1000.0, 1.41, 6.0);
	CHECK(memcmp(&a, &b, sizeof a) == 0);
}
static void test_filter_low_shelf_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_SHELF, 105, -2.5, 0.70, 10), -2.5, 0.1);
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_SHELF, 105, -2.5, 0.70, 105), -1.25, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_SHELF, 105, -2.5, 0.70, 10000), 0.0, 0.05);
}
static void test_filter_high_shelf_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_SHELF, 8000, 4.0, 0.70, 20), 0.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_SHELF, 8000, 4.0, 0.70, 8000), 2.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_SHELF, 8000, 4.0, 0.70, 20000), 4.0, 0.3);
}
static void test_filter_low_pass_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_PASS, 1000, 0, 0.7071, 20), 0.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_PASS, 1000, 0, 0.7071, 1000), -3.01, 0.05);
	CHECK(mag_db(GEQ_FILTER_LOW_PASS, 1000, 0, 0.7071, 10000) < -38.0);
}
static void test_filter_high_pass_shape(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_PASS, 100, 0, 0.7071, 20000), 0.0, 0.05);
	CHECK_NEAR(mag_db(GEQ_FILTER_HIGH_PASS, 100, 0, 0.7071, 100), -3.01, 0.05);
	CHECK(mag_db(GEQ_FILTER_HIGH_PASS, 100, 0, 0.7071, 10) < -38.0);
}
static void test_filter_pass_ignores_gain(void)
{
	CHECK_NEAR(mag_db(GEQ_FILTER_LOW_PASS, 1000, 12.0, 0.7071, 100),
	           mag_db(GEQ_FILTER_LOW_PASS, 1000, 0.0, 0.7071, 100), 1e-12);
}
static void test_set_response_sums_filters_and_preamp(void)
{
	geq_filter_set s = {0};
	s.count = 2;
	s.filters[0] = (geq_filter){GEQ_FILTER_PEAK, 1000, 6.0, 1.0};
	s.filters[1] = (geq_filter){GEQ_FILTER_PEAK, 1000, 3.0, 1.0};
	s.preamp_db = -4.0;
	CHECK_NEAR(geq_filter_set_response_db(&s, 48000, 1000), 5.0, 0.01);
}
static void test_set_response_skips_filters_above_guard(void)
{
	geq_filter_set s = {0};
	s.count = 1;
	s.filters[0] = (geq_filter){GEQ_FILTER_PEAK, 20000, 12.0, 1.0};
	CHECK_NEAR(geq_filter_set_response_db(&s, 32000, 1000), 0.0, 1e-9); /* 20k > 0.45*32k */
}
```

- [ ] **Step 3: Run and see them fail.** `make test`. Expected: compile errors
  (`geq_design_filter`, `geq_filter_set_response_db` undefined).

- [ ] **Step 4: Implement `geq_design_filter` and `geq_filter_set_response_db`
  in `Shared/geq_dsp.c`.** Use the RBJ cookbook formulas with `alpha = sin(w0)/(2Q)`,
  and `2*sqrt(A)*alpha` in the shelves. `geq_filter_set_response_db` sums
  `to_db(|H|)` per non-skipped filter plus `preamp_db`.

- [ ] **Step 5: Run.** `make test && make -C tests sanitize`. Expected: all pass.

- [ ] **Step 6: Commit** `tests/check.h tests/test_*.c tests/Makefile Shared/geq_dsp.*`
  with the message "Add shelf and pass filter designs; split the test harness".

---

### Task 3: Filter chain (up to 24 sections)

**Files:**
- Create: `Shared/geq_chain.h`, `Shared/geq_chain.c`, `tests/test_chain.c` (`run_chain_tests`)
- Modify: `tests/Makefile` (append `../Shared/geq_chain.c` to `SRC`, `test_chain.c` to `TESTS`), `Makefile` (`Timbre_FILES`)

**Interfaces:**
- Consumes: `geq_filter_set`, `geq_design_filter`, `GEQ_NYQUIST_GUARD`, `geq_biquad_coefs/state`, `GEQ_MAX_CHANNELS` (Task 2 and existing).
- Produces:

```c
typedef struct {
	geq_biquad_coefs coefs[GEQ_MAX_FILTERS];
	geq_biquad_state state[GEQ_MAX_CHANNELS][GEQ_MAX_FILTERS];
	int sections;        /* filters actually run, after the guard / 0 dB skip */
	double output_gain;  /* linear preamp */
	double sample_rate;
	int active;          /* 0: identity, tick returns x unchanged */
} geq_chain;

void geq_chain_reset(geq_chain *c);                       /* history to 0, inactive */
void geq_chain_configure(geq_chain *c, const geq_filter_set *set, double sample_rate);
/* One sample through channel `ch`. static inline in the header: the crossfade
 * calls it per sample. Returns x unchanged when !active or ch >= GEQ_MAX_CHANNELS. */
static inline double geq_chain_tick(geq_chain *c, double x, uint32_t ch);
double geq_chain_response_db(const geq_chain *c, double f);
```

  `geq_chain_configure` clamps every field to the Global Constraints ranges,
  skips peaks and shelves with |gain| < 0.05 dB and filters at or above the
  guard, and keeps history for sections whose index survives. It sets
  `active = sections > 0 || preamp != 0 dB` (compare in linear: `output_gain != 1.0`).

- [ ] **Step 1: Write the failing tests** (a helper
  `measure_chain_gain_db(geq_chain*, freq, fs)` in `test_chain.c`, modelled on
  `measure_gain_db`, running `geq_chain_tick` over 48000 samples):

```c
test_chain_empty_set_is_inactive        /* count 0, preamp 0 -> active == 0, tick(x) == x exactly */
test_chain_preamp_only_is_active        /* preamp -6 -> active, gain at 1 kHz -6.0 +-0.01 */
test_chain_measured_peak_gain           /* PK 1000 Hz +6 Q1 at 48k -> 6.0 +-0.1 */
test_chain_matches_set_response         /* 8 mixed filters: measured at 100/1k/5k == geq_filter_set_response_db +-0.15 */
test_chain_skips_filters_above_guard_at_16k  /* PK 10 kHz +12 at fs 16000 -> sections == 0 */
test_chain_drops_zero_gain_peaks        /* 10 peaks, 6 at 0.0 dB -> sections == 4 */
test_chain_clamps_out_of_range_fields   /* gain 40 -> treated as 24 (|response| at f0 within 24.0+-0.1); q 0 -> 0.1; freq 5 Hz -> 20 Hz */
test_chain_extreme_set_stays_finite     /* Review Focus 3: 24 x PK 20 Hz +24 dB Q10, fs 8000 and 44100,
                                           1 s of full-scale white noise (fixed seed): every output isfinite();
                                           same set through an s16 path saturates to INT16_MIN/MAX, no wrap */
test_chain_reconfigure_keeps_history    /* configure, run 1000 samples, reconfigure with gain +0.1 dB:
                                           no sample jump > 0.05 on a 0.5-amplitude 1 kHz sine */
test_chain_channel_out_of_range_is_identity
```

  The s16 case in `test_chain_extreme_set_stays_finite` uses a local helper
  that converts with the same saturation as `geq_dsp.c` (`sat_s16`; expose it
  as `static inline int16_t geq_sat_s16(double)` in `geq_chain.h`, and the
  same for `geq_sat_s32`).

- [ ] **Step 2: Run and see them fail.** `make test`. Expected: compile error (`geq_chain.h` missing).
- [ ] **Step 3: Implement `Shared/geq_chain.c`.** TDF-II per section, as `GEQ_PROCESS_BODY` does today.
- [ ] **Step 4: Run.** All four checks (test, sanitize, coverage, lint) pass.
- [ ] **Step 5: Commit**: "Add the 24-section filter chain".

---

### Task 4: Crossfade between two chains

**Files:**
- Create: `Shared/geq_xfade.h`, `Shared/geq_xfade.c`, `tests/test_xfade.c` (`run_xfade_tests`)
- Modify: `tests/Makefile`, `Makefile`

**Interfaces:**
- Consumes: `geq_chain` (Task 3).
- Produces:

```c
#define GEQ_XFADE_MS 20.0
typedef struct {
	geq_chain chains[2];
	int current;             /* index of the chain being faded FROM (or the only one) */
	uint32_t fade_pos;       /* frames into the fade; == fade_len when idle */
	uint32_t fade_len;
	int pending;             /* a set arrived during a fade */
	geq_filter_set pending_set;
	double sample_rate;
} geq_xfade;

void geq_xfade_reset(geq_xfade *x, double sample_rate);   /* identity, no fade, no pending */
void geq_xfade_set(geq_xfade *x, const geq_filter_set *set); /* starts a fade, or queues it (latest wins) */
int  geq_xfade_needs_processing(const geq_xfade *x);      /* 0: bypass bit-exact */
/* Process one channel of a block starting at fade_pos; does NOT advance. */
void geq_xfade_process_f32(geq_xfade *x, float *data, uint32_t frames, uint32_t stride, uint32_t ch);
void geq_xfade_process_s16(geq_xfade *x, int16_t *data, uint32_t frames, uint32_t stride, uint32_t ch);
void geq_xfade_process_s32(geq_xfade *x, int32_t *data, uint32_t frames, uint32_t stride, uint32_t ch);
/* Once per block after all channels: moves fade_pos, finishes the fade
 * (current flips), then starts the pending set if any. */
void geq_xfade_advance(geq_xfade *x, uint32_t frames);
```

  Approach: during a fade, each sample runs through both chains and mixes
  `y = (1-g)*old + g*new` with a linear `g` (equal-gain). The new chain gets
  the old chain's per-section history for indices that exist in both (warm
  start), so small edits (dragging) barely change the waveform. The fade length
  is `lround(GEQ_XFADE_MS * sample_rate / 1000)`, and at least 1.

- [ ] **Step 1: Write the failing tests.** The signal is a 0.5-amplitude 1 kHz
  sine at 48 kHz, processed in 256-frame blocks (process, then advance).
  `max_step` is the largest |y[n] − y[n−1]|:

```c
test_xfade_idle_identity_is_bit_exact        /* after reset: needs_processing == 0 */
test_xfade_switch_is_continuous              /* Flat -> Bass Boost peaks -> Flat: max_step during each fade
                                                <= 1.25 * max(max_step of the steady state before, after) */
test_xfade_reaches_new_response              /* after fade_len + 4800 frames the measured 1 kHz gain equals
                                                geq_filter_set_response_db(new) +-0.1 */
test_xfade_set_during_fade_is_queued         /* set A, 100 frames, set B, set C: after two fade lengths the
                                                response equals C's; B never becomes current */
test_xfade_disable_fades_to_identity         /* set active -> set empty: after the fade needs_processing == 0
                                                and the output equals the input bit-exactly */
test_xfade_reset_mid_fade_is_clean           /* Review Focus 1: set, 100 frames, reset(44100): pending == 0,
                                                fade idle, needs_processing == 0; a new set then fades with
                                                fade_len == lround(0.02*44100) and finite output */
test_xfade_channels_share_fade_position      /* stereo planar, identical input on both channels: outputs identical */
```

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement `Shared/geq_xfade.c`.**
- [ ] **Step 4: Run.** All four checks pass.
- [ ] **Step 5: Commit**: "Add click-free crossfade between filter chains".

---

### Task 5: Wire format v2 and the seqlock protocol

**Files:**
- Create: `Shared/geq_wire.h`, `Shared/geq_wire.c`, `tests/test_wire.c` (`run_wire_tests`)
- Modify: `tests/Makefile`, `Makefile`

**Interfaces:**
- Consumes: `geq_filter`, `geq_filter_set` (Task 2); `geq_target` (`geq_settings.h`).
- Produces:

```c
#define GEQ_WIRE_VERSION     2
#define GEQ_WIRE_MAX_RETRIES 3
#define GEQ_WIRE_SLOT_HDR    (-1)              /* filter slots are 0..23 */
#define GEQ_NOTIFY_V2_HDR     "com.timbreeq.v2.hdr"
#define GEQ_NOTIFY_V2_CHANGED "com.timbreeq.v2.changed"
/* "com.timbreeq.v2.f%02d"; out must hold 32 bytes. Returns 0 for slot outside 0..23. */
int geq_wire_filter_name(int slot, char out[32]);

typedef struct {
	geq_filter_set eq;   /* preamp_db is the final preamp */
	int enabled;
	geq_target target;
	int process_audiomxd;
	int process_mediaserverd;
	int verbose;
} geq_config;

void geq_config_default(geq_config *c);   /* enabled, 0 filters, 0 dB, AUTO, both daemons, verbose 0 */

uint64_t geq_wire_pack_filter(const geq_filter *f);          /* bit 63 = valid */
int      geq_wire_unpack_filter(uint64_t word, geq_filter *f); /* 0: invalid word or type >= 5 */
uint64_t geq_wire_pack_header(const geq_config *c, uint16_t generation);
/* Fills everything except eq.filters; returns 0 without valid bit or version != 2. */
int      geq_wire_unpack_header(uint64_t word, geq_config *c, uint16_t *generation);

typedef struct {
	void *ctx;
	int (*get)(void *ctx, int slot, uint64_t *word);  /* 0 on failure */
	int (*set)(void *ctx, int slot, uint64_t word);   /* 0 on failure */
} geq_wire_io;

typedef enum { GEQ_WIRE_OK = 0, GEQ_WIRE_EMPTY, GEQ_WIRE_TORN, GEQ_WIRE_IO_ERROR } geq_wire_status;

/* hdr -> filters[0..count) -> hdr; retries while the generation moved. On
 * anything but OK, *out and *generation are untouched. */
geq_wire_status geq_wire_read(const geq_wire_io *io, geq_config *out, uint16_t *generation);
/* filters[0..count) first, header last. */
geq_wire_status geq_wire_write(const geq_wire_io *io, const geq_config *c, uint16_t generation);
```

  Field widths are as the spec gives them. Bit positions are the
  implementer's choice, documented in the header comment. Codes:
  `freq = 20 * 1000^(code/4095)`, `gain = (code − 240) / 10`,
  `q = 0.1 * 100^(code/1023)`, `preamp = (code − 255) / 10`. Unpacking clamps
  gain codes above 480 to +24.0, preamp codes above 510 to +25.5, and counts
  above 24 to 24. Invalid filter words within `count` are dropped, and the
  list is compacted.

- [ ] **Step 1: Write the failing tests.** The fake io is an array
  `uint64_t slots[25]` plus a hook that can change the header between the
  reader's two header reads:

```c
test_wire_filter_roundtrip_precision   /* every type; freq 20, 105, 1000, 19999 -> rel err < 0.1 %;
                                          gain -24.0, -2.5, 0.1, 24.0 exact to 0.05; q 0.1, 0.7, 1.41, 10 -> rel err < 0.25 % */
test_wire_filter_invalid_words         /* 0 -> invalid; type code 5..7 -> invalid */
test_wire_header_roundtrip             /* all flags, every target, count 0 and 24, generation 0 and 65535,
                                          preamp -25.5 / 0 / +25.5 */
test_wire_header_clamps                /* raw gain/preamp/count codes past range clamp as specified */
test_wire_header_rejects_other_version /* version 1 or 3 -> 0 */
test_wire_write_order                  /* recording io: 24 filter sets then exactly one header set, last */
test_wire_read_roundtrip               /* write then read: equal config, generation */
test_wire_read_retries_torn_once       /* hook bumps generation once -> OK with the newer data */
test_wire_read_gives_up_after_retries  /* hook bumps every time -> TORN, *out unchanged */
test_wire_read_empty                   /* all zeros -> EMPTY */
test_wire_ignores_slots_beyond_count   /* Review Focus 5: write 24 filters, then 5 -> read gives count 5,
                                          and the filters equal the 5 written */
test_wire_io_error                     /* get returns 0 -> IO_ERROR, *out unchanged */
test_wire_filter_names                 /* slot 0 -> "com.timbreeq.v2.f00", 23 -> "...f23", 24 -> returns 0 */
```

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement `Shared/geq_wire.c`.**
- [ ] **Step 4: Run.** All four checks pass.
- [ ] **Step 5: Commit**: "Add the v2 wire format with seqlock reads".

---

### Task 6: Publisher math (merge, preamp, presets → filters, publish lock)

**Files:**
- Create: `Shared/geq_publish.h`, `Shared/geq_publish.c`, `tests/test_publish.c` (`run_publish_tests`)
- Modify: `tests/Makefile`, `Makefile`, `Prefs/Makefile` (the pane links it in Task 8)

**Interfaces:**
- Consumes: `geq_filter_set`, `geq_filter_set_response_db` (Task 2), `geq_presets`, `geq_band_freqs`, `GEQ_BAND_Q`.
- Produces:

```c
typedef enum { GEQ_MERGE_OK = 0, GEQ_MERGE_OVER_BUDGET = 1 } geq_merge_status;

/* correction's filters, then sound's; peaks/shelves with |gain| < 0.05 dropped;
 * out->preamp_db = 0. Either input may be NULL. On OVER_BUDGET, out holds the
 * correction alone (the correction is never cut). */
geq_merge_status geq_merge_layers(const geq_filter_set *correction,
                                  const geq_filter_set *sound, geq_filter_set *out);

/* Max of the response (filters only) on 192 log points 20 Hz–20 kHz at 48 kHz. */
double geq_peak_gain_db(const geq_filter_set *set);

/* auto: -max(0, peak(merged)) — this already covers the correction's own
 * boosts, so the correction's preamp is NOT added again.
 * manual: correction_preamp_db + clamp(manual_db, -24, +6).
 * Result clamped to -25.5..+25.5. */
double geq_compute_preamp_db(const geq_filter_set *merged, int auto_preamp,
                             double manual_db, double correction_preamp_db);

/* 10 ISO peaks at GEQ_BAND_Q with the given gains (zeros kept; merge drops them). */
void geq_filters_from_bands(const int gains_db[GEQ_NUM_BANDS], geq_filter_set *out);

/* Cross-process publish lock (flock on `path`, O_CREAT, mode 0644). Returns an
 * fd >= 0 when held, -1 if it could not be taken within ~200 ms (callers log and
 * publish anyway: a rare torn mix beats a missed route change). */
int  geq_publish_lock(const char *path);
void geq_publish_unlock(int fd);
#define GEQ_PUBLISH_LOCK_PATH "/var/mobile/Library/Caches/com.timbreeq.publish.lock"
```

  **This deviates from the spec on purpose (§5.3):** the spec adds the
  correction's own preamp on top of the auto preamp, which counts the
  correction's boosts twice (AutoEq's preamp is already its own peak). The
  design doc gets the same one-line fix in this task.

- [ ] **Step 1: Write the failing tests:**

```c
test_merge_concatenates_correction_then_sound
test_merge_drops_zero_gain_peaks          /* Bass Boost preset (via geq_filters_from_bands) costs 4 filters */
test_merge_over_budget_keeps_correction   /* 20-filter correction + 10 non-zero bands -> OVER_BUDGET, out == correction */
test_merge_keeps_pass_filters_regardless_of_gain  /* LP with gain 0 is not dropped */
test_merge_null_inputs                    /* (NULL, NULL) -> count 0, OK */
test_peak_gain_of_single_boost            /* PK 1 kHz +6 Q1 -> 6.0 +-0.1 */
test_auto_preamp_never_boosts             /* all cuts -> preamp 0.0 */
test_auto_preamp_ignores_correction_preamp /* correction peak +3 with preamp -3.5: result == -peak(merged) */
test_manual_preamp_clamped_and_added      /* manual +10 -> +6 + correction -2 = 4.0; manual -30 -> -24 */
test_filters_from_bands_matches_legacy_eq /* every built-in preset: geq_filter_set_response_db at the 10
                                             band centres equals the v1 geq_eq magnitude +-0.01 dB */
test_publish_lock_is_exclusive            /* Review Focus 2: temp file; first lock fd >= 0; a second open
                                             + LOCK_NB attempt (helper in the test) fails while held,
                                             and succeeds after geq_publish_unlock */
```

  `test_filters_from_bands_matches_legacy_eq` still links the v1 `geq_eq`.
  Task 8 replaces its reference values with constants captured from this run,
  before v1 is deleted.

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement `Shared/geq_publish.c`.** The lock retries
  `flock(LOCK_EX|LOCK_NB)` every 10 ms, at most 20 times.
- [ ] **Step 4: Run.** All four checks pass.
- [ ] **Step 5: Fix spec §5.3.** Replace "plus the correction's own preamp" with
  "(auto); with auto off, the correction's preamp plus the manual preamp".
- [ ] **Step 6: Commit**: "Add publisher math: layer merge, preamp, preset filters, publish lock".

---

### Task 7: Daemon switch — config slot, stream on the crossfade, v2 reads

**Files:**
- Create: `Shared/geq_config_slot.h`, `Shared/geq_config_slot.c`, `tests/test_config_slot.c` (`run_config_slot_tests`)
- Modify: `Shared/geq_stream.h/.c` (uses `geq_xfade`), `Shared/geq_policy.h/.c` (`geq_process_enabled` takes `const geq_config *`), `Tweak/Tweak.x`, `tests/test_main.c` (port the stream, layout and nesting tests), `tests/Makefile`, `Makefile`

**Interfaces:**
- Consumes: `geq_xfade` (Task 4), `geq_config`, `geq_wire_read`, `geq_wire_io`, `geq_wire_filter_name` (Task 5).
- Produces:

```c
/* Single writer (the daemon's serial settings queue), many readers (render threads). */
typedef struct {
	_Atomic uint32_t seq;        /* odd while a store is in progress */
	_Atomic uint32_t generation; /* 0 = never stored */
	geq_config config;
} geq_config_slot;

void geq_config_slot_init(geq_config_slot *s);
void geq_config_slot_store(geq_config_slot *s, const geq_config *c);   /* generation++ */
/* Realtime safe. 1 and a copy on success; 0 if a store kept tearing the copy
 * (GEQ_WIRE_MAX_RETRIES attempts). The render thread keeps its current filters then. */
int geq_config_slot_load(const geq_config_slot *s, geq_config *out, uint32_t *generation);
static inline uint32_t geq_config_slot_generation(const geq_config_slot *s); /* acquire load */
```

  `geq_stream` changes: drop `applied_word` and `geq_eq eq`; add
  `uint32_t applied_generation; geq_xfade xf;`. `geq_stream_describe` calls
  `geq_xfade_reset(&s->xf, sample_rate)` and sets `applied_generation = 0`.

```c
/* If the slot's generation differs, loads it and calls geq_xfade_set with the
 * config's eq (or an empty set when !enabled). Processes through the xfade,
 * then advances it once. Returns 1 if audio was modified. */
int geq_stream_render(geq_stream *s, const geq_config_slot *slot, geq_audio_buffer *buffers,
                      uint32_t buffer_count, uint32_t frames);
```

  Memory: `geq_xfade` is about 9 KB, so the 64-slot registry is about 600 KB
  of static memory in each daemon. Keep `GEQ_MAX_STREAMS` at 64, and note the
  size in `ARCHITECTURE.md` (Task 10).

  `Tweak.x` daemon side:
  - Replace `gSettingsWord` with `static geq_config_slot gConfig;` and an
    atomic `gTarget`.
  - A serial queue `com.timbreeq.settings` receives `GEQ_NOTIFY_V2_CHANGED`.
    Its handler calls `geq_wire_read` through a `geq_wire_io` whose `get` uses
    25 tokens, registered once at init with `notify_register_check`.
  - On OK it stores the config and updates `gTarget`, `gVerbose` and
    `gProcessEnabled` (via `geq_process_enabled`).
  - On EMPTY it sets `gProcessEnabled = 0`. On TORN or IO_ERROR it logs once
    and keeps the current config.
  - The render hook reads `gTarget` instead of unpacking a word.
  - Remove the prefs-file fallback in `daemon_init` (sandbox-denied anyway; no
    migration).

- [ ] **Step 1: Write the failing tests:**

```c
test_config_slot_starts_empty               /* generation 0; load returns 1 with defaults */
test_config_slot_store_then_load            /* equal config, generation 1, then 2 */
test_config_slot_load_fails_while_writer_stuck  /* seq forced odd -> 0, *out untouched */
test_render_without_published_config_is_bit_exact  /* Review Focus 4: slot never stored, planar F32 buffer unchanged
                                                      (memcmp), return 0 */
test_render_applies_new_generation_with_fade /* store PK 1k +6: after 48000 frames the gain is +6 +-0.1 */
test_render_disabled_fades_to_bypass         /* store enabled, then disabled: after the fade the buffer is unchanged */
test_render_redescribe_resets_fade           /* mid-fade describe at 44100 -> output finite, applied_generation 0 */
```

  Port: `test_ios17_1_1_audiomxd_layout` and
  `test_chained_mixers_equalized_once_in_auto` build a `geq_config` with the
  same intent (Treble Boost via `geq_filters_from_bands`; +6 dB at 1 kHz) and
  keep their thresholds. Delete `test_device_settings_words_decode` (the v1
  words are retired). The registry and nesting tests stay as they are.

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement** the slot, the stream changes, the policy signature, and the `Tweak.x` daemon side.
  Delete the `geq_settings_unpack` callers in the daemon path only.
  `geq_eq`/`geq_params` stay until Task 8, because v1 `geq_settings` (still
  used by the publishers) embeds `geq_params`.
- [ ] **Step 4: Run** the four checks, plus the local Theos build (Task 1, Step 5) and the ABI check on `Timbre.dylib`.
- [ ] **Step 5: Commit**: "Daemon: read the v2 wire format and render through the crossfade".

---

### Task 8: Publishers — ObjC publisher, SpringBoard, Settings pane

**Files:**
- Rename: `Shared/GEQPrefsBridge.h/.m` → `Shared/TMBPublisher.h/.m`
- Modify: `Tweak/Tweak.x` (SpringBoard branch), `Prefs/GEQRootListController.m`, `Prefs/Makefile`, `Makefile`, `Shared/geq_settings.h/.c` (delete `geq_settings`, `geq_settings_pack/unpack`, `geq_settings_default`, the v1 names; keep `geq_target`, `geq_preset`, `geq_presets`, `GEQ_PREFS_DOMAIN`), `tests/test_main.c` (delete the v1 settings tests), `scripts/gen_root_plist.py` + `Prefs/Resources/Root.plist` (preamp slider −24…+6)

**Interfaces:**
- Consumes: `geq_merge_layers`, `geq_compute_preamp_db`, `geq_filters_from_bands`, `geq_publish_lock/unlock` (Task 6); `geq_wire_write`, `geq_wire_read`, `geq_config` (Task 5).
- Produces:

```objc
@interface TMBPublisher : NSObject
/* Reads the prefs domain (today: the 10 band gains, autoPreamp, preamp,
 * enabled, target, daemons, verbose), builds the config, takes the publish
 * lock, reads the current header generation (0 if none), writes with
 * generation + 1, posts GEQ_NOTIFY_V2_CHANGED. NO + os_log on any failure. */
+ (BOOL)publishFromPreferences;
/* Exposed for plan 2, which publishes from device profiles. */
+ (BOOL)publishConfig:(const geq_config *)config;
@end
```

  The notifyd `geq_wire_io` (25 tokens via `notify_register_check`,
  `notify_get_state`/`notify_set_state`) lives in `TMBPublisher.m`. A merge
  that is OVER_BUDGET can't happen here (10 bands only); assert it in a
  comment and log if it does.

- [ ] **Step 1: Implement `TMBPublisher`** and switch both callers (the SpringBoard ctor and the pane's `publish`).
- [ ] **Step 2: Delete the v1 settings code and its tests.** First replace
  the reference values in `test_filters_from_bands_matches_legacy_eq` with
  constants captured from a run against `geq_eq`. Then delete `geq_settings`
  pack/unpack/default, `geq_eq`, `geq_params`, `geq_eq_*`, `GEQ_GAIN_MIN_DB`
  and `GEQ_GAIN_MAX_DB` from `geq_dsp`, plus their tests in `test_main.c`.
  `test_chain.c` covers the same ground.
  `git grep -n "geq_settings_pack\|geq_settings_unpack\|geq_eq_\|geq_params\|GEQ_NOTIFY_STATE\|GEQPrefsBridge"`
  must return nothing. Coverage stays ≥ 80 %.
- [ ] **Step 3: Run** the four checks, the local build, and the ABI check on both binaries.
- [ ] **Step 4: Commit**: "Publishers write the v2 wire format; remove the v1 settings word".

---

### Task 9: Status reply ("Check my setup" back end)

**Files:**
- Create: `Shared/geq_status.h`, `Shared/geq_status.c`, `tests/test_status.c` (`run_status_tests`)
- Modify: `Shared/geq_stream.h/.c` (role counts), `Tweak/Tweak.x`, `tests/Makefile`, `Makefile`

**Interfaces:**
- Consumes: `geq_registry` (existing).
- Produces:

```c
#define GEQ_NOTIFY_STATUS_REQUEST "com.timbreeq.v2.status-request"
#define GEQ_NOTIFY_STATUS_PREFIX  "com.timbreeq.v2.status."   /* + process name */
typedef enum { GEQ_AGE_NEVER = 0, GEQ_AGE_UNDER_1S, GEQ_AGE_UNDER_10S, GEQ_AGE_UNDER_60S, GEQ_AGE_OLDER } geq_age;
typedef struct {
	int loaded;           /* always 1 in a reply; a zero word means "no reply" */
	int active;           /* this daemon is selected and has a config */
	int mixer_streams;    /* 0..63, saturating */
	int output_streams;   /* 0..63, saturating */
	int nesting_seen;
	geq_age last_render;
	uint16_t generation;  /* wire generation of the applied config */
} geq_status;
uint64_t geq_status_pack(const geq_status *s);
int      geq_status_unpack(uint64_t word, geq_status *s);   /* 0 if !loaded */
geq_age  geq_age_bucket(uint64_t now_ns, uint64_t last_ns);  /* last_ns 0 -> NEVER */
void     geq_registry_role_counts(geq_registry *r, int *mixers, int *outputs);
```

  Daemon side: the render hook stores `now` into `gLastProcessedNs` (relaxed)
  when it equalizes. It sets `gNestingSeen` (relaxed) when a frame has a
  parent and a non-SKIP role. A `notify_register_dispatch` on the request
  name, on the settings queue, builds the status, `notify_set_state`s it on
  `GEQ_NOTIFY_STATUS_PREFIX <process>`, and posts that name. With verbose on,
  it logs the reply. There are no timers and no work until asked.

- [ ] **Step 1: Write the failing tests:**

```c
test_status_roundtrip            /* every field at its min and max */
test_status_counts_saturate      /* 100 mixers -> 63 */
test_status_zero_word_is_no_reply
test_age_buckets                 /* 0 -> NEVER; 0.5 s, 5 s, 30 s, 120 s -> the four buckets; boundaries exact */
test_registry_role_counts        /* 2 mixers + 1 output + 1 skip -> 2, 1 */
```

- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement** the C, then the `Tweak.x` wiring.
- [ ] **Step 4: Run** the four checks, the local build, and the ABI check.
- [ ] **Step 5: Commit**: "Daemons answer status requests".

---

### Task 10: Docs, CI artifact, device verification, PR

**Files:**
- Modify: `docs/ARCHITECTURE.md` (wire v2 + seqlock, publish lock, crossfade,
  config slot, status reply, registry memory), `docs/adr/` (add
  `0002-notifyd-multi-slot-wire-format.md`: why not XPC/file, consequences),
  `.claude/dev-docs/2026-12-12-globaleq-device-verification.md` (append the
  engine results)

- [ ] **Step 1: Write the docs.** The ADR states the decision, the options
  (from spec §4) and the consequences: the open channel stays a documented
  limitation, and the publish lock covers concurrent writers.
- [ ] **Step 2: Push and get CI green.**
  `git push -u origin feat/timbre-engine`, then
  `gh pr create --base feat/global-eq-tweak --title "Timbre engine: parametric filters, wire v2, crossfade"`.
  The body says what changed and why and links the spec and this plan. Wait
  for the build, lint, test, secrets and vulnerabilities checks to pass, and
  for the ABI step to print `ptrauth-abi=yes` for both binaries. Download the
  `Timbre-rootless` artifact.
- [ ] **Step 3: Device checks (with the owner).** Uninstall `com.globaleq.tweak`,
  install the new `.deb`, and respring. Then check each of these; the
  expected result follows the colon:
  1. Settings › Timbre › Bass Reducer, with music playing: the bass drops.
  2. Drag a band slider continuously: no clicks.
  3. Switch the master off and on: no click, and it fades.
  4. Verbose on: the Console shows the settings line with
     `generation N, count k`, and a `renders inside unit` line answers the
     nesting question.
  5. Flat with 1 kHz +6, Auto vs Mixer: Auto is one step quieter if the
     mixers are chained.
  6. CPU: `ps -o %cpu= -p $(pgrep audiomxd)`, sampled 10× during playback,
     EQ on vs off: the difference is under 1 %.
  7. Reboot: the EQ is still applied without opening Settings.
  8. Status: `notifyutil -p com.timbreeq.v2.status-request`, then
     `notifyutil -g com.timbreeq.v2.status.audiomxd`, gives a non-zero word.
     If `notifyutil` is missing, use the verbose log line.
  9. AirPods with Spatial Audio: still equalized.

  Record every result in the dev-docs file.
- [ ] **Step 4: Commit the results.** Push, and update the PR body with the device results.

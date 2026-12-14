# ADR 0001: Equalize inside the audio server via AudioUnitRender

Status: accepted, verified on iOS 17.1.1 (iPhone 15 Pro, 2026-12-12); see ARCHITECTURE.md "Observed on device"

## Context

We need a system-wide EQ on iOS 17.1.1 (Dopamine 2/3, rootless, arm64e).
Existing tweaks: EQE (rweichler) is closed source and unmaintained for rootless;
EqualizerEverywhere dates from iOS 7. AudioCurve (open source) hooks
`AudioUnitRender` in `mediaserverd` only, keeps a single filter state shared by
all units, takes a blocking lock on the render thread and has 3 bands.

## Options

1. **Per-app injection** (hook RemoteIO / AudioQueue / AVAudioEngine in every app).
   Fine-grained, but must inject into every process, misses paths we do not
   hook, and multiplies CPU cost by the number of playing apps.
2. **Hook the audio server's `AudioUnitRender`** and filter the rendered buffer.
   One injection point, sees the mix. Proven by visualizers (Mitsuha,
   LockVisualizer, loge-islandfx on 17.1) that read the same buffers.
3. **Patch private AudioToolbox internals (AQMEIO / IO procs)**. Closest to the
   hardware, but private symbols change every iOS release.

## Decision

Option 2, loaded into both `audiomxd` and `mediaserverd`, with a unit-role
policy and per-stream state (see ARCHITECTURE.md). Settings travel through
notifyd as one 64-bit word because the daemons are sandboxed.

## Consequences

* Public, stable C API surface (`AudioUnitRender`, `AudioUnitSetProperty`,
  `AudioUnitInitialize`, `AudioComponentInstanceDispose`).
* Which unit carries the final mix is firmware-specific. The Target /
  per-daemon switches and Verbose diagnostics resolved it on-device without a
  recompile: on 17.1.1 the mix is rendered by two mixer units in `audiomxd`;
  there is no output stage, and `mediaserverd` does not render playback.
* 1 dB steps and ±12 dB range are imposed by the 64-bit transport.
* Release builds must come from Apple clang (arm64e ptrauth ABI);
  `scripts/check_arm64e_abi.py` enforces it in CI.

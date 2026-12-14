# ADR 0002: Carry the config over several notifyd names with a generation counter

Status: accepted; implemented in the Timbre engine (branch feat/timbre-engine), device verification pending (see `.claude/dev-docs/2026-12-12-globaleq-device-verification.md`)

## Context

The v1 engine sent all settings as one 64-bit notifyd state word (10 bands x 5
bits plus flags). The Timbre engine is parametric: up to 24 filters, each with
type, frequency, gain and Q, plus a preamp and flags. That needs about 35 bits
per filter, far more than 64 bits in total. The audio daemons (`audiomxd`,
`mediaserverd`) are sandboxed, so the transport must be something they can
reach today and on later iOS 17.x builds.

## Options

1. **Several notifyd names plus a generation counter.** One header name and one
   name per filter slot (25 words), the writer marks the header WRITING,
   sets the filters and then clears the mark, readers use a seqlock on the
   header. Reuses the channel
   that is already proven inside the sandbox.
2. **An XPC service** (for example hosted in SpringBoard) that the daemons
   query. A proper authenticated channel, but reaching a custom Mach service
   from a system daemon very likely needs sandbox workarounds: the highest
   risk of the three, in the one process we must not destabilise.
3. **A shared file** the daemons read. Depends on sandbox paths that change
   between iOS versions and gives no change notification by itself.

## Decision

Option 1. Names are `com.timbreeq.v2.hdr`, `com.timbreeq.v2.f00` .. `f23` and
the signal `com.timbreeq.v2.changed`; the layout is in `Shared/geq_wire.h`.
Publishers (Settings pane and SpringBoard, through `TMBPublisher`) write the
header with `generation + 1` and the WRITING bit (header bit 23) set, then the
filters, then the same header with WRITING clear, then post `changed`. Daemons
read header -> filters -> header, treat a WRITING header or a header that
changed as torn, retry up to 3 times, and keep the previous config if the read
stays torn. Concurrent publishers are serialised by an
`flock`-based publish lock. Unpacking clamps every field.

## Consequences

* The channel is open: any process can write the names, so any installed app
  could change or disable the EQ. This stays a documented limitation. The
  impact is bounded because daemons clamp every field (gain, preamp, Q,
  frequency, type, count), so a forged config is one the UI could also
  produce, and none can cause out-of-range memory access. A MAC would not help
  (sandboxed readers can read any key the daemons can, and notifyd state is
  world-readable). The real fix would be option 2 with an audit-token check.
* The publish lock covers concurrent writers. The seqlock alone detects a
  writer that is mid-write but cannot distinguish two interleaved writers, so
  Settings and SpringBoard take `/var/mobile/Library/Caches/com.timbreeq.publish.lock`
  around read-generation / write / post. The wait is bounded (~2 s); if the
  lock cannot be taken the publish fails and is logged, because writing
  without it could interleave two writers undetectably. Publishing therefore
  never runs on a main thread.
* A failed partial write (a `notify_set_state` error half way through the 25
  words) leaves the header WRITING, so daemons read it as torn and keep their
  previous config until the next successful publish. Guarantee: with writers
  serialised by the lock, a filter word only changes while the header is
  WRITING, so a read that sees the same clean header before and after its
  filter reads gets one complete set, never a mix (barring a 16-bit generation
  wrap inside one read).
* A config is not atomic on the wire, so every reader needs the seqlock and a
  bounded retry. The daemon then hands the result to render threads through a
  second, in-memory seqlock (`geq_config_slot`) so the render thread never
  blocks.
* The channel is open: any process that can post to notifyd can publish. The
  daemon therefore caps what it applies (`geq_config_limit_gain`): the
  chain-exact peak (sampled at every standard rate from 8 to 192 kHz over
  10 Hz to 0.499 fs, each local maximum refined numerically, plus samples at
  each filter's centre and half-bandwidth edges) plus preamp plus a 0.5 dB
  margin is held to +12 dB. This is a numerical bound verified by dense-scan
  tests (including clustered high-Q configs), not an analytic guarantee.
  It lowers the preamp first, then scales
  positive peak/shelf gains if the preamp floor (-25.5 dB) is not enough, and
  disables the config if even that cannot satisfy the cap. A forged message
  can at worst produce roughly a +12 dB boost, never a full-scale one.
* notifyd state is lost on reboot: SpringBoard republishes at launch.
* 16-bit generations wrap; readers only test "different from the applied one".
* The v1 names (`com.globaleq.*`) are retired. The tweak and the daemons ship
  in one package, so mixed versions cannot occur.

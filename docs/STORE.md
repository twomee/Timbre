# Settings store schema

The settings store is the preference domain `com.timbreeq.prefs`. This page is
the contract: the tweak, the Settings pane and the Swift app all read exactly these keys;
who may write them is the next section. The Objective-C implementation is `Shared/TMBStore.{h,m}`.

```
Domain  com.timbreeq.prefs
Global  enabled (bool, YES), autoPreamp (bool, YES), preamp (number, 0, -24..+6),
        target (int 0-3, 0), audiomxd / mediaserverd (bool, YES), verbose (bool, NO),
        newDeviceDefaultPresetId (string, "builtin.flat")
profile.<deviceId>  dict, written by the app only:
        enabled (bool), soundPresetId (string or absent),
        correction (dict or absent: source, model, rig strings; fetchedAt date;
        preampDb number; filters array of filter dicts)
seen.<deviceId>     dict, written by SpringBoard only:
        kind (int, a geq_device_kind), displayName (string), lastSeen (date)
presets.user        array of {id: "user.<uuid>", name, filters}
hiddenDevices       dict deviceId -> date, written by the app only: devices the
                    user removed from the list (see "hiddenDevices")
Built-in IDs        builtin.<slug> from the geq_presets names (lowercase, spaces
                    as "-"); Flat is builtin.flat
Filter dict         {type: "PK"|"LSC"|"HSC"|"LP"|"HP", freq, gain, q, enabled}
                    A disabled filter is skipped when decoded.
```

Plan-1 global band keys (`band0`..`band9`) are ignored: bands now live in a
device's `user.custom.<deviceId>` preset (see below) and are never migrated.

## Who writes what

| Key                          | Writer                       |
| ---------------------------- | ---------------------------- |
| `enabled`                    | the pane and the app         |
| other global keys            | the app only                 |
| `profile.<deviceId>`         | the app only                 |
| `presets.user`               | the app only                 |
| `hiddenDevices`              | the app only                 |
| `seen.<deviceId>`            | SpringBoard (the tweak) only |

The app is the single writer of profiles and presets, so their
read-modify-write updates (for example of the whole `presets.user` array) can
never lose an update to a second writer. The Settings pane shows the playing
output and its sound, opens the app, runs "Check my setup" and writes only the
master switch `enabled`, a single scalar. SpringBoard writes only `seen.*`, so
a route change can never overwrite an edit.

## Global keys

| Key                        | Type   | Default          | Range / notes                      |
| -------------------------- | ------ | ---------------- | ---------------------------------- |
| `enabled`                  | bool   | YES              | master switch                      |
| `autoPreamp`               | bool   | YES              | auto preamp = -max(0, peak)        |
| `preamp`                   | number | 0                | -24..+6, clamped; manual mode only |
| `target`                   | int    | 0                | 0 auto, 1 mixer, 2 output, 3 all; out of range = 0 |
| `audiomxd`, `mediaserverd` | bool   | YES              | which daemons process audio        |
| `verbose`                  | bool   | NO               | daemon logging                     |
| `newDeviceDefaultPresetId` | string | `builtin.flat`   | sound preset of a device without a profile |

## `profile.<deviceId>`

`deviceId` is opaque: the OS-derived ID (Bluetooth: `bt.<uid>`, the port's UID
with one trailing `-tacl` or `-tsco` removed (case-insensitive), because one
headset reports a different suffix on A2DP, HFP and LE; USB: its unique ID, else its name; wired: `wired`; speaker: `speaker`). An empty ID
is rejected (readers return the default profile, writers do nothing).

- `enabled` (bool). Absent: `kind != speaker`. The speaker profile is
  disabled by default; every other new device starts enabled.
- `soundPresetId` (string, optional). Absent: `newDeviceDefaultPresetId`.
- `correction` (dict, optional): `source`, `model`, `rig` (strings, display
  only), `fetchedAt` (date), `preampDb` (number, the correction's preamp,
  clamped to -25.5..+25.5, absent = 0) and `filters` (array of filter dicts).
  A correction with no `filters` array, or whose filters all decode to
  nothing (`filters: []`, all disabled or malformed), is ignored: the profile
  has no correction and `preampDb` is ignored too.

## `seen.<deviceId>`

`kind` is a `geq_device_kind` (0 speaker, 1 Bluetooth, 2 wired, 3 USB, 4 other),
`displayName` a string, `lastSeen` a date. It feeds the app's device list.

## `hiddenDevices`

A dict `deviceId -> date`. When the user removes an output from the app's list,
the app deletes `profile.<id>` and records the time here, because it cannot
delete `seen.<id>` (SpringBoard owns it). A device is left out of the list
while its `seen.<id>.lastSeen` is not newer than its hide time, so it comes
back the next time it connects.

## `presets.user`

An array of `{id, name, filters}`. `id` is `user.<uuid>`. Deleting a preset
removes `soundPresetId` from every profile that used it (and
`newDeviceDefaultPresetId` if it pointed at it), so they fall back to the
new-device default.
A preset is a "ten-band" preset (shown by the app as a graphic EQ) only if it
is exactly 10 PK filters at the ISO band frequencies (32, 64, 125, 250, 500,
1k, 2k, 4k, 8k, 16k Hz; frequency within 0.5 Hz) with Q 1.41 (within 0.01);
otherwise the app shows it as a parametric preset. The Plan-2 pane's
`user.custom.<deviceId>` presets are ordinary entries now. Entries with a malformed id or without a `filters` array are
skipped. Built-in IDs may not appear here.

## Built-in preset IDs

`builtin.<slug>`, the slug being the `geq_presets` name lowercased with spaces
as `-`: `builtin.flat`, `builtin.bass-boost`, `builtin.bass-reducer`,
`builtin.treble-boost`, `builtin.treble-reducer`, `builtin.vocal`,
`builtin.loudness`, `builtin.v-shape`, `builtin.acoustic`,
`builtin.electronic`, `builtin.hip-hop`, `builtin.rock`, `builtin.spoken-word`.

## Filter dict

`{type, freq, gain, q, enabled}`.

| Field     | Type   | Notes |
| --------- | ------ | ----- |
| `type`    | string | `PK`, `LSC`, `HSC`, `LP`, `HP`. Required; anything else skips the filter |
| `freq`    | number | Hz, required; clamped to 20..20000 |
| `gain`    | number | dB, clamped to -24..+24; absent = 0 (ignored by `LP`/`HP`) |
| `q`       | number | clamped to 0.1..10; absent = 0.7071 |
| `enabled` | bool   | absent = YES; a disabled filter is skipped when decoded |

These ranges are defined once in `Shared/geq_dsp.h` (`GEQ_FREQ_MIN_HZ`,
`GEQ_FREQ_MAX_HZ`, `GEQ_GAIN_LIMIT_DB`, `GEQ_Q_MIN`, `GEQ_Q_MAX`,
`GEQ_PREAMP_LIMIT_DB`, `GEQ_NEUTRAL_Q`) and shared by the wire format, the
chain and the store, so everything the store accepts can be published. A
filter with a wrong-typed or non-finite field (`freq`, `gain`, `q`, or
`enabled` that is present but not a number/bool) is skipped. Lists longer than 24 filters (`GEQ_MAX_FILTERS`) are
truncated to the first 24 and logged.

## Decoding rules (defensive)

The domain is plain plist data and can be edited by hand, so readers never
trust it:

- A value of the wrong type means the key's default.
- A bad filter or preset entry is skipped and logged once per decode; it never
  throws.
- If the `com.timbreeq.prefs` suite cannot be opened, the shared store reads
  defaults and ignores writes; it never falls back to another domain.
- Every write goes through the injected `NSUserDefaults`; nothing calls
  `synchronize`.

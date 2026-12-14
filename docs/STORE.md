# Settings store schema

The settings store is the preference domain `com.timbreeq.prefs`. This page is
the contract: the tweak and the Swift app read exactly these keys;
who may write them is the next section. The Objective-C implementation is `Shared/TMBStore.{h,m}`.

```
Domain  com.timbreeq.prefs
Global  enabled (bool, YES), autoPreamp (bool, YES), preamp (number, 0, -24..+6),
        target (int 0-3, 0), audiomxd / mediaserverd (bool, YES), verbose (bool, NO),
        offerCorrectionForNewDevices (bool, YES)
profile.<deviceId>  dict, written by the app only:
        enabled (bool), soundPresetId (string or absent),
        correction (dict or absent: source, model, rig strings; fetchedAt date;
        preampDb number; filters array of filter dicts),
        headphones (array of {id: "hp.<uuid>", name, soundPresetId?,
        correction?}), activeHeadphones (string or absent)
seen.<deviceId>     dict, written by SpringBoard only:
        kind (int, a geq_device_kind), displayName (string), lastSeen (date)
presets.user        array of {id: "user.<uuid>" | "user.custom.<deviceId>" |
                    "user.custom.<deviceId>/<hpId>", name, filters}
hiddenDevices       dict deviceId -> date, written by the app only: devices the
                    user removed from the list (see "hiddenDevices")
Built-in IDs        builtin.<slug> from the geq_presets names (lowercase, spaces
                    as "-"); Flat is builtin.flat
Filter dict         {type: "PK"|"LSC"|"HSC"|"LP"|"HP", freq, gain, q, enabled}
                    A disabled filter is skipped when decoded.
```

Plan-1 global band keys (`band0`..`band9`) are ignored: bands are now ordinary
user presets (see below) and are never migrated.

## Who writes what

| Key                          | Writer                       |
| ---------------------------- | ---------------------------- |
| `enabled`                    | the app only                 |
| other global keys            | the app only                 |
| `profile.<deviceId>`         | the app only                 |
| `presets.user`               | the app only                 |
| `hiddenDevices`              | the app only                 |
| `seen.<deviceId>`            | SpringBoard (the tweak) only |

The app is the single writer of profiles and presets, so their
read-modify-write updates (for example of the whole `presets.user` array) can
never lose an update to a second writer. The app writes every key except
`seen.*`, the master switch `enabled` included: its Settings switch and its
Home Screen quick actions call `-[TMBStore setMasterEnabled:]`. There is no
Settings pane (ADR 0004). SpringBoard writes only `seen.*`, so a route change
can never overwrite an edit.

## Global keys

| Key                        | Type   | Default          | Range / notes                      |
| -------------------------- | ------ | ---------------- | ---------------------------------- |
| `enabled`                  | bool   | YES              | master switch                      |
| `autoPreamp`               | bool   | YES              | auto preamp = -max(0, peak)        |
| `preamp`                   | number | 0                | -24..+6, clamped; manual mode only |
| `target`                   | int    | 0                | 0 auto, 1 mixer, 2 output, 3 all; out of range = 0 |
| `audiomxd`, `mediaserverd` | bool   | YES              | which daemons process audio        |
| `verbose`                  | bool   | NO               | daemon logging                     |
| `offerCorrectionForNewDevices` | bool | YES            | new-device notification; see below |

### `offerCorrectionForNewDevices`

Whether SpringBoard offers a correction the first time it sees an output
(`Tweak/TMBNewDeviceNotifier.m`). The app writes it (Settings, "Offer a
correction for new headphones"); SpringBoard only reads it, through
`-[TMBStore offerCorrectionForNewDevices]`, so the single-writer rule holds
(`scripts/check_single_writer.py` covers `setOfferCorrectionForNewDevices:`
like every other setter). The engine never reads it, so changing it publishes
nothing.

The offer is a local notification, "Find a correction for <name>?", posted
for the app's bundle id through the private
`-[UNUserNotificationCenter initWithBundleIdentifier:]` behind runtime checks
(a missing selector, an exception or a nil answer logs one line and turns the
poster off until SpringBoard restarts). That poster is created only for an
offer that passes every check below, and the `AUTOEQ_SEARCH=0` build does not
contain it. It is posted only when
`recordSeenDeviceId:` returns YES from a route change, and that is YES only
when the `seen.<id>` write reads back, so once per device id, ever: `seen.*`
outlives resprings and "Forget". Never from the boot path, never for a call
route, and only for **USB and Bluetooth** outputs
(`+[TMBNewDeviceNotifier offersForOutput:]`): not the speaker, not wired (every
plug shares the id `wired`), not OTHER (AirPlay, CarPlay, HDMI, the receiver),
and not the shared fallback ids `usb.unknown` / `bt.unknown`. It also needs
the app's notification permission. Its identifier is
`com.timbreeq.newdevice.<deviceId>`; tapping it opens
`timbre://find?q=<name>` (the name cleaned and capped at 128 scalars, then
percent-encoded with URLQueryAllowedCharacterSet minus `&=+#`).

Known limitations:
- A Bluetooth car stereo or Bluetooth speaker is kind BLUETOOTH like
  headphones; nothing in the route tells them apart, so its first connection
  is offered too ("Find a correction for My Car?").
- "Once ever" includes sightings before permission was granted: headphones
  first connected before the user allowed notifications are never offered by
  notification. The EQ tab's empty CORRECTION row still opens Find. Test the
  notification with a device never connected before.

The setting covers only the notification. In the app, the empty CORRECTION
row ("Add a correction") opens Find searching for
`AppModel.correctionSearchQuery`: the active named headphones' name, else a
Bluetooth device's name, else nothing (a USB, wired or other output's name is
the adapter's or port's, so Find opens to the plain list). There is no
separate banner. A USB notification still uses the device's name: USB-C
earbuds report their own. The permission card's "Not now" is
app-local (`UserDefaults.standard`, `notificationCardDismissed`), not in this
domain.

## `profile.<deviceId>`

`deviceId` is opaque: the OS-derived ID (Bluetooth: `bt.<uid>`, the port's UID
with one trailing `-tacl` or `-tsco` removed (case-insensitive), because one
headset reports a different suffix on A2DP, HFP and LE; USB: its unique ID, else its name; wired: `wired`; speaker: `speaker`). An empty ID
is rejected (readers return the default profile, writers do nothing).

- `enabled` (bool). Absent: `kind != speaker`. The speaker profile is
  disabled by default; every other new device starts enabled.
- `soundPresetId` (string, optional). Absent: `builtin.flat`. (The old
  global `newDeviceDefaultPresetId` is gone; a stored value is ignored.)
- `correction` (dict, optional): `source`, `model`, `rig` (strings, display
  only, trimmed and capped at 128 UTF-16 units, `TMBMaxCorrectionTextLength`), `fetchedAt` (date), `preampDb` (number, the correction's preamp,
  clamped to -25.5..+25.5, absent = 0) and `filters` (array of filter dicts).
  A correction with no `filters` array, or whose filters all decode to
  nothing (`filters: []`, all disabled or malformed), is ignored: the profile
  has no correction and `preampDb` is ignored too.
- `headphones` (array, optional) and `activeHeadphones` (string, optional):
  see the next section.

### Headphones

One output can hold several named headphones, because an analog plug on a
USB-C to 3.5 mm adapter reports no identity: the OS sees only the adapter. The
user picks which headphones are plugged in.

- `headphones`: an array of `{id, name, soundPresetId?, correction?}`. `id` is
  `hp.<uuid>`; `name` is a string, trimmed and capped at 64 UTF-16 units
  (`TMBMaxPresetNameLength`) at a character boundary. `soundPresetId` and
  `correction` have the same types and defaults as the profile's own keys. An
  entry has no `enabled`: the switch belongs to the output, and one written
  into an entry is ignored.
- `activeHeadphones`: the id of the entry in use, or absent.

**Resolution.** `-[TMBStore profileForDeviceId:kind:]` is the only place it
happens, so the publisher, SpringBoard's route watcher and the app all follow
the active headphones with no code of their own. When `activeHeadphones`
names a well-formed entry, the Sound and Correction are that entry's.
Otherwise they are the profile's own keys, which the app shows as headphones
named "Default". Default is not an entry. An id that names no entry (deleted,
or edited out by hand), or one that is not a string, means Default.

**Writers.** The Sound and Correction setters (`setSoundPresetId:…`,
`setCorrection:…`, its clear) and `correctionDictForDeviceId:` act on the
active headphones. Adding headphones makes them active; they start Flat with
no correction. Deleting the active headphones makes Default active. Deleting
any headphones deletes their Custom preset. Selecting Default never creates a
profile. `forgetDeviceId:` removes the whole profile, headphones included,
and deletes the headphones' Custom presets (their ids are new UUIDs, so nothing
could reach them again). Default's `user.custom.<deviceId>` stays: the device
can come back, and its next edit reuses it. The reader (`profileForDeviceId:`)
and the setters find the active entry with the same rule: the first
well-formed entry with that id.

**Decoding.** An entry that is not a dict, has an id that is not `hp.<x>`, or
has a name that is not a string is skipped, as is a second entry with the same
id. A `headphones` value that is not an array is ignored. Listing the
headphones logs once if it skipped anything; resolving the active entry does
not log. A malformed correction inside an entry is logged with the entry's id. Writers keep entries they do not understand as
stored, except that adding headphones replaces a `headphones` value that is
not an array.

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

An array of `{id, name, filters}`. Three id families:

- `user.<uuid>`: a named preset, made with "Save as…". Shared: editing it on
  one device changes it everywhere it is used.
- `user.custom.<deviceId>`: one device's own "Custom" Sound. The app creates
  it (named "Custom") on the first edit of a built-in, or of anything that is
  not a named user preset on this device, and selects it for that device.
  Each device sees only its own in the app's list; the app never edits
  another device's (it copies it into this device's instead). It can be
  deleted, but not renamed, because the next edit of a built-in writes to it.
- `user.custom.<deviceId>/<hpId>`: the same, for one headphones entry of that
  device. Default keeps `user.custom.<deviceId>`. One class method builds both
  shapes: `+[TMBStore customPresetIdForDeviceId:headphonesId:]`, where a nil
  `headphonesId` means Default. Never parse or prefix-match a Custom id: a
  device id may contain `/`, so `user.custom.A/` also starts the Customs of a
  device named `A/x`. Enumerate the entries and build each id with that method.

`name` is trimmed and capped at 64 UTF-16 units (`TMBMaxPresetNameLength`),
cut at a character boundary. Deleting a preset removes `soundPresetId` from
every profile and every headphones entry that used it, so they fall back to
Flat. Entries with a malformed id
or without a `filters` array are skipped. Built-in IDs may not appear here.

The Sound's display name follows one rule, `+[TMBStore
soundNameForPresetId:storedName:]`, which TimbreKit's `SoundNaming` mirrors: the preset's name; "Untitled" for a blank name; "Custom" for a
`user.custom.` id that is not stored (a headphones entry's included) (the next edit re-creates it);
"Missing preset" for any other id that is not stored (it plays flat).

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

# Timbre app: device-feedback changes (design)

Date: 2026-12-14. Builds on plan 3 (`feat/timbre-app`, PR #4). This document was
approved in the conversation on 2026-12-14.

## Why

The user tested `1.0.0~app1` on the phone. Everything works, but five things
are confusing or missing:

1. Settings live in two places: the app and Settings > Timbre. The user wants
   to control everything in the app.
2. The "New devices start with" card is unnecessary and confusing.
3. A USB-C to 3.5 mm adapter is the same output no matter which earphones are
   plugged into it, so every earphone gets the same EQ.
4. Tapping the CORRECTION row does nothing when the output has no correction.
   The row only selects an empty layer, and nothing explains what a
   correction is.
5. The colours should run from neon blue to cyan, as in the reference image:
   black, deep blue and glowing cyan.

## Goals

- The app is the only place to change settings.
- Each output can hold several named **headphones**, and the user picks which
  one is plugged in. Each headphones entry keeps its own Sound and Correction.
- An empty correction leads the user to Find, explaining what a correction is
  for.
- The look is neon blue to cyan.

## Non-goals

- Detecting which analog earphone is plugged in. It can't be done: an analog
  plug has no chip and reports no identity, so the OS sees only the adapter.
- Prompting on every connection (rejected as approach C).
- Plan 4 work: AutoEq search, the new-device notification, the release.

## Approaches for headphones on one output (decided: A)

- **A. Headphones per output (chosen).** The output holds a list of named
  headphones, and one of them is active. The EQ screen shows a switcher, and
  the last choice is remembered for the next connection. This costs one tap
  per swap and works for corrections too.
- B. One preset per earphone. This needs no new code, but a preset carries
  only the Sound, not the Correction.
- C. Ask on every connection. Rejected: it nags, and the user still chooses
  by hand.

## Design

**Headphones (store).** `profile.<deviceId>` gains two keys:

- `headphones`: an array of `{id: "hp.<uuid>", name, soundPresetId?, correction?}`.
- `activeHeadphones`: an id, or absent.

When `activeHeadphones` names an entry, the resolved profile takes its
`soundPresetId` and `correction` from that entry. Otherwise they come from the
profile's own keys, which the UI shows as headphones named "Default". `enabled`
always belongs to the output.

The store's one resolution point, `profileForDeviceId:kind:`, applies this
rule. That puts the publisher, SpringBoard's route watcher and the app all on
the active headphones with no change to them.

The existing Sound and Correction setters write to the active headphones. Each
headphones entry has its own Custom preset. New headphones start Flat, with no
correction. Deleting the active headphones falls back to Default.

**Headphones (app).** The EQ header shows "Listening on: <name> ▾" for wired,
USB and other outputs, but not for the speaker or Bluetooth, since a Bluetooth
headset is already its own output. The menu offers:

- the list of headphones (Default first);
- "Add headphones…";
- "Rename…";
- "Delete…", with a confirmation.

An output's detail page lists its headphones. Find says
"Apply to <output> · <headphones>".

**Everything in the app.**

- The Settings > Timbre pane is removed: the `Prefs/` bundle, its build
  wiring, and any shared code and tests only it used.
- The app's master switch now writes `enabled`, so the app is the single
  writer of every key except `seen.*`.
- The pane was the way to turn the EQ off if the app ever fails to open. It is
  replaced by home-screen quick actions on the app icon: "Turn EQ off" while
  the EQ is on, "Turn EQ on" while it is off. The action is handled at launch,
  before any UI is built: it writes `enabled` and publishes. Uninstalling the
  package from Sileo also always works.

**New-device default removed.** The card, the `newDeviceDefaultPresetId`
global and its setter go. A device without a Sound plays Flat
(`builtin.flat`). An old stored value is ignored. Deleting a preset makes its
users fall back to Flat.

**Correction row.**

- Without a correction: the row reads "Add a correction" with the detail
  "Fixes your headphones' sound ›". Tapping it opens Find.
- With a correction: the row behaves as today.
- Find's intro explains a correction in one sentence: AutoEq's measured fix
  that makes a headphone model sound neutral, with your Sound applied on top.

**Colours.**

- Accent: neon blue `#2F6BFF`.
- Secondary: cyan `#22E4F0`. The correction's dashed line and highlights use
  it.
- Background: a radial gradient `#06303C` → `#020509`.
- The Sound curve: a horizontal gradient from `#2F6BFF` to `#22E4F0`.
- The warning colour stays amber `#FFB454`.
- The app icon is regenerated in the same palette.

**Version.** `1.0.0~app2`.

## Left to the builder

The exact SwiftUI layout of the switcher and the dialogs, the wording of the
docs, and the order of the task commits.

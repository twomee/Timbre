# Timbre plan 4: AutoEq search, new-device prompt, open-source release (design)

> **Superseded in part.** The EQ-tab banner described here was removed during
> implementation: it duplicated the empty CORRECTION row, which now opens Find
> with the headphones' name filled in. The new-device notification remains,
> for USB and Bluetooth outputs only. The shipped behaviour is in
> `docs/ARCHITECTURE.md` and `docs/STORE.md`.

Date: 2026-12-14. This document builds on the main spec,
`docs/superpowers/specs/2026-12-12-globaleq-app-design.md` (§5.5, §5.6 Find,
§5.8), and changes the parts listed below. The owner approved option A on
2026-12-14.

## Why

Users want AutoEq corrections that are easy to find. The current Find tab only
imports a file or pasted text, which means the user has to know about
autoeq.app and copy text by hand. Plan 4 adds search inside the app, offers a
correction when new headphones appear, and prepares the open-source release.

## The licence finding (changes spec §5.8 blocker 1)

- AutoEq's code is MIT. Its results data has no licence
  (jaakkopasanen/AutoEq#790, March 2025).
- In #1101 (November 2026) the maintainer said he "cannot technically give
  permission to distribute it", and that many apps use it anyway.
- The spec's blocker, "written OK from the AutoEq maintainer", therefore cannot
  be met as written.
- **Decision (option A):**
  - The app fetches on demand: one correction, chosen by the user, downloaded
    straight from AutoEq's GitHub to the phone.
  - The project never bundles, mirrors or hosts any results data. Test
    fixtures stay synthetic.
  - Every result and every applied correction names its measurement source.
    Settings > About lists all sources.
  - The app stays free.
  - Before the public release, the owner posts a courtesy issue on
    jaakkopasanen/AutoEq describing the feature. The draft lives in the repo.
  - A setting, "AutoEq search", turns the network off completely; import still
    works without it. If anyone objects, the next release removes search by
    changing one build flag.
- Rejected:
  - B, import only: it gives up the headline feature.
  - C, asking each source for permission: slow, and it might leave only a few
    sources.

## Goals

1. **Search in Find.**
   - A search field over AutoEq's index.
   - Each result shows the model, the source and the rig.
   - Tapping a result downloads its `ParametricEQ.txt` and shows the existing
     preview. "Apply" works as it does for imports, with the source recorded.
2. **New-device prompt.** When a device connects for the first time, Timbre
   offers to find a correction for it:
   - a system notification, "Find a correction for <name>?", that opens Find
     with the name already in the search field;
   - a banner inside the app on the EQ tab while the playing output has no
     correction and hasn't been dismissed.
3. **Release readiness.** Everything for a public open-source 1.0, prepared in
   the repo. Any action outside the repo waits for the owner (see "Outward
   actions").

## Non-goals

- Bundling or caching the index in the repo, or any mirror.
- Fetching anything other than `results/INDEX.md` and the chosen model's
  `ParametricEQ.txt`.
- Commercial use, analytics, accounts.
- FIR/convolution and GraphicEQ files.

## Design

**AutoEq client (TimbreKit, pure logic behind a `Fetching` protocol).**

Requests:
- Only `https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/`
  is used: `INDEX.md`, and `<source>/<rig>/<model>/<model> ParametricEQ.txt`.
- The URL is built from the index entry's relative path. That path is
  percent-decoded, then validated:
  - it has 2 or 3 segments;
  - no segment is empty, `.` or `..`;
  - no segment contains `/`, `\` or control characters;
  - its total length is at most 512.

  The URL is then re-encoded. Anything else is skipped as malformed.

The index:
- It is parsed one line at a time:
  `- [<name>](./<path>) by <source>[ on <rig>]`.
- Malformed lines are skipped, and the count of skipped lines is logged once.
- Size limits: the index may be at most 5 MB; a correction at most 64 KB (the
  existing parser limit).
- It is cached in the app's Caches directory with its ETag. A refresh uses
  `If-None-Match`, at most once every 24 h, and only when the user opens a
  search.
- If parsing fails, the last good index is kept.
- With no network and no cache, the search shows "Search needs a connection
  once" and the import options stay available.

Search:
- Search runs locally and off the main thread.
- Words in the query are matched case- and diacritic-insensitively against the
  model name, and every word must match.
- Results are ranked by:
  1. an exact name match;
  2. a name that starts with the query;
  3. everything else, in index order;

  with at most 50 results.
- Searching is debounced to 150 ms and is cancellable (latest wins, using the
  existing coalescer).

Network rules:
- HTTPS only, ATS left on.
- A 15 s timeout.
- No cookies; an ephemeral `URLSession`.
- A User-Agent of `Timbre/<version>` with no personal data.

**Find UI.**
- The search field sits at the top of Find, with the results list below it.
  The import options stay underneath, under the heading "Or bring your own".
- A result row shows the model, then "<source> · <rig>" in secondary text.
- Tapping a row downloads the file (with a spinner, and cancellable) and shows
  `ImportPreview`, filled in with the model, the source as "AutoEq · <source>"
  and the rig.
- Settings > "AutoEq search" defaults to on. When it is off, the field is
  hidden and no request is made.
- About lists the AutoEq credit with links and every source seen in the cached
  index.

**New-device prompt.**
- A new global key, `offerCorrectionForNewDevices` (bool, default YES), with
  the app as its only writer.
- SpringBoard: when `recordSeenDeviceId:` reports a new device that is not the
  speaker or a call route and the setting is on, post a local notification for
  the app's bundle id.
  - It uses `-[UNUserNotificationCenter initWithBundleIdentifier:]`, a private
    API, behind `respondsToSelector:` checks, and fails silently with one log
    line.
  - Title: "Find a correction for <name>?". Body: "Timbre can look up a
    measured fix for these headphones."
  - It opens `timbre://find?q=<percent-encoded name>`.
  - It only sends a notification if the app was granted notification
    permission.
- The app:
  - asks for notification permission the first time the user turns the setting
    on, or on first launch through a non-modal card ("Get notified when new
    headphones connect", with Allow and Not now);
  - handles `timbre://find?q=` by opening Find with the query filled in;
  - shows an EQ-tab banner while the playing output has no correction, isn't
    the speaker, and hasn't been dismissed. The banner says "No correction for
    <name> yet. Find one" and has a close button. Dismissals are stored per
    device in the app's own UserDefaults, not in the shared domain.
- Battery: this is event-driven only. It does work on the first connection of
  a device and nothing else.

**Release readiness (in the repo).**
- `LICENSE` (MIT, owner "twomee") and `CONTRIBUTING.md`.
- README rewritten for users. It covers:
  - install;
  - screenshots;
  - supported versions, as tested on iOS 17.1.1 Dopamine;
  - known limitations: the open settings channel and the AutoEq data notice;
  - credits.
- `control`:
  - Name "Timbre EQ";
  - Version `1.0.0`;
  - Maintainer and Author "twomee <twomee@users.noreply.github.com>";
  - Depiction and homepage URLs pointing at the future public repo.
- The Sileo/Zebra repo is a CI workflow on tag `v*`. It builds the .deb, makes
  `Packages`, `Packages.bz2`, `Packages.xz` and `Release`, and publishes them
  to a `gh-pages` branch. The workflow and scripts are written and tested
  locally against a dry run. They only run once the repo is public and Pages
  is enabled.
- `docs/release/autoeq-courtesy-issue.md`: the drafted issue text.
- `docs/release/name-check.md`: the "Timbre" name check from spec §5.8
  blocker 3, covering a Sileo/Zebra default-repo search and a USPTO search
  for audio software. It records results with dates and sources.
- `docs/release/checklist.md`: the release blockers. The device checklist, a
  community beta on iOS 15/16 and another 17.x, the name check and the
  courtesy issue each get an owner and a status.

**Outward actions (owner's go-ahead each time; never done by a task).**
1. Make the repo public and rename it GlobalEQ → Timbre.
2. Enable GitHub Pages.
3. Post the courtesy issue.
4. Push the tag `v1.0.0`.

## Version

`1.0.0~beta1` while in testing; `1.0.0` at the tag.

## Left to the builder

The SwiftUI layout of search, the banner and the permission card. The exact
log wording. Helper names.

# Timbre plan 4: AutoEq search, new-device prompt, release readiness

> **Superseded in part.** The EQ-tab banner described here was removed during
> implementation: it duplicated the empty CORRECTION row, which now opens Find
> with the headphones' name filled in. The new-device notification remains,
> for USB and Bluetooth outputs only. The shipped behaviour is in
> `docs/ARCHITECTURE.md` and `docs/STORE.md`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Search AutoEq inside Find, offer a correction when new headphones connect, and prepare everything in the repo for the public open-source 1.0.

**Architecture:**
- **AutoEq client.** It is pure TimbreKit logic behind a `Fetching` protocol:
  - path validation;
  - the index parser;
  - an ETag cache policy;
  - search.

  The live `URLSession` fetcher is a thin adapter in `Live/`.
- **New-device notification.** SpringBoard posts it with a guarded private API, using the store's existing "is new" signal.
- **Release prep.** It is files only. Anything outward-facing is left to the owner.

**Tech Stack:** As before: TimbreKit SwiftPM with XCTest, a Theos SwiftUI app, ObjC in the SpringBoard tweak, GitHub Actions. Python 3 for the repo-index script (stdlib only).

**Spec:** `docs/superpowers/specs/2026-12-14-timbre-autoeq-release-design.md`. It holds the decisions and exact values. The main spec, `docs/superpowers/specs/2026-12-12-globaleq-app-design.md`, still applies wherever this one says nothing.

**Branch:** `feat/timbre-autoeq`, cut from `main`.

## Global Constraints

- Everything in plan 3 and the feedback plan still holds. That means:
  - rootless, with the ABI check;
  - 24 filters;
  - event-driven only;
  - a non-modal status line, where the only modals are destructive confirmations;
  - iOS 15.0;
  - dark only;
  - the palette: accent `#2F6BFF`, secondary `#22E4F0`;
  - three entitlements;
  - a single writer (the app writes everything except `seen.*`);
  - TimbreKit coverage at or above 80 % on the CI file set.
- **Network.**
  - The base URL is exactly `https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/`.
  - Only `INDEX.md` and `<path>/<last path segment> ParametricEQ.txt` are fetched.
  - Requests use an ephemeral `URLSession`, a 15 s timeout, no cookies, and the User-Agent `Timbre/<CFBundleShortVersionString>`.
  - App Transport Security stays at its defaults.
- **Limits.**
  - The index may be at most 5 MB (5 × 1024 × 1024 bytes). The limit is checked from `Content-Length` when present, and always while streaming or reading.
  - A correction may be at most 64 KB (65536 bytes).
  - At most 50 search results are returned.
  - Search is debounced by 150 ms.
  - The index is refreshed at most once every 24 h.
- **Path validation.**
  - Percent-decode the path first, then require all of the following:
    - 2 or 3 segments after removing the leading `./`;
    - no segment empty, `.` or `..`;
    - no `/`, `\` or control character inside a segment;
    - a decoded length of at most 512.
  - Re-encode each segment with `.urlPathAllowed` minus `/`.
- **No third-party data in the repo.** Test fixtures are synthetic files in the AutoEq format.
- **Credits.**
  - Each result row shows `<source>` (and ` · <rig>` when present).
  - An applied correction stores `source` = `AutoEq · <source>`, plus `rig` and `model`.
  - Settings > About lists AutoEq (MIT, with a link) and every source in the cached index.
- **Settings.**
  - "AutoEq search" is a bool. It is app-local, in `UserDefaults.standard`, not the shared domain, and defaults to on. When it is off, nothing is fetched.
  - `offerCorrectionForNewDevices` is a shared-domain global, defaulting to YES, and only the app writes it.
- **Deep link.** `timbre://find?q=<text>` opens Find with the query filled in. The query is capped at 128 characters.
- **Version.** `control` reads `Version: 1.0.0~beta1`.

## Review Focus

1. **A malicious or broken index line**, such as `../../`, an encoded `%2F`, a 10 KB name, or a line with no link. It must be skipped, never fetched outside the base URL, and never crash.
2. **Offline or failing network.**
   - First open with no network shows the "needs a connection once" message.
   - With a cache, search still works.
   - A 304 response keeps the cache.
   - A 5xx or a truncated body keeps the last good index.
3. **A slow download, then another result tapped.** Only the latest preview shows, and the earlier download is cancelled.
4. **The notification API is missing or denied on a given iOS version.** Nothing breaks, nothing is retried in a loop, and there is one log line.
5. **The banner for a device that already has a correction, or that the user dismissed.** It never shows, including after a relaunch.

---

### Task 1: AutoEq client logic (TimbreKit)

**Files:**
- Create:
  - `TimbreKit/Sources/TimbreKit/AutoEq/AutoEqPath.swift`
  - `AutoEqIndex.swift`
  - `AutoEqSearch.swift`
  - `AutoEqClient.swift`
  - `Fetching.swift`
- Create:
  - `TimbreKit/Sources/TimbreKit/Live/URLSessionFetcher.swift`
  - `Live/FileIndexCache.swift`
- Test: `TimbreKit/Tests/TimbreKitTests/AutoEq*.swift`, with synthetic fixtures inline or under `Tests/Fixtures/`.

**Interfaces (Produces):**
- `struct AutoEqEntry: Equatable { let name: String; let source: String; let rig: String?; let path: [String] }`
- `enum AutoEqPath { static func validate(_ raw: String) -> [String]?; static func correctionURL(base: URL, path: [String]) -> URL }`
- `enum AutoEqIndex { static func parse(_ data: Data) -> (entries: [AutoEqEntry], skipped: Int) }`
- `enum AutoEqSearch { static func search(_ query: String, in entries: [AutoEqEntry], limit: Int = 50) -> [AutoEqEntry] }`
- `protocol Fetching { func fetch(_ url: URL, etag: String?, maxBytes: Int) async throws -> FetchResult }`, where:
  - `enum FetchResult { case notModified, data(Data, etag: String?) }`
  - errors are `FetchError.tooLarge`, `.http(Int)` and `.network`.
- `protocol IndexCaching { func load() -> (data: Data, etag: String?, fetchedAt: Date)?; func save(_ data: Data, etag: String?, at: Date) }`
- `actor AutoEqClient`, initialized with `init(fetcher:cache:clock:)`:
  - `func entries(refreshIfOlderThan: TimeInterval = 86400) async -> AutoEqIndexState`, where `enum AutoEqIndexState { case ready([AutoEqEntry]), needsConnection, failed(String) }`;
  - `func correction(for: AutoEqEntry) async throws -> ParsedCorrection`, which reuses `ParametricEQParser`.

- [ ] **Step 1: Write the failing tests.**
  - `testValidatePathRejectsTraversalAndEncodedSlash`: rejects `./a/../b`, `./a/%2E%2E/b`, `./a%2Fb/c`, `./a`, an empty segment, and anything longer than 512.
  - `testValidatePathAcceptsTwoAndThreeSegments`.
  - `testCorrectionURLEncodesSpaces`: `["crinacle","711 in-ear","1Custom SA02"]` gives `…/results/crinacle/711%20in-ear/1Custom%20SA02/1Custom%20SA02%20ParametricEQ.txt`.
  - `testParseIndexLines`: covers a line with a rig, one without, a malformed one (skipped and counted), and CRLF line endings.
  - `testSearchRanksExactThenPrefixThenRest`.
  - `testSearchAllWordsCaseAndDiacriticInsensitive`.
  - `testSearchCapsAt50`.
  - `testClientUsesCacheWhenFresh`: no fetch within 24 h.
  - `testClientSendsETagAndKeepsCacheOn304`.
  - `testClientKeepsLastGoodOnHTTPErrorOrUnparseable`.
  - `testClientNeedsConnectionWithoutCache`.
  - `testCorrectionRejectsOver64KB`.
  - `testIndexRejectsOver5MB`.
- [ ] **Step 2: Run the tests and see them fail.**
  - Run: `swift test --filter AutoEq`
  - Expected: they FAIL to compile.
- [ ] **Step 3: Implement.**
  - `URLSessionFetcher` uses an ephemeral configuration with `httpShouldSetCookies = false`, a 15 s timeout and the User-Agent from the constraints. It enforces `maxBytes` while reading.
  - `FileIndexCache` writes the index and its ETag and date into `Caches/com.timbreeq.app/autoeq/` atomically, with file protection set to complete-until-first-auth.
- [ ] **Step 4: Run all gates.**
  - `swift test --enable-code-coverage` (at or above 80 %)
  - `./scripts/lint.sh`
- [ ] **Step 5: Commit.**

### Task 2: Search in Find, settings, About credits

**Files:**
- Modify: `App/Sources/Find/FindView.swift`
- Create:
  - `App/Sources/Find/SearchResults.swift`
  - `TimbreKit/Sources/TimbreKit/FindModel.swift`
- Modify:
  - `App/Sources/Settings/SettingsView.swift`
  - `App/Sources/Settings/AboutView.swift`
  - `App/Sources/RootView.swift` and `TimbreApp.swift` (the `timbre://find?q=` route)
  - `RootTab.swift`
- Test:
  - `TimbreKit/Tests/TimbreKitTests/FindModelTests.swift`
  - `RootTabTests`

**Interfaces:**
- Consumes: Task 1.
- Produces:
  - `@MainActor final class FindModel: ObservableObject`, with:
    - `query: String`
    - `results: [AutoEqEntry]`
    - `state` (idle, loading, ready, needsConnection, failed)
    - `searchEnabled: Bool`
    - `func select(_ entry: AutoEqEntry)`, which publishes `preview: (ParsedCorrection, AutoEqEntry)?` and cancels any earlier download
    - `sourcesForCredits: [String]`
  - `RootTab(url:)` also returns a find query for `timbre://find?q=`.

- [ ] **Step 1: Write the failing tests.**
  - `testQueryDebouncedAndLatestWins`
  - `testSelectCancelsEarlierDownload` (Review Focus 3)
  - `testSearchDisabledMakesNoRequests`
  - `testPreviewCarriesAutoEqSourceAndRig`: the source is "AutoEq · crinacle"
  - `testDeepLinkFindQueryParsedAndCapped`
- [ ] **Step 2: Run them and confirm they FAIL.**
- [ ] **Step 3: Implement.**
  - The search field goes at the top of Find, with results underneath. The existing import section follows under "Or bring your own".
  - A row shows the model, then the source and rig.
  - Selecting a result shows a spinner, then `ImportPreview`, prefilled. Apply works as it does today.
  - Settings gets an "AutoEq search" toggle with the footer "Looks up corrections on AutoEq's GitHub. Nothing is sent but the file names."
  - About gets an AutoEq credit (MIT, with a link to the repo) and a list of every source in the cached index, plus a one-line data notice: "Measurement data belongs to its sources; Timbre fetches it on request and never redistributes it."
- [ ] **Step 4: Run all the gates and the simulator check.**
  - Gates: make, objc, swift, lint, package.
  - Simulator: search "HD 800", open a result, preview it and apply it. The simulator has network access. Take a screenshot.
  - Push and wait for CI to pass.
- [ ] **Step 5: Commit.**

### Task 3: New-device prompt

**Files:**
- Modify:
  - `Tweak/TMBRouteWatcher.m`
  - `Shared/TMBStore.{h,m}` (the `offerCorrectionForNewDevices` getter and setter)
- Create: `Tweak/TMBNewDeviceNotifier.{h,m}`
- Modify:
  - the app's Settings (the toggle, plus a permission request the first time it is turned on)
  - the EQ tab banner (`App/Sources/EQ/NewDeviceBanner.swift`)
  - TimbreKit AppModel and the store adapter
  - `docs/STORE.md`
  - the device checklist
- Test:
  - `tests/objc/TMBRouteWatcherTests.m`
  - `tests/objc/TMBStoreTests.m`
  - `TimbreKit/Tests/TimbreKitTests/NewDeviceBannerTests.swift`

**Interfaces (Produces):**
- `+[TMBNewDeviceNotifier offerCorrectionForOutput:(TMBOutput *)output store:(TMBStore *)store poster:(id<TMBNotificationPosting>)poster`. It is called by the route watcher only when `recordSeenDeviceId` returns YES. It does nothing for the speaker, for call routes, or when the setting is off.
- `@protocol TMBNotificationPosting`, with `- (void)postTitle:(NSString *)t body:(NSString *)b url:(NSURL *)u identifier:(NSString *)i`. The live poster uses `UNUserNotificationCenter initWithBundleIdentifier:@"com.timbreeq.app"`, guarded by `respondsToSelector:`. It checks `getNotificationSettings` for authorization before adding the request, and logs once on any failure. The identifier is `com.timbreeq.newdevice.<deviceId>`, so a repeat replaces the earlier one.
- `AppModel.showsNewDeviceBanner: Bool` and `AppModel.dismissNewDeviceBanner()`. Dismissals are stored in an injected app-local store keyed by deviceId.

- [ ] **Step 1: Write the failing tests.**
  - ObjC:
    - `testNotifiesOnlyNewNonSpeakerWhenOn`
    - `testNoNotifyWhenOffOrCallRoute`
    - `testNotificationURLEncodesName`, where `KZ ZSN & Co` becomes `timbre://find?q=KZ%20ZSN%20%26%20Co`
    - `testOfferSettingRoundTripsDefaultYes`
  - Swift:
    - `testBannerHiddenWithCorrectionSpeakerOrDismissed`
    - `testBannerDismissPersists`
    - `testBannerOpensFindWithName`
- [ ] **Step 2: Run them and confirm they FAIL.**
- [ ] **Step 3: Implement.**
  - Add the `UserNotifications` framework to the tweak's Makefile.
  - The app asks for notification permission the first time the "Offer a correction for new headphones" toggle is turned on. On the first launch, it shows a non-modal card in Settings with "Allow" and "Not now". It never shows an alert on its own.
- [ ] **Step 4: Run all gates and push to CI.** Add these to the device checklist:
  - the notification appears for a new USB adapter and opens Find with the name filled in;
  - nothing appears for a device seen before.
- [ ] **Step 5: Commit.**

### Task 4: Release readiness (repo files only)

**Files:**
- Create:
  - `LICENSE` (MIT, "Copyright (c) 2026 twomee")
  - `CONTRIBUTING.md`
  - `docs/release/autoeq-courtesy-issue.md`
  - `docs/release/name-check.md`
  - `docs/release/checklist.md`
  - `scripts/make_repo_index.py`
  - `.github/workflows/release.yml`
- Modify:
  - `README.md` (written for users)
  - `control` (Name "Timbre EQ", Version `1.0.0~beta1`, Maintainer and Author `twomee <twomee@users.noreply.github.com>`, Depiction and Homepage `https://github.com/twomee/Timbre`)
  - `docs/ARCHITECTURE.md` (the AutoEq client and the notifier)
  - `.github/workflows/ci.yml` (run the repo-index script's tests)
- Test: `tests/python/test_make_repo_index.py` (stdlib `unittest`, run in CI)

**Interfaces (Produces):**
- `scripts/make_repo_index.py <debs_dir> <out_dir>` writes:
  - `Packages`, made from each .deb's control fields plus `Filename`, `Size`, `MD5sum`, `SHA256`;
  - `Packages.bz2` and `Packages.xz`;
  - `Release`, with Origin and Label "Timbre", Suite "stable", Codename "ios", Architectures "iphoneos-arm64", and the hashes and sizes of the Packages files.

  It reads .deb control data with `dpkg-deb -f`. If that isn't available, it falls back to a pure-Python `ar` and tar reader, so tests run on Linux CI.
- `release.yml` runs on a `v*` tag push. It builds the package (the same steps as CI), runs the script, and publishes `debs/` plus the index files to the `gh-pages` branch using `peaceiris/actions-gh-pages` pinned to a SHA.
  - It needs `contents: write`.
  - It refuses to run if the repo is private: `if: github.event.repository.private == false`.

- [ ] **Step 1: Write the failing tests.**
  - `test_packages_fields_and_hashes`, using a tiny synthetic .deb built in the test with `ar` and tar.
  - `test_release_lists_compressed_hashes`.
  - `test_skips_non_deb_files`.
- [ ] **Step 2: Run them and confirm they FAIL.**
- [ ] **Step 3: Implement and write the docs.**
  - **The courtesy issue.** It is a polite heads-up, not a request. It covers:
    - what Timbre does;
    - that it fetches one file per user action, straight from GitHub;
    - that nothing is redistributed;
    - how sources are credited;
    - that the app is free and MIT;
    - that the owner will turn search off on request.
  - **Name check.** Do the actual searches with the web tools you have and record what you find, with the date and URL:
    - Sileo and Zebra default repos: Chariz, Havoc, BigBoss, Procursus;
    - the Canister search at https://canister.me;
    - USPTO trademark search for "Timbre" in class 9 software for audio.

    If a search can't be done, write "not checked" and the reason. Don't guess.
  - **Release checklist.** Each release blocker gets an owner and a status. It ends with "Outward actions (owner only)":
    1. make the repo public and rename it to Timbre;
    2. enable Pages on `gh-pages`;
    3. post the courtesy issue;
    4. push the tag `v1.0.0` after setting `control` to `1.0.0`.
  - **README.** Written for users:
    - install, by adding the repo URL to Sileo;
    - a respring after installing;
    - screenshots, taken from the simulator and stored under `docs/images/`, each under 500 KB;
    - features;
    - "Tested on iOS 17.1.1 (Dopamine, iPhone 15 Pro)";
    - known limitations;
    - AutoEq data notice and credits;
    - a build-from-source section.
- [ ] **Step 4: Run all gates and push to CI.**
  - Also run `act` or a local dry run: run the script against `dist/` and check the output by hand.
  - `release.yml` must pass `actionlint` if it's available; otherwise do a YAML parse check.
- [ ] **Step 5: Commit.**

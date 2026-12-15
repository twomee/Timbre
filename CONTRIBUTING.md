# Contributing to Timbre

Thanks for helping. Bug reports, device reports and pull requests are all
welcome. Timbre is MIT licensed (see [LICENSE](LICENSE)); by contributing you
agree that your contribution is released under the same licence.

## Where things are

| Folder | What |
|---|---|
| `Shared/` | the engine in plain C (filters, wire format, policy) and the Objective-C store and publisher; host-tested |
| `Tweak/` | the only CoreAudio / Logos code: hooks in `audiomxd` / `mediaserverd`, the SpringBoard route watcher and new-device notifier |
| `TimbreKit/` | the app's logic as a Swift package (state, curve math, import, AutoEq search) |
| `App/` | the SwiftUI views and the Theos app build |
| `tests/` | C tests (`tests/*.c`), Objective-C store tests (`tests/objc`), Python tests (`tests/python`) |
| `scripts/` | lint, local CI, ABI and single-writer checks, the repo-index builder |
| `docs/` | [architecture](docs/ARCHITECTURE.md), [store schema](docs/STORE.md), [ADRs](docs/adr), [release](docs/release) |

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) first: it explains why the
EQ lives in the audio server, and the realtime rules for the render path.

## Building

You need a Mac with Xcode (the app builds against Xcode's iOS SDK) and
[Theos](https://theos.dev).

```bash
export THEOS=~/theos
# CI uses Theos' 16.5 SDK. Without it, any iOS SDK works: the tweak links
# public frameworks only, and the app always uses Xcode's own SDK.
make package FINALPACKAGE=1 TARGET=iphone:clang:$(xcrun --sdk iphoneos --show-sdk-version):15.0 \
  SYSROOT=$(xcrun --sdk iphoneos --show-sdk-path)
```

The package lands in `packages/`. **Build on macOS only.** The audio daemons
are arm64e, and only Apple clang emits the arm64e ABI that iOS loads; a
Linux-built dylib is silently refused and the EQ never loads.
`scripts/check_arm64e_abi.py` detects this.

### Building without AutoEq search

`make package AUTOEQ_SEARCH=0 ...` builds Timbre with no AutoEq search at all.
It is the owner's switch in case AutoEq or a measurement source asks for
search to go (see [the courtesy issue](docs/release/autoeq-courtesy-issue.md)):

- the app is compiled with `TIMBRE_NO_AUTOEQ_SEARCH`: it makes no AutoEq
  client, and the network adapters (`URLSessionFetcher`, `FileIndexCache`) are
  left out of the binary, so it cannot fetch anything;
- Settings hides "AutoEq search", the new-headphones offer and the list of
  measurement sources; Find shows only "Import a ParametricEQ.txt file" and
  "Paste text", and the CORRECTION row still opens it;
- the SpringBoard notifier never offers a correction, and the private
  UserNotifications poster is not compiled in.

The shipped flavour is one line: `AUTOEQ_SEARCH: "1"` in the `env` of the
`build` job in `.github/workflows/ci.yml` (the release reuses that job).
Locally, `AUTOEQ_SEARCH=0 scripts/ci-local.sh build` builds and checks the
package that way. Either way the other flavour is built too, and
`scripts/check_autoeq_linkage.sh` checks each app: with search it must link
`NSURLSession`, without search it must not. So the switch keeps working.

The version shown in About and sent in the AutoEq User-Agent comes from
`control` (App/Makefile writes it into the built Info.plist); change it only
there.

If packaging stops with `exec of lzma -c9 failed: Bad CPU type`, an x86_64
`lzma` is first on `PATH` on an Apple-silicon Mac without Rosetta: put the
native one first (`PATH=/opt/homebrew/bin:$PATH make package ...`).

## Tests and checks

```bash
make test                  # C engine tests (Linux or macOS, no SDK needed)
make -C tests sanitize     # the same under ASan/UBSan
make coverage              # coverage gate, Shared/ >= 80 %
make objc-test             # the Objective-C store and publisher
swift test --enable-code-coverage   # TimbreKit, >= 80 %
python3 -m unittest discover -s tests/python   # the release helper scripts
make lint                  # pre-commit: clang-format, ruff, swift-format, gitleaks
```

`scripts/ci-local.sh` runs every CI job on your Mac
(`scripts/ci-local.sh lint test swift build security`, or name only some).
Please run it before opening a pull request.

Install the hooks once so they run on every commit:

```bash
pip install pre-commit && pre-commit install
```

## Pull requests

- Branch from `main`; keep one change per pull request.
- Add or update tests with the change. Logic belongs in `Shared/` or
  `TimbreKit/`, where it can be tested off the device; the hooks and views stay
  thin.
- The render path (`geq_stream`, `geq_chain`, `geq_xfade`) must not allocate,
  lock or log. See "Realtime rules" in the architecture doc.
- Only the app writes settings; SpringBoard writes `seen.*` only
  (`scripts/check_single_writer.py` enforces it).
- Never commit measurement data from AutoEq or anyone else. Test fixtures are
  synthetic (see "AutoEq data" in the README).
- CI (lint, tests, Swift, the macOS package build) must pass.

## Testing on a device

1. Install the package (see the README) and respring.
2. In the app, Settings: turn on **Verbose logging**.
3. Play music and watch the log from a terminal on the phone:
   ```bash
   oslog --process audiomxd | grep Timbre
   ```
   You should see `Timbre loaded` and lines like
   `unit 0x… bus 0 type aumx/… role 1 kind 1 rate 48000`.
4. Pick Bass Reducer in the app: the bass should clearly drop.

If you hear no effect, set Settings > Advanced > Target to `Mixer`, then
`Output`. If it sounds doubled, turn off one daemon there. Please include the
verbose lines, your iOS version, device and jailbreak in the report.

## Releasing

Maintainers only: see [docs/release/checklist.md](docs/release/checklist.md).
A `v*` tag runs `.github/workflows/release.yml`, which rebuilds, checks and
attaches the .deb to a GitHub Release. The Sileo source at
https://twomee.github.io/ (repo
[twomee/twomee.github.io](https://github.com/twomee/twomee.github.io)) pulls
it from there.

# Timbre

System-wide parametric equalizer for rootless jailbreaks (Dopamine on iOS 15–17,
built for and targeting iPhone 15 Pro / iOS 17.1.1).
Affects every app because it filters audio inside the system audio server
(`audiomxd` / `mediaserverd`). Edit the sound in the **Timbre** app; changes apply live.

* The Timbre app: an EQ screen you drag, Find (import an AutoEq `ParametricEQ.txt` or paste its text as a correction), Outputs and Settings
* Parametric filters, up to 24, with an auto preamp that prevents clipping when boosting
* Built-in sounds and your own saved sounds
* Per-device EQ that follows the playing output (AirPods, wired, USB, speaker); the speaker starts with the EQ off
* Several headphones on one adapter: a USB-C to 3.5 mm adapter (or a wired or other output) is one output whatever is plugged into it, so name your earphones and pick the one you are using from **Listening on:** on the EQ tab. Each keeps its own Sound and correction, and the last choice is remembered
* Check my setup: tells you in plain words whether the EQ is applied, and shows an upper bound of its CPU share

Every setting is in the app; there is no Settings → Timbre pane. If the app
ever fails to open, touch and hold its icon on the Home Screen and choose
**Turn EQ off** (or **Turn EQ on**). Removing the package in Sileo always
works too.

Design and rationale: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md),
[docs/adr/0001-hook-audio-server.md](docs/adr/0001-hook-audio-server.md),
[docs/adr/0003-app-build-and-shared-engine.md](docs/adr/0003-app-build-and-shared-engine.md),
[docs/adr/0004-app-is-the-only-settings-ui.md](docs/adr/0004-app-is-the-only-settings-ui.md).

## Getting the .deb

Use the build from CI (`ci` workflow → artifact `Timbre-rootless`). It is
built on macOS because the daemons are arm64e and only Apple clang emits the
arm64e ABI that iOS loads. **Do not install a package built on Linux**: its
arm64e slice is rejected and the tweak silently never loads
(`scripts/check_arm64e_abi.py` detects this).

Building on a Mac with [Theos](https://theos.dev):

```bash
export THEOS=~/theos
# CI uses Theos' 16.5 SDK. Without it, any iOS SDK works: the tweak links
# public frameworks only (no patched SDK is needed since the Settings pane
# was removed), and the app always uses Xcode's own SDK.
make package FINALPACKAGE=1 TARGET=iphone:clang:$(xcrun --sdk iphoneos --show-sdk-version):15.0 \
  SYSROOT=$(xcrun --sdk iphoneos --show-sdk-path)
python3 scripts/check_arm64e_abi.py .theos/_/var/jb/Library/MobileSubstrate/DynamicLibraries/Timbre.dylib
```

If packaging stops with `exec of lzma -c9 failed: Bad CPU type`, an x86_64
`lzma` is first on `PATH` on an Apple-silicon Mac without Rosetta: put the
native one first (`PATH=/opt/homebrew/bin:$PATH make package ...`).

## Install

1. Copy the `.deb` to the phone and open it with Sileo (or `dpkg -i`).
2. The post-install script restarts `audiomxd` and `mediaserverd` (audio drops for ~1 s).
3. **Respring after installing or upgrading.** SpringBoard keeps the old store
   code loaded until it restarts, so an upgrade without a respring still
   resolves headphones and new-device defaults the old way.
4. Open the Timbre app (it appears on the home screen) and pick a sound.
   The master switch is at the top of the app's Settings tab.

## Verifying on the device

1. In the Timbre app, Settings tab: enable **Verbose logging**.
2. Play music, then from a terminal on the phone (or Console.app on a Mac):
   ```bash
   oslog --process audiomxd | grep Timbre
   ```
   You should see `Timbre loaded` and lines like
   `unit 0x… bus 0 type aumx/… role 1 kind 1 rate 48000`.
3. In the app, pick Bass Reducer: bass should clearly drop.

If you hear **no** effect: in the app's Settings tab, under Advanced, set Target to `Mixer`, then `Output`. If the effect
sounds **doubled**: turn off one daemon there (`Process mediaserverd`). Please report
the verbose lines; they tell exactly which unit carries the mix on your firmware.

## Development

```bash
make test        # host unit tests (Linux/macOS, no SDK needed)
make -C tests sanitize   # same tests under ASan/UBSan
make coverage    # coverage gate, Shared/ >= 80%
make objc-test   # the Objective-C store and publisher tests
swift test --enable-code-coverage   # TimbreKit (the app logic), >= 80 %
make lint        # pre-commit: clang-format, ruff, gitleaks
pip install pre-commit && pre-commit install   # run hooks on every commit
```

The app (`App/`, SwiftUI) is built by Theos with `application.mk`. It is
arm64 only and builds against Xcode's iOS SDK (it needs Xcode). Its logic lives in `TimbreKit/`, a Swift package that also
builds the engine and the store from `Shared/` through symlinks. See
[ADR 0003](docs/adr/0003-app-build-and-shared-engine.md).

## Uninstall

Remove in Sileo. The post-remove script restarts the audio daemons.

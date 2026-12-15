<p align="center">
  <img src="App/Resources/AppIcon60x60@3x.png" width="128" alt="Timbre icon: an EQ curve in blue and cyan on a dark background">
</p>

<h1 align="center">Timbre</h1>

A system-wide parametric equalizer for rootless jailbroken iPhones. Timbre
filters audio inside the system audio server, so every app is affected: music,
video, games, the browser. You shape the sound in the **Timbre** app and
changes apply live.

Free and open source under the [MIT licence](LICENSE).

**Install:** add the source **`https://twomee.github.io/`** in Sileo or Zebra,
then install **Timbre EQ** ([step by step](#install)). On the iPhone, open
[twomee.github.io](https://twomee.github.io/) and tap **Add to Sileo** or
**Add to Zebra** to add it in one tap.

<p>
  <img src="docs/screenshots/eq.png" width="200" alt="The EQ tab: a USB DAC with an AutoEq correction applied, its curve and the Sound row">
  <img src="docs/screenshots/find-search.png" width="200" alt="Find: AutoEq search results for HD 800, each with its measurement source">
  <img src="docs/screenshots/outputs.png" width="200" alt="Outputs: the connected DAC with its correction, and a remembered USB-C adapter">
  <img src="docs/screenshots/settings.png" width="200" alt="Settings: the master switch, auto preamp, AutoEq search and the new-headphones offer">
</p>

## Requirements

- A **rootless** jailbreak (for example Dopamine or palera1n rootless).
- iOS 15 or later, on an arm64 / arm64e iPhone.
- ElleKit (or another substrate the jailbreak provides).

Tested on iOS 17.1.1 (Dopamine, iPhone 15 Pro). Other versions should work;
please report how it goes on yours.

## Install

1. In Sileo (or Zebra), add this source:

   ```
   https://twomee.github.io/
   ```

   In Sileo: Sources > +, paste the address, Add Source. Or open
   [twomee.github.io](https://twomee.github.io/) on the iPhone and tap
   **Add to Sileo**. The same source lists all of twomee's tweaks.
2. Search for **Timbre EQ** and install it. Installing restarts the audio
   daemons, so sound drops for about a second.
3. **Respring** after installing or upgrading.
4. Open the **Timbre** app from the Home Screen and pick a sound.

## Features

- **An EQ you drag.** Up to 24 parametric filters on a curve you edit with
  your finger, with an auto preamp that keeps boosts from clipping.
- **Sounds.** Built-in sounds and your own saved ones.
- **Per-device EQ.** Each output (AirPods, wired, USB, Bluetooth, speaker)
  keeps its own sound and correction, and Timbre follows the one that is
  playing. The speaker starts with the EQ off.
- **Several headphones on one adapter.** A USB-C to 3.5 mm adapter is one
  output whatever is plugged in, so name your earphones and pick the one you
  are using under **Listening on:** on the EQ tab.
- **Find a correction.** Search AutoEq's measurements by headphone model,
  preview the correction and apply it. Or import an AutoEq
  `ParametricEQ.txt` file, or paste its text. To try another measurement of
  the same headphones, tap the **CORRECTION** row > **Replace from Find**:
  the search starts with the model you have now.
- **New headphones.** The first time new USB or Bluetooth headphones connect,
  Timbre can send a notification offering to find a correction for them (you
  can turn this off in Settings). It needs notification permission, which you
  give with **Allow** in Settings > Find. Headphones that connected before
  that never get the notification, but their empty **CORRECTION** row on the
  EQ tab still opens Find with their name filled in. On a USB-C adapter the
  search starts empty until you name your headphones under **Listening on:**,
  because the adapter's own name ("USB-C to 3.5mm") is not your headphones'.
- **Check my setup.** Tells you in plain words whether the EQ is applied, and
  shows an upper bound of its CPU share.

## AutoEq data and credits

Headphone corrections come from the [AutoEq](https://github.com/jaakkopasanen/AutoEq)
project by Jaakko Pasanen. AutoEq's code is MIT licensed; the measurements
belong to their sources.

- Timbre does **not** include, mirror or host any AutoEq data. When you search,
  the app downloads AutoEq's index straight from AutoEq's GitHub to your phone
  (a good copy is refreshed at most once a day; after a failed attempt, opening
  Find retries it, at most once every 5 minutes while the app keeps running),
  and when you choose a result it
  downloads that one correction file. Nothing else is sent: no account, no analytics.
- Every search result and every applied correction names its measurement
  source (and rig, when there is one). Settings > About Timbre lists every
  source.
- Settings > **AutoEq search** turns this off completely: nothing is fetched,
  and importing a file or pasting text still works.
- Timbre is not affiliated with AutoEq or with any measurement source.

## Troubleshooting

- **Check my setup.** Settings > Check my setup asks the audio daemons how
  they are doing and says what to try.
- **No effect.** Respring once after installing. Then in Settings > Advanced,
  set where Timbre processes audio to `Mixer`, then `Output`.
- **The effect sounds doubled.** In Settings > Advanced, turn off one of the
  two audio processes.
- **Safe mode: turn the EQ off without the app.** If the app ever fails to
  open, touch and hold its icon on the Home Screen and choose **Turn EQ off**
  (or **Turn EQ on**). With the EQ off, every output passes through untouched.
  If your jailbreak's own safe mode is active, tweaks do not load and Timbre
  does nothing until you leave it.
- **Still stuck?** Remove the package in Sileo: that always works. Please open
  an issue with your iOS version, device and jailbreak; the steps for verbose
  logs are in [CONTRIBUTING.md](CONTRIBUTING.md#testing-on-a-device).

## Known limitations

- **The settings channel is open.** The app talks to the audio daemons over an
  unauthenticated system notification channel, so another installed app could
  change or turn off the EQ. It cannot do anything the app itself could not
  (every value is clamped); see the threat model in
  [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- **Rootless only**, and iOS 15 or later.
- **Calls are not equalized.** Phone and Bluetooth call routes are left alone.
- **AutoEq search needs a connection once.** After the index has been
  downloaded, search works offline; downloading a correction needs a
  connection.

## Uninstall

Remove **Timbre EQ** in Sileo. Removing it restarts the audio daemons, and
sound is back to normal straight away. Respring to finish.

## Building from source

See [CONTRIBUTING.md](CONTRIBUTING.md) for building, tests and how the code is
laid out. Design notes are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and
the [ADRs](docs/adr).

# PausePilot

<p align="center">
  <img src="Assets/PausePilotIcon.svg" alt="PausePilot icon" width="128">
</p>

<p align="center">
  <strong>Music pauses itself while Telegram voice messages play — and resumes right where it left off.</strong>
</p>

<p align="center">
  <a href="#requirements"><img alt="macOS 14.2+" src="https://img.shields.io/badge/macOS-14.2%2B-000000?logo=apple&logoColor=white"></a>
  <a href="Package.swift"><img alt="Swift 6.0" src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white"></a>
  <img alt="Version 1.1.8" src="https://img.shields.io/badge/version-1.1.8-blue">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-green"></a>
</p>

PausePilot is a small macOS menu-bar app. When a voice message starts playing in the
Telegram desktop app, PausePilot pauses whichever music service is actually playing —
[Yandex Music](https://music.yandex.ru/) or [Spotify](https://www.spotify.com/) — and
resumes the same service as soon as the voice message ends. Short Telegram UI sounds,
such as the message-send whoosh, never trigger a pause.

## Features

- **Automatic pause and resume** — only the music service that is currently playing is paused, and only that service is resumed afterwards.
- **Near-instant detection** — Telegram exposes its player controls («Пауза» button and «Позиция воспроизведения» slider) in the macOS accessibility tree while a voice message plays. PausePilot polls that state every 100 ms, so music stops within roughly 0.1–0.2 s of the voice message starting — with no false positives on send/notification sounds.
- **Audio fallback** — when accessibility access is unavailable, a Core Audio process tap on Telegram's output with calibrated RMS heuristics detects voice playback instead.
- **Both major services** — Yandex Music (accessibility button press with a targeted media-key fallback) and Spotify (AppleScript via `tell application id "com.spotify.client"`).
- **Menu-bar only** — no Dock icon, no window clutter. Sensitivity for the audio fallback can be tuned from the popover settings, and a built-in "Проверка паузы" check verifies pause control for both services on demand.
- **Private by design** — everything runs locally. Audio is analyzed in memory only; nothing is recorded, stored, or sent anywhere.

## How it works

```mermaid
flowchart LR
    T[Telegram plays<br/>a voice message] --> D{Detect voice<br/>playback}
    D -->|"Accessibility: «Пауза» button +<br/>position slider visible"| P[Pause the playing<br/>music service]
    D -->|"Fallback: Core Audio<br/>process tap + RMS"| P
    P --> R[Voice message ends]
    R --> S{Player controls<br/>disappear}
    S -->|"~200 ms"| U[Resume the same<br/>music service]
```

1. Every 100 ms, PausePilot checks Telegram's accessibility tree for the active player controls.
2. When they appear, it identifies which music service is actually playing (Spotify reports its own player state; Yandex Music is checked through its process output) and pauses only that one, remembering which service it paused.
3. When the controls disappear, it waits for two consecutive idle polls (~200 ms) and resumes playback in the same service.
4. If accessibility is not available, the fallback detector confirms speech from sustained, speech-level energy in Telegram's audio output. Its threshold defaults to `0.012` RMS (range `0.005...0.03`) and can be adjusted in settings; the accessibility path does not depend on it.

## Requirements

- macOS 14.2 or later (Apple silicon or Intel)
- Telegram desktop app for macOS
- Yandex Music and/or Spotify desktop app
- For building from source: Xcode Command Line Tools with Swift 6 (`swift --version`)

## Installation

### From a release build

1. Download `PausePilot.dmg` from the [Releases](../../releases) page.
2. Open the DMG and drag `PausePilot.app` to your `Applications` folder.
3. Launch PausePilot from the menu bar and grant the permissions described below.

PausePilot is ad-hoc signed but not notarized, so on first launch macOS Gatekeeper may
block it. Right-click the app and choose **Open** once to allow it.

### From source

```bash
git clone https://github.com/hachkaryan/PausePilot.git
cd PausePilot
swift run PausePilot
```

To build a signed `.app` bundle and DMG:

```bash
Scripts/package-dmg.sh
# Creates dist/PausePilot.app and dist/PausePilot.dmg
```

## Permissions

macOS asks for these on first use. Each one has a specific job:

| Permission | Where to grant it | Why PausePilot needs it |
| --- | --- | --- |
| **Screen & System Audio Recording** | Settings → Privacy & Security → Screen & System Audio Recording | Lets the Core Audio process tap analyze Telegram's output (the fallback detector). |
| **Accessibility** | Settings → Privacy & Security → Accessibility | Primary voice detection via Telegram's player controls, and pressing the pause/play button in Yandex Music. PausePilot requests this once. |
| **Automation** (Spotify) | Prompted by macOS the first time Spotify is controlled | Allows PausePilot to pause/resume Spotify through AppleScript. |

Notes:

- If you deny Accessibility, PausePilot still works through the audio fallback, but pause/resume timing depends on the sensitivity setting.
- If you deny Automation for Spotify, Yandex Music keeps working and Spotify control does not.
- Because release builds are ad-hoc signed, reinstalling the app can reset previously granted Accessibility/Automation access. If detection stops working after an update, remove the old PausePilot entry in the Accessibility list, add the app again, and enable it.

## Usage

1. Start playing music in Yandex Music or Spotify.
2. Play any voice message in Telegram desktop — the music pauses almost immediately.
3. When the voice message ends, the music resumes on its own.

Use the menu-bar popover to toggle monitoring and to run «Проверка паузы» ("Test pause"),
which pauses the currently playing service on demand and reports which one it controlled.

## Detection design

macOS has no public API that announces "a Telegram voice message is playing" — for the
system, Telegram is just a process producing audio. PausePilot therefore combines
an exact signal with a calibrated fallback:

- **Primary — accessibility.** While a voice message plays, Telegram's accessibility
  tree contains a «Пауза»/«Pause» button and a «Позиция воспроизведения»/
  «Playback position» slider. Their presence is a fact, not a guess, which is why this
  path reacts in about a tenth of a second and ignores UI sounds entirely (no player
  appears for them).
- **Fallback — Core Audio.** A process tap measures RMS energy of Telegram's output.
  Voice messages show sustained speech-level energy (measured RMS roughly
  `0.015...0.045`); the send whoosh peaks below `0.015` and fails the confirmation
  criteria. Confirmation requires accumulated loud audio spread over a minimum span,
  so a single short burst never pauses music.

For music control, Spotify is driven over AppleScript (`pause`/`play`; its player
state is read back from Spotify itself, since its audio output stays "running" while
paused). Yandex Music is driven through its accessibility «Плеер» pause/play button,
with a targeted media-key fallback.

## Limitations

- macOS and the Telegram **desktop** app only — Telegram Web and mobile are not covered.
- Accessibility player detection recognizes the Russian and English control descriptions; a Telegram UI redesign or a new localization could require an update.
- The app is ad-hoc signed and not notarized (no paid Apple Developer account), hence the Gatekeeper note above and the possible need to re-grant permissions after reinstalling.
- Yandex Music control relies on public media controls; if Yandex changes its UI, pause/resume for that service may need adjustment.

## Development

```bash
swift test            # unit tests (the live Spotify test is skipped by default)
Scripts/package-dmg.sh  # release build + ad-hoc codesign + DMG into dist/
```

An opt-in live test exercises a real Spotify pause/resume round-trip. It is skipped
unless you ask for it, and it will actually pause and resume your Spotify playback:

```bash
PAUSEPILOT_LIVE_TEST=1 swift test --filter SpotifyLiveTests
```

CI runs `swift test` on every push and pull request (see `.github/workflows/ci.yml`).

### Project structure

```text
Sources/PausePilot/
  PausePilotApp.swift    App model, settings, sensitivity, voice-activity handling
  AudioServices.swift    Media control (Spotify/Yandex), Telegram detectors
                         (accessibility player + Core Audio tap fallback)
  Views.swift            Menu-bar popover and settings UI
Resources/Info.plist     Bundle metadata, version, usage descriptions
Assets/PausePilotIcon.svg  App icon source
Scripts/package-dmg.sh   Release packaging (app bundle + DMG)
Tests/PausePilotTests/   Unit tests + opt-in live Spotify test
```

## Troubleshooting

- **Music does not pause:** check that monitoring is enabled in the popover, that
  Telegram desktop (not Web) is playing the voice message, and that Accessibility is
  granted to PausePilot (see the permissions note above).
- **Spotify does not respond:** allow the Automation prompt ("PausePilot wants to
  control Spotify"), or re-enable it under Privacy & Security → Automation.
- **Logs:** PausePilot logs to the unified log under subsystem `com.pausepilot.app`:

  ```bash
  /usr/bin/log show --last 10m --info --style compact \
    --predicate 'subsystem == "com.pausepilot.app"'
  ```

## Disclaimer

PausePilot is an independent personal project and is not affiliated with or endorsed
by Telegram, Yandex, or Spotify. All product names are trademarks of their respective
owners.

## License

Released under the [MIT License](LICENSE).

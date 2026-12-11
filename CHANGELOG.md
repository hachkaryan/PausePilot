# Changelog

All notable changes to PausePilot are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.1.8] - 2026-12-11

### Added

- Accessibility-based Telegram player detection: while a voice message plays,
  Telegram exposes a «Пауза» button and a «Позиция воспроизведения» slider in its
  accessibility tree. PausePilot now uses that exact signal as the primary detector,
  polling every 100 ms. Measured on a real Mac: music pauses about 0.12 s after the
  voice message starts and resumes about 0.14 s after the player disappears.
- One-time system Accessibility prompt (`AXIsProcessTrustedWithOptions`) so granting
  access does not require hunting through Settings first.
- Spotify support alongside Yandex Music, including per-service playback-state checks,
  UI labels, and manual pause-test reporting.

### Changed

- Audio (Core Audio process tap + RMS heuristics) is now the fallback detector used
  only when accessibility is unavailable; the sensitivity slider applies to that
  fallback. The sensitivity scale was recalibrated to `0.005...0.03` (default
  `0.012`) to match measured voice RMS levels.
- Audio confirmation is faster: 250 ms of accumulated loud audio over a 500 ms span,
  plus a threshold-independent peak path (0.5 s of continuous output with speech-level
  peak RMS).
- Resume is faster: 450 ms of tap silence plus 250 ms of output quiet, with a 900 ms
  hard-silence cap that resumes music even if Telegram's output flag still lingers.

### Fixed

- Telegram message-send/UI sounds no longer pause music: they never show player
  controls (accessibility path) and fail the RMS/peak confirmation criteria
  (fallback path).
- Spotify is no longer mistaken for "playing" while paused: its Core Audio output
  stays running in that state, so playback state is now queried from Spotify itself.
  Player state is read via `(get player state) as text` because the raw AppleScript
  value is the four-char code `kPSP`.
- Accessibility trust loss after ad-hoc re-signing is diagnosed in logs
  (`AX player state: untrusted`) instead of silently falling back.

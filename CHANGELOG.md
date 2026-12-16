# Changelog

Notable changes for people who use or run VoxBar. Each release's notes on [GitHub Releases](https://github.com/huangyingting/voxbar/releases) also list every commit. Before a stable release, the *Unreleased* section moves under its version ([docs/RELEASING.md](docs/RELEASING.md)).

## Unreleased

### App
- **Meetings recorded across a room are transcribed far more completely.** Quiet speech is raised before speech detection and recognition, so it is no longer skipped: on far-field Chinese meetings the character error rate fell from 43.9% to 26.4%, and speakers are told apart better (speaker error 53.0% → 42.2%). English meetings are about the same. The recording itself is kept as it was. Measured on real meetings ([app/README.md](app/README.md#accuracy-in-meetings)).
- **Chinese meetings use SenseVoice** on every device, chosen from the system's language on first launch and recommended whenever the first transcription language is Chinese: on real meetings it made about a sixth fewer errors than either Cohere Transcribe model, for far less CPU.
- **Cohere Transcribe favours your words and people's names**: the glossary, the custom vocabulary, a meeting's attendees and the people VoxBar knows by voice. Domain terms in English meetings came out right 87% of the time instead of 83%.
- Phones can record through their own voice processing (echo cancelling and noise suppression for calls) instead of the plain microphone; off by default. Settings › Recording › *Transcript accuracy* has all three. The custom vocabulary no longer starts with VoxBar's own product terms.
- **Recording uses about a third less CPU, and in low-power mode about half of what it used before** ([docs/PERFORMANCE.md](docs/PERFORMANCE.md)). Speaker separation runs INT8 models (a 174 MB download instead of 469 MB), and in low-power mode on one thread at a lighter pace. SenseVoice is re-quantized: twice as fast on PCs with the new speech runtime, and closer to the full model's text. Speech threads no longer spin while idle; on Macs and iPhones, background speech work runs on the efficiency cores. Captions aren't decoded ahead while the app is minimized, and a new transcript turn no longer rebuilds the others. SenseVoice and the Sortformer models download once more; the old files are removed after.
- **A recording redraws only its meter and clock.** Each meter or clock tick used to repaint the whole window (440–580 render objects); now 0–17. Meters update 4 times a second in 10% steps, the clock shows in the same frame, and in low-power mode both tick once a second: 3.7 frames a second while someone speaks instead of 5.1.
- Voiceprints come from the middle 3 s of a turn, and only until a speaker has 10 in the recording; recognizing people works as before, for less CPU. The iPhone microphone hands over 100 ms of audio at a time instead of 33 ms, and the app no longer wakes every second in the background to watch for UI stalls.
- **VoxBar Cloud is live at `voxbar.genisisiq.com`**, which the app now uses; settings that pointed at the old, never-live address move there. (#35)
- Nightly builds count as older than their release, so nightly testers are offered it. (#34)
- The local MCP server offers the `voxbar_find`, `voxbar_read`, `voxbar_change` and `voxbar_delete` tools only.
- Speech models download from VoxBar's own mirror on Hugging Face (`huangyingting/voxbar-models`, pinned and checksummed) instead of third-party repositories.
- "Never" for the app lock's auto-lock really means never; it used to lock after a minute.
- The local MCP server only answers local MCP clients: requests from web pages (another Origin, DNS rebinding, text/plain posts) are refused. (#30)
- Restoring an encrypted backup no longer depends on the Documents folder being available.

### Server
- Service notices and the minimum app version live in the database, set with `voxbar-server status`. (#35)
- Reads `DATABASE_URL` too, and the image has a Docker healthcheck (`voxbar-server healthcheck`). (#35)
- Go 1.27.

### Speech engines
- sherpa-onnx 2.0.4 (from 1.12.40) and CrispASR 0.8.60. On iOS, sherpa-onnx now comes as its official SherpaOnnxC framework, since 2.x publishes no iOS archive. Built with Flutter 3.50.3.

### Releases and operations
- Development happens on `dev`. A rolling Release PR into `main` shows the coming version, and merging it releases. Versions follow SemVer from Conventional Commits, and release notes are grouped by type. (#34)
- Each release deploys VoxBar Cloud to the WebStack VM: an image scan, the deploy, then checks on the live site. Rollback is one click. (#35)
- Ready-made Prometheus alert rules. (#29)
- The server image carries an SBOM; the nightly release is updated in place, without a notification for each commit. (#29)

### Project
- `main` requires the *CI result* check. Dependabot patch and minor updates merge by themselves once green; a weekly watch reports newer Flutter and speech runtimes. A lint job covers formatting, scripts, workflows, doc links and the alert rules, and the coverage floors are app 65% and server 75%. (#29)
- CI runs the real-time transcription benchmark on Apple Silicon too, and every platform's numbers (CPU per minute of recording, decode speed, text latency) appear in the run's summary.
- One build script per platform for the speech libraries, used by CI and developers, with versions in one file. (#29)
- Every native test runs in CI on Windows, Linux and macOS with real models, including speaker separation, which never ran there before. Tests are organized by area, with new tests for the app lock, backups, the MCP server, the interrupted-recording dialog, tokens and Stripe webhooks. (#30)
- CONTRIBUTING.md, a docs index, issue forms and a pull-request template; the obsolete feature plan is gone. (#31)

## 1.5.0 — 2026-12-15

### Releases and distribution
- Two channels. Every change on `main` updates a **nightly** pre-release, which the app doesn't offer as an update. **Stable** releases are published deliberately. Release notes list the changes since the previous stable release. (#23)
- New downloads: a Windows installer (per user, no administrator rights) and a Linux AppImage. An Android App Bundle is built for Google Play. (#24)
- Every download has a checksum (`SHA256SUMS.txt`) and a build-provenance attestation. (#23)
- Windows code signing, macOS notarization, TestFlight and Google Play uploads turn on as soon as their certificates and accounts are configured. (#24)
- The VoxBar Cloud server image is published to `ghcr.io/huangyingting/voxbar-server`, and can be deployed to Azure Container Apps automatically: nightly to staging, stable to production. (#23)

### App
- Settings › About links to the privacy policy, the terms of service and the open-source licenses. The sign-in sheet links to the terms and the privacy policy. (#25)
- The license page lists the bundled native libraries, every speech model and the fonts with their licenses. Each model shows its license next to its download. (#25)
- The notes list's filters no longer cut off "Folder" in the narrow desktop column.

### Project
- Privacy policy and terms of service (drafts until the operator's details are added), third-party notices, a license file, this changelog and a release guide. (#25)
- CI tests every commit on `main`, pins Flutter and its actions, checks Go for known vulnerabilities, runs CodeQL, starts the Android release on an emulator and compares golden screenshots. (#23)

## 1.4.65 — 2026-12-15

### Recording and transcription
- Noise reduction (DPDFNet) for noisy places, and speech detection tuned to *Where you record*. (#8)
- Recording keeps going through silence and calls. (#9)
- Imports phone memos and meeting recordings (m4a, mp3, mp4 and more) on every platform. (#10)
- Transcripts and cloud notes catch up automatically after the first run or when back online. (#11)
- Echo is no longer shown as the user during the echo canceller's first seconds. (#12)
- Speakers are named from the meeting's attendees. (#13)

### Platforms
- macOS app (Apple Silicon, macOS 13+): microphone and system audio, menu bar, global hotkeys, call detection, Touch ID. Shipped as an ad-hoc signed DMG. (#14)

### Support and operations
- Request IDs and traces from the app to the server, JSON logs, Prometheus metrics and a readiness check. (#16, #17)
- **Report a problem** sends a diagnostic report (no notes, transcripts or audio) and gives a reference. (#18)
- Native crashes and UI freezes are recorded with what the app was doing, and offered as a report on the next launch. (#19)
- Opt-in anonymous usage and health statistics, with a preview of exactly what is sent. (#20)
- Service notices and a minimum app version from the server; an operations runbook. (#21)
- A complete UI design spec with type and radius tokens and a design lint. (#22)

## 1.4.0 – 1.4.57 — 2026-12-13 to 2026-12-15

- Speech models trimmed to Cohere Transcribe 2.0 (Nano and full) and SenseVoice, with GigaAM for Russian. Local Whisper, Parakeet and Canary were removed. (#2)
- Adaptive notes, suggested outputs (formal minutes, CRM update, study notes, flashcards, scorecards…), and subjects with their own timeline and brief. (#3)
- Android keeps recording when the app is swiped away. (#5)
- Native audio pipeline with VAD pseudo-streaming. Less CPU while recording: echo check before decoding, silence gating, a lower meter rate. (#6, #7)
- VoxBar Cloud: email accounts, Free and Pro plans with monthly AI allowances, Stripe billing, AI routed per feature on the server. Bring-your-own-key and Private AI mode remain.

## 1.2 – 1.3 — 2026-12-06 to 2026-12-12

- First versions: on-device speech recognition through in-process native libraries on Windows, Linux, Android and iOS, the live notepad, tasks, calendar, Ask AI, memory, dictation, encrypted backups and sync, and English and Chinese interfaces.

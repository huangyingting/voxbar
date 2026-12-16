# VoxBar app

Cross-platform AI meeting notes built in Flutter for **iOS, Android, Windows, macOS, and Linux**, with full **Simplified Chinese (`zh-CN`), Traditional Chinese (`zh-TW`), English (`en`)**, and 16-locale support. Speech recognition runs on the device; AI features run on VoxBar Cloud ([`../server`](../server/README.md)) or the user's own API key.

## Highlights

- **On-device speech, cloud AI**:
  - In-process `dart:ffi` speech engines (`native/voxbar_ffi_shim.c` + `NativeFfiEngineService`): `CrispASR` (`voxbar_crispasr`: Cohere Transcribe 2.0 Nano / full) and `sherpa-onnx` (`voxbar_sherpa`: SenseVoice, GigaAM, Silero VAD, speaker models). Audio never leaves the device unless the user picks a cloud speech-to-text service.
  - One-tap speech presets (Light: SenseVoice + Nemotron 3 · Balanced: Cohere Transcribe Nano + Nemotron 3 · Best quality: Cohere Transcribe + Sortformer), each with WeSpeaker voice identity; Silero VAD ships with the app. Individual models (resumable, SHA-256 verified downloads) stay under Settings → Speech & models → Advanced.
  - **AI** (summaries, Ask AI, dictation polish, notes and knowledge AI, briefs, skills) comes from **VoxBar Cloud** after signing in with an email (free plan; Pro via Stripe), or from the user's own key (OpenAI, Azure OpenAI, Anthropic, Gemini, DeepSeek, Groq, OpenRouter). **Private AI mode** blocks every cloud call; summaries and answers then come from a basic on-device extractor. The account card (plan, usage, upgrade) is under Settings → Speech & models.
- **Meeting Capture, Diarization & Audio Workflows**:
  - Silero VAD segmentation, Sortformer / Nemotron 3 speaker diarization and WeSpeaker voice identity (see Speakers below), live compact HUD, synced transcript scrubber, and crash-safe recording recovery (continue, finish or keep an interrupted recording).
  - An adaptive echo canceller keeps the mic's copy of a call played through speakers from being transcribed twice; *Where you record* (Settings › Recording) tunes speech detection, and *Noisy place* adds DPDFNet noise reduction (a small download).
  - Import phone memos and meeting recordings (m4a, mp3, aac, wav, mp4, mov, ogg, opus, flac, webm, wma, amr, 3gp) on every platform.
- **Live AI (VoxBar Pro or your own key)**: a live note gets **Catch me up** (a recap of the last few minutes, plus anything waiting on you) and transcripts get **Translate** (line by line, continuing while recording) and **Polish** (fixes misheard words and punctuation as a reviewable word diff, with undo). Only the transcript you use them on is sent; notes marked private never are.
  - Native OS integrations: Android Foreground Service + MediaProjection system audio + Quick Settings Tile + Share/Document Picker; iOS ReplayKit Broadcast Extension + Share Extension + AppIntents Action Button + File/Share bridges; Windows WASAPI loopback + System Tray + Global Hotkeys + Win32 File Picker & DPAPI; macOS AVAudioEngine mic + ScreenCaptureKit system audio + menu-bar item + global hotkeys + Core Audio call detection; Linux PulseAudio/PipeWire mic + output monitor, AppIndicator tray, X11 global hotkeys and call detection.
- **One place for each job** (5 main places + 2 tools):
  - **Notes**: meetings and documents in one list (filter by type, folder or tag), one trash for meetings, documents and Ask AI conversations. A document's AI menu runs text skills.
  - **Tasks** (tasks, decisions, questions; tags shared with notes), **Calendar** (sync, pre-meeting prep, series detected from repeated titles), **Ask AI** (one conversation component in the page, a note's Ask sheet and the Ctrl+J drawer; every conversation is kept), **Memory** (review inbox, memory cards with their links, people & companies, imported files).
  - **Skills & automation**: one skill library (rewrite text, one meeting, across meetings = briefs) used by documents, dictation, notes and automations; automation rules run a skill and/or send the notes to destinations after each meeting; meeting-notes and document templates.
  - **Dictation** polishes with any text skill. **Settings › Connections**: destinations (folder, Obsidian, Notion, Slack, Teams, Telegram, webhook, desktop notification), share pages, the local MCP server and installed AI tools. **Settings › Privacy**: retention, one backup (ZIP, or encrypted `.voxvault` with a password), app lock, WebDAV / LAN sync.
  - SQLite + FTS5 + CJK substring search and lexical retrieval with citations; local loopback MCP server (JSON-RPC 2.0 with Origin validation and body-size guard).
- **Support & diagnostics**:
  - **Report a problem** (Settings, the command palette, Diagnostics, or after a crash) sends what happened plus a support report (app, device, settings, recent operations, errors and logs; no notes, transcripts or audio) to VoxBar Cloud and gives the user an `FB-` reference; offline the report can be copied.
  - Crash capture: Dart errors, native crashes in the speech engines (`native/voxbar_crash.c`, with what each pipeline stage was doing) and UI stalls are recorded and offered for a report on the next launch.
  - `OpTrace` spans for frequent operations; cloud requests carry the span's trace and request IDs, so a failed request's `(ref …)` finds the server's log line.
  - Opt-in anonymous usage and health statistics (Settings › Privacy, with a preview of exactly what is sent), weekly.
  - Operators: see [`docs/OPERATIONS.md`](../docs/OPERATIONS.md).
- **Security & Zero-Knowledge Sync**:
  - Hardware-backed OS keystore master key wrapping (Android KeyStore AES-GCM, iOS Keychain, Windows DPAPI, Linux atomic `0600` user keystore) + authenticated `.voxdb.enc` database sealing and ZIP-slip-safe `.voxvault` backups.
  - End-to-end encrypted cross-device sync over self-hosted **WebDAV** or direct **LAN Wi-Fi** peer server (`EncryptedSyncService` with constant-time HMAC auth and rate limiting).

## Development

Setting up, building the speech libraries, running each kind of test and what CI checks: [CONTRIBUTING.md](../CONTRIBUTING.md). Releases and signing: [docs/RELEASING.md](../docs/RELEASING.md). Platform notes follow.

### Linux

- **Recording** uses PulseAudio or PipeWire's PulseAudio server through `parec` (from `pulseaudio-utils`; `pw-record` as a fallback): the microphone is the default source, system audio the default output's monitor. Without either tool VoxBar says so when a recording starts. Call detection reads `pactl list source-outputs` / `sink-inputs`; notifications use `notify-send`.
- **Speech libraries**: `scripts/build_native_runtimes.sh linux DIR` builds `libvoxbar_sherpa.so` / `libvoxbar_crispasr.so` and stages them with their runtimes (`libsherpa-onnx-c-api.so`, `libonnxruntime.so`, CrispASR's libraries under `crispasr/`); `VOXBAR_LINUX_NATIVE_DIR=DIR flutter build linux` bundles them into `lib/`, as release builds do.
- **Install**: `voxbar-linux-x86_64.AppImage` runs as is. The release tarball holds the app and `install.sh`, which copies it to `~/.local/opt/voxbar` and adds a launcher and icon (`./install.sh --uninstall` removes them; notes stay in `~/.local/share/voxbar`).
- **Tray and hotkeys**: the tray icon is an AppIndicator (`libayatana-appindicator3-1`, loaded when the tray is turned on; VoxBar starts without it). Global hotkeys are X11 key grabs; under Wayland the desktop's own keyboard settings have to bind them.
- App icons for every platform come from `tool/make_icons.py`.

### macOS

- **Apple Silicon, macOS 13+**, shipped as `voxbar-macos-arm64.dmg` on GitHub Releases. It is ad-hoc signed, not notarized (no Apple Developer ID yet; CI notarizes as soon as the certificate is configured, see docs/RELEASING.md): the first launch needs right-click › Open, or on macOS 15 System Settings › Privacy & Security › Open Anyway. Because the signature changes with every build, macOS asks for the permissions again after an update, and secrets live in a `0600` file (`~/Library/Application Support/com.voxbar.app/.keystore`) rather than the Keychain, which would ask for the login password each time.
- **Recording**: the microphone through AVAudioEngine (following device changes such as AirPods), and what the Mac plays through ScreenCaptureKit, without VoxBar's own sound. System audio needs the *Screen & System Audio Recording* permission, which applies after VoxBar is reopened; without it VoxBar records the microphone and says where to allow it.
- **Desktop**: menu-bar item (VoxBar keeps running there when the window is closed), global hotkeys (Ctrl in a shortcut is ⌘; the record hotkey is ⌃⌥R), launch at login, call detection from Core Audio's list of apps using the microphone (macOS 14.2+), Touch ID for the app lock. Imported recordings decode with Apple's codecs.
- **Speech libraries**: `scripts/build_native_runtimes.sh macos DIR` builds `libvoxbar_sherpa.dylib` / `libvoxbar_crispasr.dylib` for arm64; release builds copy them with sherpa-onnx's and CrispASR's dylibs into `VoxBar.app/Contents/Frameworks`.

## Speech Models

| Model | Engine | Size | Use |
| --- | --- | --- | --- |
| Cohere Transcribe 2.0 Nano Q5_K (`cohere-transcribe-2-nano-q5_k`) | CrispASR | ~0.4 GB RAM | Default outside Chinese: 14 languages, best speed/accuracy balance |
| SenseVoice Small INT8 (`sensevoice-small-int8`) | sherpa-onnx | ~0.37 GB RAM | Default for Chinese meetings (the most accurate on them), Cantonese, phones and low-end PCs (fastest) |
| Cohere Transcribe 2.0 Q5_K (`cohere-transcribe-2-q5_k`) | CrispASR | ~1.5 GB RAM | Highest accuracy on desktops with ≥16 GB RAM |
| GigaAM v3 (`gigaamV3`) | sherpa-onnx | small | Russian |

FLEURS validation subset (20 clips for zh/en, 8 for other languages; 16 min of audio), 4-core Xeon CPU, 2 threads. Error is CER for zh/yue/ja/ko and WER otherwise; RTF is decode time / audio time.

| Model | zh | yue | en | ja | ko | de | fr | RTF | Peak RAM |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Cohere 2.0 Nano Q5_K | 4.0 | – | 4.8 | 2.7 | 11.8 | 1.9 | 10.6 | 0.23 | 407 MB |
| Cohere 2.0 Q5_K | 2.6 | – | 3.2 | 2.7 | 11.2 | 1.9 | 8.5 | 0.84 | 1544 MB |
| SenseVoice Small INT8 | 4.8 | 4.7 | 6.9 | 4.2 | 12.8 | – | – | 0.03 | 367 MB |
| Qwen3-ASR 0.6B (not shipped) | 3.7 | 5.6 | 5.6 | 10.6 | 13.4 | 5.0 | 9.0 | 1.16 | 861 MB |
| GLM-ASR Nano (not shipped) | 3.2 | 13.0 | 4.5 | – | – | – | – | 2.95 | 1499 MB |
| FireRedASR2 (not shipped) | 6.9 | 6.0 | 5.8 | – | – | – | – | 0.87 | 1034 MB |
| Whisper Small (removed) | 9.1 | fail | 6.6 | 9.4 | 14.1 | 5.6 | 19.1 | 1.90 | – |

Local Whisper, Parakeet v3, Canary 180M Flash and the Cohere Nano Q8_0 / INT4 builds were removed; saved settings that point at them migrate to Cohere Nano Q5_K. Cloud Whisper-compatible APIs (OpenAI, Groq) remain available as BYOK providers. The `voxbar_sherpa` shim only loads single-file SenseVoice / GigaAM (NeMo CTC) sherpa-onnx exports and reject other layouts with an error instead of crashing.

### Accuracy in meetings

FLEURS is read speech close to the microphone. Meetings are harder: people talk over each other, away from the microphone, with fillers and half sentences. `test/eval/meeting_eval_test.dart` runs real meetings through the app's import path (speech detection, recognition, speaker separation) and scores them against their reference transcripts. The set is the first 10 minutes of 8 AliMeeting meetings (Mandarin, 2–4 speakers, one channel of the table's microphone array) and 8 AMI meetings (English, 3–4 speakers, one distant microphone), prepared by `tool/meeting_eval/prepare.py`. CER/WER is over the whole meeting after normalization (punctuation, case, fillers). Speaker error is a diarization error rate at 1 s steps; overlapping speech beyond one speaker counts as missed, so it can't reach 0.

| Setup | zh CER | zh speaker error | en WER | en speaker error | en domain terms right |
| --- | --- | --- | --- | --- | --- |
| Before (SenseVoice for zh, Cohere Nano for en) | 43.9% | 53.0% | 35.4% | 43.0% | 82.7% |
| Quiet speech raised, hotwords (now) | 26.4% | 42.2% | 35.7% | 42.8% | 86.9% |

- **Raising quiet speech** (*Speech Pipeline Design*) did the most: far-field audio is quiet (AliMeeting speech around -37 dBFS, AMI -49 dBFS), and speech detection missed much of it; one Chinese meeting went from 92% to 17% CER. In English it is about even: better on four meetings, worse on four. Raising the speech for speaker separation too made it more confused (Chinese speaker error 43.8% instead of 42.2%), so separation hears the audio as recorded.
- **Hotwords**: each meeting's domain words (words of 6+ letters said at least twice in it and in at most a quarter of the meetings, up to 30, as a glossary would hold them) given to Cohere's decoder as hotwords came out right more often in all 8 meetings, and WER didn't rise. The boost is 2, as measured upstream on a meeting with domain terms; 3 made the decoder loop.
- **Models in meetings** (the same 4 meetings per language; quiet speech raised): the most accurate model on FLEURS is not the most accurate in meetings.

| Model | zh CER | en WER |
| --- | --- | --- |
| SenseVoice Small INT8 | 25.9% | – |
| Cohere 2.0 Nano Q5_K | 33.8% | 37.0% |
| Cohere 2.0 Q5_K | 30.7% | 38.3% |

So meetings in Chinese get SenseVoice on every device: when the first transcription language is Chinese or Cantonese (on first launch, a Chinese system's language), the app starts with it, and the device check and the preset picker (*Light*) recommend it (`TranscriptionLanguages.chineseMeetings`).

## Speakers (VAD, Diarization, Voice Identity)

Run in-process by `voxbar_sherpa` on the onnxruntime that sherpa-onnx loads (`native/voxbar_speech.c`); downloaded from VoxBar's mirror ([THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) lists their licenses):

| Model | Role |
| --- | --- |
| Silero VAD (1.7 MB) | Cuts live and imported audio into speech segments before transcription (energy gate when not installed). |
| Sortformer 4-speaker v2.1, INT8 (174 MB) | Streaming speaker separation for up to 4 speakers. |
| Sortformer 8-speaker, INT8 (174 MB) | The same for larger meetings. |
| Nemotron 3 INT8 (100 MB) | Up to 8 speakers; ~4× faster than Sortformer. |
| WeSpeaker ResNet34 (25 MB) | Voiceprints: keeps speakers stable across pause/resume and names people you named before (and "You"). |

- **Choice** (Settings › Recording): *Speakers* = just me / up to 4 / more than 4; *Speaker detection model* = Automatic (Sortformer up to 4 speakers, Nemotron 3 for more), Sortformer, or Nemotron 3. Each choice falls back to another installed diarizer; without one, speakers are not separated.
- **Channels**: with Mic + System audio the microphone is "You" and system audio is diarized; a microphone-only recording is diarized as one room.
- **Live**: turns appear immediately and move to their speaker once the diarizer has processed their audio (Sortformer 4-speaker: 10 s; 8-speaker and Nemotron 3: 30 s). A new diarizer voice is matched against the session's earlier speakers and saved voiceprints before a new "Speaker N" is created.
- **Voiceprints**: each session speaker stores a normalized WeSpeaker embedding; renaming a speaker saves it under that name, and mic-channel speech teaches the app your own voice.

Verified on a 67 s FLEURS conversation of four voices (4-core CPU): every diarizer assigns all turns correctly; the native code matches the Python reference (Sortformer to 1e-6, Silero bit-exact); RTF Sortformer 0.06, Nemotron 3 0.013, Silero 0.006; WeSpeaker scores 0.81–0.91 for the same speaker and ≤ 0.20 for different speakers.

## Speech Pipeline Design

The choices behind the pipeline, and what they were measured on. Change one only with a measurement that beats it. The pipeline step by step: [docs/SPEECH_PIPELINE.md](../docs/SPEECH_PIPELINE.md); what tuning it taught us: [docs/SPEECH_LESSONS.md](../docs/SPEECH_LESSONS.md).

- **The recognizer hears the audio as recorded.** In a noisy place only speech detection hears the denoised microphone (DPDFNet): Silero told speech from noise as well or better on it, while the recognizer did worse on denoised speech (FLEURS mixed with DEMAND noise). A place is noisy when the quietest tenth of the last 15 s is above -55 dBFS, and quiet again under -60 dBFS.
- **Quiet speech is raised, but not for speaker separation.** A room recorded across the table arrives 15–30 dB under close speech, and speech detection missed much of it (Chinese meetings: CER 43.9% without, 26.4% with; *Accuracy in meetings*). Each channel's loud end (the 90th percentile of the last 10 s) is brought to -18 dBFS, at most +30 dB, rising 0.5 dB per 100 ms and falling at once, never clipping, holding on steady noise (`SpeechGain`). Silero and the recognizer hear it: SenseVoice did the same either way, Cohere Nano better with it. Speaker separation was more confused by it, so it hears the audio as recorded, as do the echo and noise detectors and the saved recording. A lower target (-24 dBFS, at most +24 or +18 dB) did worse in Chinese and no better in English.
- **Known words are favoured.** Cohere Transcribe gets up to 60 hotwords per recording: the glossary's spellings, the custom vocabulary, the meeting's attendees and the people saved by voice, as contextual biasing in its decoder (boost 2). SenseVoice has no such input. Settings › Recording › *Transcript accuracy* turns it off.
- **The phone's voice processing is an option, off by default.** It is tuned for calls (echo cancelling, noise suppression and gain, often on the audio chip); by default Android records the microphone as tuned for speech recognition, and iOS without processing. Whether it helps transcripts depends on the phone and hasn't been measured.
- **Echo is detected, not removed.** With the microphone and the system audio both recorded, an adaptive filter (speexdsp) learns how the speakers reach the microphone. VoxBar keeps only how much each 100 ms could be reduced: a segment that was nearly all reduced is the call's echo and isn't transcribed; the user's voice, absent from the system audio, stays at full strength even while the far end talks. The microphone audio itself is left as it was (residual suppression would take the voice down in double-talk), and a segment let through before the filter learned the echo is withdrawn once it has.
- **Only digital silence skips speech detection.** Frames under -90 dBFS (an output playing nothing, a muted microphone) aren't given to Silero. A higher gate loses quiet speakers: FLEURS English lost a third of its words with a -60 dBFS gate.
- **Segments end at natural pauses.** The longer someone talks, the shorter the pause that ends a segment, so text keeps coming during a monologue. A segment is at most what decodes in about 2 s at the measured speed (5–8 s); when one has to be cut, it is cut where speech is weakest in its last stretch, not mid-word.
- **Decoding starts as a pause begins.** The decode is timed to finish as the pause is confirmed; when the pause holds, it is the segment's text (four times in five). When speech goes on, it was a caption.
- **Speakers.** Silences over 2 s are left out of speaker separation, so it hears the conversation as continuous. With the microphone and the system audio, the microphone is "You" and only the system audio is separated. Voiceprints come from the middle 3 s of a turn, and up to 10 per speaker in a recording.
- **Models are picked by measurement.** The tables above: error rate, speed and memory on the same clips and machine, for the models shipped and the ones that weren't.

## Threading Model

The Flutter UI isolate only renders and routes events; all heavy work runs elsewhere:

- **Native AI** (`NativeEngineWorker`): one long-lived isolate per engine family (ASR, speaker diarization) owns every FFI call (Silero VAD runs inline: a 32 ms window costs well under a millisecond). Jobs are prioritized (final segments before speculative interim captions, model release first), interim captions are skipped while the engine is busy and suspended automatically when decoding is slower than real time, and native failures are reported via `voxbar_last_error()`.
- **Model downloads** (`ModelDownloadService`): HTTP transfer, streaming SHA-256, and bounded-memory `.tar.gz` extraction run on a dedicated isolate; the UI receives throttled progress and can cancel at any stage.
- **High-frequency UI state** (download bytes, recording clock, audio meters, live captions, playback position) is published through scoped `ValueNotifier`s on `AppState`, so it repaints only the widgets that display it instead of rebuilding the whole app.

## CPU & Memory Budget

- **Live transcription**: VAD cuts speech into segments at natural pauses (see *Speech Pipeline Design*); each segment is decoded once for the final text, often by the speculative decode made when its pause began. Speculative decodes run only while captions are visible and the machine decodes at least twice as fast as real time. **Low-power mode** (Settings › Recording) turns them off, decodes on one thread, runs speaker separation at a lighter pace and updates the meters once a second ([docs/PERFORMANCE.md](../docs/PERFORMANCE.md)).
- **Models**: loaded models are freed after `modelIdleUnloadMinutes` (default 5) without use — the speech model is kept while recording — and reload on demand.
- **Transcripts**: only the newest few transcripts load at startup; others load when opened and live in an LRU cache capped at ~20k turns (the live/open note is pinned). Cross-meeting AI (Ask AI, briefs, prep) reads the most relevant sessions straight from SQLite without caching them, and the notes search box matches transcripts in SQLite.
- **Live recording writes**: each new turn updates the session row only; the full-text index is rebuilt once when recording stops, and the session timeline gets at most one beat per minute.
- **UI**: the note page and module screens rebuild only for the data they show; long transcripts render a window of 150 turns (the full transcript sheet is lazy).

## State Architecture

`AppState` (`lib/state/app_state.dart`) is the composition root: it creates the services and owns one controller per area, all in `lib/state/controllers/`:

- `ShellController` (navigation, open note, overlays, setup wizard, status messages), `SettingsController` (preferences, AI providers, Cloud AI gating, hints), `ModelController` (speech models, downloads, readiness), `CloudController` (VoxBar Cloud sign-in, plan, usage, billing; the refresh token lives in the OS keystore), `LiveCaptureStore` (high-frequency notifiers).
- Domain controllers extending `WorkspaceDomain`: `meetings`, `recording`, `tasks`, `knowledge`, `docs`, `chat`, `calendar`, `dictation`, `automation`, `security`, `system`. Each loads its own data in bulk (`load()`), starts its own timers/subscriptions (`start()`), and cleans them up (`dispose()`).

Widgets, tests and tools call the owning controller directly (`state.calendar.snoozeCalendarEvent(...)`); `AppState` itself only keeps cross-domain coordination (startup, navigation, search hits) plus `settings` / `providers` shortcuts. UI text and status messages go through `tx()` / `txf()` in `lib/l10n/ui_text.dart`. On first launch the UI language follows the OS locale (`LocalDatabase.open(systemLocale: …)`), and the optional sample workspace is seeded in English or Chinese to match.

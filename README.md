# VoxBar

Local-first, privacy-focused cross-platform conversation intelligence app built in Flutter for **iOS, Android, Windows, and Linux**, with full **Simplified Chinese (`zh-CN`), Traditional Chinese (`zh-TW`), English (`en`)**, and 16-locale support.

## Highlights

- **100% Local-First AI & Private AI Firewall**:
  - In-process mobile/desktop `dart:ffi` execution (`native/voxbar_ffi_shim.c` + `NativeFfiEngineService`) for `whisper.cpp` (`voxbar_whisper`), `sherpa-onnx` (`voxbar_sherpa`), `CrispASR` (`voxbar_crispasr`), and `llama.cpp` (`voxbar_llm`), with automatic fallback to local HTTP runtimes (`whisper-server`, `llama-server`, `ollama`, `onnx-worker`) and optional BYOK cloud providers blocked whenever Private AI Mode is enabled.
  - 22-model local catalog with resumable downloads, SHA-256 verification, and pocket-friendly Chinese presets (SenseVoice Small INT8 + Qwen3 1.7B/4B).
- **Meeting Capture, Diarization & Audio Workflows**:
  - Dual-channel VAD + 4D acoustic centroid speaker diarization (`ChannelVadBuffer`), live compact HUD, WAV/M4A import, synced transcript scrubber, translation, and crash-safe recording checkpoint recovery (`recoverable_sessions`).
  - Native OS integrations: Android Foreground Service + MediaProjection system audio + Quick Settings Tile + Share/Document Picker; iOS ReplayKit Broadcast Extension + Share Extension + AppIntents Action Button + File/Share bridges; Windows WASAPI loopback + System Tray + Global Hotkeys + Win32 File Picker & DPAPI.
- **Knowledge, Tasks, Calendar, Dictation & Workflows**:
  - SQLite v7 + FTS5 + CJK substring search + BGE-M3 hybrid RAG over sessions, notes (with rich file/image attachments), ingested DOCX/PDF/MD documents, contacts, and pre-meeting prep briefs.
  - Kanban tasks board, live ICS/Google/Outlook calendar sync (with SSRF protection), voice dictation, reusable skills/workflows, local loopback MCP server (JSON-RPC 2.0 with Origin validation and body-size guard) with auto-detection of installed AI tools (Claude Desktop, Cursor, Windsurf, Cline, Continue, etc.), and external export connectors (Obsidian, Notion, Slack, Teams, Telegram Bot API).
- **Security & Zero-Knowledge Sync**:
  - Hardware-backed OS keystore master key wrapping (Android KeyStore AES-GCM, iOS Keychain, Windows DPAPI, Linux atomic `0600` user keystore) + authenticated `.voxdb.enc` database sealing and ZIP-slip-safe `.voxvault` backups.
  - End-to-end encrypted cross-device sync over self-hosted **WebDAV** or direct **LAN Wi-Fi** peer server (`EncryptedSyncService` with constant-time HMAC auth and rate limiting).

## Development & Verification

```bash
flutter analyze
flutter test
flutter build linux --debug
```

To cross-compile native FFI shared libraries (`libvoxbar_whisper.so`, `libvoxbar_llm.so`, `libvoxbar_sherpa.so`, `libvoxbar_crispasr.so` / `.xcframework`):

```bash
./scripts/build_native_runtimes.sh
```


On Windows, build and stage the four shims (plus sherpa-onnx/CrispASR runtime DLLs and the MSVC CRT) once; every later `flutter run -d windows` / `flutter build windows` bundles them next to `voxbar.exe` from `windows/native_libs/`:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build_native_runtimes.ps1
```

Without these DLLs the app still runs, but on-device transcription and local LLM generation are unavailable (the model setup sheet and the Diagnostics panel name the missing library).

## Threading Model

The Flutter UI isolate only renders and routes events; all heavy work runs elsewhere:

- **Native AI** (`NativeEngineWorker`): one long-lived isolate per engine family (ASR, LLM) owns every FFI call. Jobs are prioritized (final segments before speculative interim captions, model release first), interim captions are skipped while the engine is busy and suspended automatically when decoding is slower than real time, and native failures are reported via `voxbar_last_error()`.
- **Model downloads** (`ModelDownloadService`): HTTP transfer, streaming SHA-256, and bounded-memory `.tar.gz` extraction run on a dedicated isolate; the UI receives throttled progress and can cancel at any stage.
- **High-frequency UI state** (download bytes, recording clock, audio meters, live captions, playback position) is published through scoped `ValueNotifier`s on `AppState`, so it repaints only the widgets that display it instead of rebuilding the whole app.

## State Architecture

`AppState` (`lib/state/app_state.dart`) is the composition root: it creates the services and owns one controller per area, all in `lib/state/controllers/`:

- `ShellController` (navigation, open note, overlays, setup wizard, status messages), `SettingsController` (preferences, AI providers, hints), `ModelController` (local models, downloads, readiness), `LiveCaptureStore` (high-frequency notifiers).
- Domain controllers extending `WorkspaceDomain`: `meetings`, `recording`, `tasks`, `knowledge`, `docs`, `chat`, `calendar`, `dictation`, `automation`, `security`, `system`. Each loads its own data in bulk (`load()`), starts its own timers/subscriptions (`start()`), and cleans them up (`dispose()`).

Widgets, tests and tools call the owning controller directly (`state.calendar.snoozeCalendarEvent(...)`); `AppState` itself only keeps cross-domain coordination (startup, navigation, search hits) plus `settings` / `providers` shortcuts. UI text and status messages go through `tx()` / `txf()` in `lib/l10n/ui_text.dart`. On first launch the UI language follows the OS locale (`LocalDatabase.open(systemLocale: …)`), and the optional sample workspace is seeded in English or Chinese to match.

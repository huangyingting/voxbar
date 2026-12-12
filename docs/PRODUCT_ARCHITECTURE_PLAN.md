# VoxBar — Mature Software Product & Engineering Architecture Plan

> **Product Vision**: A privacy-first, cross-platform AI meeting notepad & voice workspace (Windows, macOS, Linux, iOS, Android) combining a **calm live-note editorial UX** with **zero-`.exe` in-process local AI**, **hardware-benchmarked Hybrid Mode (Local ASR + Cloud LLM)**, and **automatic meeting detection**.

---

## 1. Functional Scope & Feature Tiers

### Tier 1 — Core Loop (Always 1-Tap Accessible)
| Feature | Capability | Backing Module |
|---|---|---|
| **Live Capture & Streaming Transcript** | Mic + System/Loopback audio capture, VAD chunking, real-time partial & finalized transcript display while speaking. | `AudioCaptureService`, `SystemAudioService`, `LiveTranscriptionService` |
| **Calm AI Notepad** | Take human rough bullets during a call; tap **Enhance** to merge rough notes + transcript into structured sections, decisions, and action items with editable templates. | `WorkspaceNotepadView`, `AppStateNotepad`, `AiRouterService` |
| **Ask Across Notes** | Grounded Q&A over current meeting transcript or entire meeting archive with source citations. | `AiRouterService`, `KnowledgeScreen` |
| **Auto Meeting Detection** | Background process/audio monitor detects **Microsoft Teams, Zoom, Tencent Meeting, Feishu, DingTalk, Webex** and displays `VbMeetingDetectorBanner` for 1-click recording. | `MeetingDetectorService`, `AppStateLiveCoach`, `VbMeetingDetectorBanner` |
| **Smart Model Setup & Hardware Advisor** | Automatic system benchmark (RAM, CPU cores, float32 GFLOPS, FFI engine probe) recommending **Full Local** vs **Hybrid (Local ASR + Cloud LLM)**; supports all local Whisper/CrispASR/Sherpa/Llama GGUF models plus OpenAI, Azure STT, Azure OpenAI, Claude, Gemini, DeepSeek. | `DeviceBenchmarkService`, `ModelSetupSheet`, `AppStateModelReadiness` |

### Tier 2 — Workspace Productivity Modules (Folded in `VbWorkspaceRailSwitcher`)
| Module | Purpose | Entry Point |
|---|---|---|
| **Calendar & Prep** | Sync upcoming meetings, pre-meeting briefs, 1-click "Start Note" from event. | `CalendarScreen`, `SessionPrepScreen` |
| **Tasks Board** | Extract, assign, filter, and track action items across all meetings. | `TasksBoardScreen` |
| **Voice Dictation** | Push-to-talk / continuous dictation with instant polish & clipboard paste. | `DictationScreen` |
| **Knowledge & Memory** | Searchable cross-meeting wiki, glossary/custom vocabulary, speaker directory. | `KnowledgeScreen` |
| **Workflows & Automation** | Reusable post-meeting templates, Slack/Notion/Email/Webhook export pipelines. | `WorkflowsScreen` |
| **Full Settings & Diagnostics** | Storage path, audio devices, meeting detector rules, FFI library diagnostics, privacy/encryption. | `WorkspaceSettingsSheet` → `SettingsScreen` |

---

## 2. Layered Module Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│  Presentation Layer (React.js-Style Container / Presentational Split)   │
│  • Pure Atoms/Molecules: lib/ui/components/ (Vb*, Props-Down/CB-Up)    │
│  • Primary Shell: lib/ui/workspace/ (WorkspaceShell, Home, Notepad)     │
│  • Workspace Modules: lib/ui/screens/ (Calendar, Tasks, Dictation, ...) │
├─────────────────────────────────────────────────────────────────────────┤
│  Application State Layer (Unified Modular ChangeNotifier)               │
│  • AppState core + extensions:                                          │
│    - app_state_notepad.dart         (Note lifecycle, live draft/enhance)│
│    - app_state_workspace.dart       (Folders, speakers, summaries)      │
│    - app_state_integrations.dart    (Contacts, connectors, audio ingest)│
│    - app_state_sync_recovery.dart   (Diarization, FFI, offline queue)   │
│    - app_state_live_coach.dart      (Meeting auto-detection & coaching) │
│    - app_state_model_readiness.dart (Benchmark, activateLocalModel,     │
│                                      hybrid recommendation & readiness) │
├─────────────────────────────────────────────────────────────────────────┤
│  Domain Services Layer (Platform-Uniform Dart Logic)                    │
│  • DeviceBenchmarkService   (RAM/CPU/GFLOPS microbenchmark + fit tiers) │
│  • LiveTranscriptionService (Chunked VAD + unified local/cloud STT)     │
│  • AiRouterService          (Unified LLM routing: Local FFI -> Cloud)   │
│  • ModelDownloadService     (Resumable GGUF/ONNX download + SHA check)  │
│  • MeetingDetectorService   (Teams/Zoom/Tencent/Feishu/DingTalk/Webex)  │
│  • LocalDatabaseService     (SQLite/JSON workspace persistence)         │
├─────────────────────────────────────────────────────────────────────────┤
│  Zero-.exe Native FFI Runtime (Bundled Isolated Shared Libraries)       │
│  • voxbar_whisper  (.dll/.so/.dylib/.framework) -> whisper.cpp          │
│  • voxbar_llm      (.dll/.so/.dylib/.framework) -> llama.cpp GGUF       │
│  • voxbar_sherpa   (.dll/.so/.dylib/.framework) -> sherpa-onnx          │
│  • voxbar_crispasr (.dll/.so/.dylib/.framework) -> CrispASR             │
│  • Isolation avoids ggml symbol collision; bitmask capability handshake │
│    (`voxbar_shim_capabilities()`) guarantees zero stub false-positives  │
└─────────────────────────────────────────────────────────────────────────┘
```

### Key Architectural Invariants
1. **Single Cross-Platform Local Model Logic**: Every platform (Windows, Linux, macOS, Android, iOS) invokes the exact same `AppState.activateLocalModel(modelId)` → `NativeFfiEngineService` → `voxbar_whisper` / `voxbar_llm` / `voxbar_sherpa` / `voxbar_crispasr` C ABI pipeline. Zero external `.exe` sidecars.
2. **Independent ASR & LLM Placement (Never Hard-Locked Remote)**:
   - Low/Mid hardware (e.g., 4–8 GB RAM or modest CPU) defaults to **Hybrid Mode**: fast local Whisper/SenseVoice ASR + cloud LLM for high-quality summaries.
   - Users can override to any local GGUF LLM (e.g., Qwen3.5 0.8B / 2B) or re-benchmark at any time (`isLlmLockedRemoteForever == false`).
3. **Strict UTF-8 & Off-UI-Thread Execution**: Windows C shim loads models via `_wfopen` (supporting CJK/spaces in user paths), and all model warm-up/inference/benchmarking runs in background Dart isolates so Windows never hits "Not Responding".

---

## 3. UI Architecture Summary

See `docs/UI_DESIGN_SPEC.md` for full design tokens, breakpoints, and `Vb*` component props contracts.
- **Default Landing**: Calm 2-column Workspace Notes shell on desktop (`>= 820px`), clean single-column mobile feed on phone (`< 820px`).
- **Contextual Awareness**: `VbMeetingDetectorBanner` only appears when Teams/Zoom/etc. is detected, offering 1-tap `Take Notes` or `Dismiss`.
- **Folded Modules**: `VbWorkspaceRailSwitcher` starts collapsed on Notes and expands cleanly into Calendar, Tasks, Dictation, Knowledge, Workflows, and Full Settings.
- **Transparent Model UX**: `VbModelStatusPill` shows live state (`Setup Model` / `On-Device Ready` / `Hybrid: Local STT + Cloud AI` / `Cloud Ready`) and opens `ModelSetupSheet` with `VbDeviceBenchmarkCard` + per-model `VbModelFitBadge` rows.

---

## 4. Implementation & Release Roadmap to Production Maturity

### Phase 1 — Core Runtime & Architectural Foundation *(Completed in current milestone)*
- [x] Isolated in-process native FFI libraries (`voxbar_whisper`, `voxbar_llm`, `voxbar_sherpa`, `voxbar_crispasr`) with `voxbar_shim_capabilities()` bitmask, Windows `_wfopen` UTF-8 loader, clean `whisper_full` params, and CI builds across Windows, Linux, Android, and iOS.
- [x] `DeviceBenchmarkService` hardware probe + off-UI-thread float32 benchmark + independent ASR/LLM Hybrid Mode advisor (no permanent remote lock).
- [x] Unified `AppState.activateLocalModel()` & off-UI-thread FFI warmup for all local ASR/LLM models.
- [x] React.js-style `Vb*` presentational component library (`lib/ui/components/`) + `docs/UI_DESIGN_SPEC.md`.
- [x] Re-integration of Meeting Auto-Detection (`VbMeetingDetectorBanner`) and folded Workspace Modules (`VbWorkspaceRailSwitcher`) into `WorkspaceShell`, `WorkspaceHomeView`, `ModelSetupSheet`, and `WorkspaceSettingsSheet`.

### Phase 2 — Real-Time Audio & Hardware Acceleration Hardening *(Next)*
- [ ] Windows WASAPI loopback + mic dual-stream echo-aware mixer (separate "Me" vs "Them" speaker tracks without virtual cable drivers).
- [ ] GPU / NPU backend toggle inside `voxbar_whisper` & `voxbar_llm` builds: Vulkan / DirectML (Windows), Metal (macOS/iOS), NNAPI / Vulkan (Android), surfaced in `DeviceBenchmarkService` telemetry.
- [ ] Sub-second streaming partial captions via sliding-window Whisper/SenseVoice ring buffer with automatic punctuation & speaker diarization labels.

### Phase 3 — Persistence, Sync & Enterprise Reliability
- [ ] Encrypted local SQLite + FTS5 full-text index for instant search across 10,000+ meeting transcripts.
- [ ] Resumable chunked model downloads with SHA-256 verification and automatic disk-space preflight check.
- [ ] Calendar OAuth connectors (Google Calendar, Microsoft 365 / Outlook, CalDAV) for real-time meeting metadata & attendee pre-fill.
- [ ] Export plugins (Markdown, Obsidian vault, Notion, Slack, Jira/Linear tasks, Webhook JSON).

### Phase 4 — Release Engineering & Store Distribution
- [ ] Code-signed installers & auto-updater: Windows MSIX / Inno Setup, macOS notarized DMG, Linux AppImage/Flatpak, Android Play App Bundle (AAB), iOS TestFlight / App Store.
- [ ] Automated CI smoke tests verifying real FFI library loading (`voxbar_shim_capabilities() != 0`), real audio-to-text inference on a 3-second WAV fixture, and golden widget layout tests across phone & desktop viewports.
- [ ] Crash reporting (opt-in, PII-redacted) and self-contained diagnostics bundle export for support.

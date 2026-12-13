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
| **Smart Model Setup & Hardware Advisor** | Automatic system benchmark (RAM, CPU cores, float32 GFLOPS, FFI engine probe) recommending **Full Local** vs **Hybrid (Local ASR + Cloud LLM)**; supports all local CrispASR/Sherpa/Llama models plus OpenAI, Azure STT, Azure OpenAI, Claude, Gemini, DeepSeek. | `DeviceBenchmarkService`, `ModelSetupSheet`, `AppStateModelReadiness` |

### Tier 2 — Workspace Productivity Modules (navigation rail / phone "More" sheet)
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
│  • Shell & nav: lib/ui/shell/, notes list: lib/ui/notes/,              │
│    settings: lib/ui/settings/, wizard: lib/ui/onboarding/,             │
│    note canvas: lib/ui/workspace/ (WorkspaceShell, Notepad)            │
│  • Workspace Modules: lib/ui/screens/ (Calendar, Tasks, Dictation, ...) │
├─────────────────────────────────────────────────────────────────────────┤
│  Application State Layer (AppState = composition root + controllers)    │
│  • ShellController     (destination, open note, overlays, wizard, msgs) │
│  • SettingsController  (preferences, AI providers, first-run hints)     │
│  • ModelController     (catalog, downloads, readiness, benchmark, FFI)  │
│  • LiveCaptureStore    (meters, captions, clock, playback notifiers)    │
│  • Domain controllers  (lib/state/controllers/, one per domain):        │
│      meetings · recording · tasks · knowledge · docs · chat ·           │
│      calendar · dictation · automation · security · system             │
│    each extends WorkspaceDomain(app): load() / start() / dispose()      │
├─────────────────────────────────────────────────────────────────────────┤
│  Domain Services Layer (Platform-Uniform Dart Logic)                    │
│  • DeviceBenchmarkService   (RAM/CPU/GFLOPS microbenchmark + fit tiers) │
│  • LiveTranscriptionService (Silero VAD + local/cloud STT + speakers)   │
│  • AiRouterService          (Unified LLM routing: Local FFI -> Cloud)   │
│  • ModelDownloadService     (Resumable GGUF/ONNX download + SHA check)  │
│  • MeetingDetectorService   (Teams/Zoom/Tencent/Feishu/DingTalk/Webex)  │
│  • LocalDatabaseService     (SQLite/JSON workspace persistence)         │
├─────────────────────────────────────────────────────────────────────────┤
│  Zero-.exe Native FFI Runtime (Bundled Isolated Shared Libraries)       │
│  • voxbar_llm      (.dll/.so/.dylib/.framework) -> llama.cpp GGUF       │
│  • voxbar_sherpa   (.dll/.so/.dylib/.framework) -> sherpa-onnx          │
│  • voxbar_crispasr (.dll/.so/.dylib/.framework) -> CrispASR             │
│  • Isolation avoids ggml symbol collision; bitmask capability handshake │
│    (`voxbar_shim_capabilities()`) guarantees zero stub false-positives  │
└─────────────────────────────────────────────────────────────────────────┘
```

### State Lifecycle
1. `AppState.initialize()` opens services, then `reloadWorkspaceFromDb()` runs `settingsController.load()` and every `domain.load()` (bulk SQLite queries — one query per table, grouped in memory, not one per session).
2. `models.load()` restores the local model catalog and readiness.
3. Each `domain.start()` begins background work: calendar auto-prep timer, security auto-lock timer, recording stream bindings, tray/hotkey subscriptions.
4. Restores and imports call `reloadWorkspaceFromDb()` again; `dispose()` cancels each domain's own timers and subscriptions.

Controllers reach services and sibling domains through `WorkspaceDomain` getters (`db`, `aiRouter`, `meetings`, `tasks`, …). Widgets select only the slice they render (`StateSelector`, `ValueListenableBuilder`) and call the owning controller directly (`state.system.clearSampleData()`); `AppState` has no per-domain delegation layer.

### Key Architectural Invariants
1. **Single Cross-Platform Local Model Logic**: Every platform (Windows, Linux, macOS, Android, iOS) invokes the exact same `AppState.activateLocalModel(modelId)` → `NativeFfiEngineService` → `voxbar_crispasr` / `voxbar_sherpa` / `voxbar_llm` C ABI pipeline. Zero external `.exe` sidecars.
2. **Independent ASR & LLM Placement (Never Hard-Locked Remote)**:
   - Low/Mid hardware (e.g., 4–8 GB RAM or modest CPU) defaults to **Hybrid Mode**: fast local SenseVoice / Cohere Transcribe 2.0 Nano ASR + cloud LLM for high-quality summaries.
   - Desktops with ≥16 GB RAM and a strong CPU get Cohere Transcribe 2.0 (full) for the best accuracy; low-end PCs and phones get SenseVoice (≈7× faster than Cohere Nano). Benchmark numbers are in `README.md` › Speech Models.
   - Users can override to any local GGUF LLM (e.g., Qwen3.5 0.8B / 2B) or re-benchmark at any time (`isLlmLockedRemoteForever == false`).
3. **Strict UTF-8 & Off-UI-Thread Execution**: Windows C shim loads models via `_wfopen` (supporting CJK/spaces in user paths), and all model warm-up/inference/benchmarking runs in background Dart isolates so Windows never hits "Not Responding".

---

## 3. UI Architecture Summary

See `docs/UI_DESIGN_SPEC.md` for full design tokens, breakpoints, and `Vb*` component props contracts.
- **Default Landing**: rail + notes list + note on desktop (`>= 1100px`), rail + list/note on tablets, bottom navigation with full-screen notes on phones (`< 640px`).
- **Contextual Awareness**: `VbMeetingDetectorBanner` only appears when Teams/Zoom/etc. is detected, offering 1-tap `Take Notes` or `Dismiss`.
- **Visible Modules**: every module is a labelled destination in the navigation rail (desktop/tablet) or bottom bar + More sheet (phone); first visits show a dismissible hint, first launch runs the setup wizard.
- **Transparent Model UX**: `VbModelStatusPill` shows live state (`Setup Model` / `On-Device Ready` / `Hybrid: Local STT + Cloud AI` / `Cloud Ready`) and opens `ModelSetupSheet` with `VbDeviceBenchmarkCard` + per-model `VbModelFitBadge` rows.

---

## 4. Implementation & Release Roadmap to Production Maturity

### Phase 1 — Core Runtime & Architectural Foundation *(Completed in current milestone)*
- [x] Isolated in-process native FFI libraries (`voxbar_crispasr`, `voxbar_sherpa`, `voxbar_llm`) with `voxbar_shim_capabilities()` bitmask, Windows `_wfopen` UTF-8 loader, and CI builds across Windows, Linux, Android, and iOS.
- [x] `DeviceBenchmarkService` hardware probe + off-UI-thread float32 benchmark + independent ASR/LLM Hybrid Mode advisor (no permanent remote lock).
- [x] Unified `AppState.activateLocalModel()` & off-UI-thread FFI warmup for all local ASR/LLM models.
- [x] React.js-style `Vb*` presentational component library (`lib/ui/components/`) + `docs/UI_DESIGN_SPEC.md`.
- [x] Responsive shell (`AppNavigationRail` / bottom navigation), `NotesListPane`, categorized `SettingsPage`, `SetupWizard`, and per-page `HintCard`s; AppState split into Shell/Settings/Model controllers + LiveCaptureStore.
- [x] Workspace content moved out of `AppState` into 11 domain controllers with an explicit lifecycle (bulk `load()` on startup/restore, `start()` for timers and subscriptions, `dispose()` per domain); the old ~1,800-line delegation facade was removed and every screen/test now calls controllers directly (`AppState` is ~500 lines).
- [x] UI localization via `tx()` / `txf()` (`lib/l10n/ui_text.dart`), compact module pages (calendar event card with a single primary action + ⋯ menu, one AI menu in Docs), Markdown rendering for AI answers, removable sample content (setup wizard toggle + Settings › General), first-launch UI language from the OS locale, and a Chinese sample workspace on Chinese systems.
- [x] CPU/memory budget: lazy per-session transcripts with an LRU cache and SQLite-backed search, idle model unloading, visibility-gated and duty-cycled interim captions, no per-turn full-text re-index, scoped note/module rebuilds and windowed transcripts, cached hardware probe.

### Phase 2 — Real-Time Audio & Hardware Acceleration Hardening *(Next)*
- [ ] Windows WASAPI loopback + mic dual-stream echo-aware mixer (separate "Me" vs "Them" speaker tracks without virtual cable drivers).
- [ ] GPU / NPU backend toggle inside `voxbar_crispasr` & `voxbar_llm` builds: Vulkan / DirectML (Windows), Metal (macOS/iOS), NNAPI / Vulkan (Android), surfaced in `DeviceBenchmarkService` telemetry.
- [ ] Sub-second streaming partial captions via a streaming ASR model (e.g. sherpa-onnx online models) with automatic punctuation.

### Phase 3 — Persistence, Sync & Enterprise Reliability
- [ ] Encrypted local SQLite + FTS5 full-text index for instant search across 10,000+ meeting transcripts.
- [ ] Resumable chunked model downloads with SHA-256 verification and automatic disk-space preflight check.
- [ ] Calendar OAuth connectors (Google Calendar, Microsoft 365 / Outlook, CalDAV) for real-time meeting metadata & attendee pre-fill.
- [ ] Export plugins (Markdown, Obsidian vault, Notion, Slack, Jira/Linear tasks, Webhook JSON).

### Phase 4 — Release Engineering & Store Distribution
- [ ] Code-signed installers & auto-updater: Windows MSIX / Inno Setup, macOS notarized DMG, Linux AppImage/Flatpak, Android Play App Bundle (AAB), iOS TestFlight / App Store.
- [ ] Automated CI smoke tests verifying real FFI library loading (`voxbar_shim_capabilities() != 0`), real audio-to-text inference on a 3-second WAV fixture, and golden widget layout tests across phone & desktop viewports.
- [ ] Crash reporting (opt-in, PII-redacted) and self-contained diagnostics bundle export for support.

# VoxBar — Mature Software Product & Engineering Architecture Plan

> **Product Vision**: A privacy-first, cross-platform AI meeting notepad & voice workspace (Windows, macOS, Linux, iOS, Android) combining a **calm live-note editorial UX** with **zero-`.exe` in-process speech recognition**, **AI from VoxBar Cloud (or the user's own key)**, and **automatic meeting detection**. Repository: `app/` (Flutter), `server/` (VoxBar Cloud, Go), `docs/`.

---

## 1. Functional Scope & Feature Tiers

### Tier 1 — Core Loop (Always 1-Tap Accessible)
| Feature | Capability | Backing Module |
|---|---|---|
| **Live Capture & Streaming Transcript** | Mic + system audio capture (WASAPI loopback, ScreenCaptureKit, PulseAudio/PipeWire monitor, MediaProjection, ReplayKit), an adaptive echo canceller so speech the mic only heard from the speakers isn't transcribed twice, optional noise reduction (DPDFNet), VAD chunking, real-time partial & finalized transcript display while speaking. | `AudioCaptureService`, `AudioPipeline`, `MicEchoCanceller`, `LiveTranscriptionService` |
| **Calm AI Notepad** | Take human rough bullets during a call; tap **Enhance** to merge rough notes + transcript into structured sections, decisions, and action items with editable templates. | `WorkspaceNotepadView`, `MeetingsController`, `AiRouterService` |
| **Ask Across Notes** | Grounded Q&A over current meeting transcript or entire meeting archive with source citations. | `AiRouterService`, `KnowledgeScreen` |
| **Auto Meeting Detection** | Detects a call that is actually happening (desktop): a meeting app (Teams, Zoom, Tencent Meeting, Feishu, DingTalk, Webex, a browser meeting, …) using the microphone, or playing the call audio while you are muted or listening in — the Windows microphone consent store and WASAPI audio sessions, Core Audio's process list on macOS 14.2+, PulseAudio/PipeWire streams on Linux. An app that is merely open does not count; a browser's sound counts only during a calendar meeting with a join link. Prompts in the app and with a system notification (matched to the calendar event on now), records mic + system audio, and stops about a minute after the call ends. Phones do not detect calls (the call app owns the microphone and call audio). | `MeetingDetectorService`, `RecordingController`, `VbMeetingDetectorBanner` |
| **Smart Model Setup & Hardware Advisor** | Speech presets (Light / Balanced / Best) plus an automatic system benchmark (RAM, CPU cores, float32 GFLOPS, FFI engine probe) recommending the speech model; cloud STT (OpenAI, Azure, Groq, Deepgram) as an option. | `DeviceBenchmarkService`, `ModelSetupSheet`, `ModelController` |
| **AI (VoxBar Cloud / own key)** | Email sign-in, Free and Pro plans with a monthly allowance, Stripe upgrade; or the user's own key (OpenAI, Azure OpenAI, Anthropic, Gemini, DeepSeek, Groq, OpenRouter). Private AI mode keeps everything on device (basic extractive summaries). | `CloudController`, `AiRouterService`, `server/` |

### Tier 2 — Places (navigation rail; phone bottom bar + "More")
Five main places and two tools; each job has exactly one home.

| Place | Holds | Entry point |
|---|---|---|
| **Notes** | Meetings *and* documents in one list (type / folder / tag filters), one trash (meetings, documents, Ask AI conversations). | `NotesListPane`, `WorkspaceNotepadView`, `DocumentView` |
| **Tasks** | Tasks, decisions, questions; tags shared with notes. | `TasksBoardScreen` |
| **Calendar** | Sync, meeting prep, take notes; series detected from repeated titles. | `CalendarScreen` |
| **Ask AI** | All conversations; the same `ChatConversation` also powers a note's Ask sheet and the Ctrl+J drawer. | `ChatsScreen` |
| **Memory** | Review inbox, memory cards (with their links), people & companies, imported files. Decisions/questions are tasks, not memories. | `KnowledgeScreen` |
| **Skills & automation** (tool) | One skill library — rewrite text / one meeting / across meetings (briefs) — automation rules (after each meeting: run a skill, send notes to destinations), templates (meeting notes + documents). | `WorkflowsScreen` |
| **Dictation** (tool) | Speak to type; polished by any text skill. | `DictationScreen` |
| **Settings** | General · Speech & models (one `SpeechSetupPanel`, also used by the setup sheet) · Recording · Connections (destinations, share pages, MCP, AI tools) · Privacy (retention, one backup, app lock, sync) · Diagnostics. | `SettingsPage` |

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
│  • ModelController     (speech catalog, downloads, readiness, FFI)      │
│  • CloudController     (VoxBar Cloud account, plan, usage, billing)     │
│  • LiveCaptureStore    (meters, captions, clock, playback notifiers)    │
│  • Domain controllers  (lib/state/controllers/, one per domain):        │
│      meetings · recording · tasks · knowledge · docs · chat ·           │
│      calendar · dictation · automation · security · system             │
│    each extends WorkspaceDomain(app): load() / start() / dispose()      │
├─────────────────────────────────────────────────────────────────────────┤
│  Domain Services Layer (Platform-Uniform Dart Logic)                    │
│  • DeviceBenchmarkService   (RAM/CPU/GFLOPS microbenchmark + fit tiers) │
│  • LiveTranscriptionService (Silero VAD + local/cloud STT + speakers)   │
│  • AiRouterService          (AI routing: VoxBar Cloud / own key / off)  │
│  • ModelDownloadService     (Resumable speech model download + SHA)     │
│  • MeetingDetectorService   (calls: meeting app using the microphone)   │
│  • AudioPipeline            (VAD, echo canceller, denoiser, speakers)   │
│  • LocalDatabase            (SQLite + FTS5 workspace persistence)       │
│  • OpTrace / CrashReporter / UsageStats / DiagnosticsService            │
│                             (spans, crash records, opt-in statistics,   │
│                              support report)                            │
├─────────────────────────────────────────────────────────────────────────┤
│  Zero-.exe Native FFI Runtime (Bundled Isolated Shared Libraries)       │
│  • voxbar_sherpa   (.dll/.so/.dylib/.framework) -> sherpa-onnx          │
│  • voxbar_crispasr (.dll/.so/.dylib/.framework) -> CrispASR             │
│  • Isolation avoids ggml symbol collision; bitmask capability handshake │
│    (`voxbar_shim_capabilities()`) guarantees zero stub false-positives  │
└─────────────────────────────────────────────────────────────────────────┘
```

### State Lifecycle
1. `AppState.initialize()` opens services, then `reloadWorkspaceFromDb()` runs `settingsController.load()` and every `domain.load()` (bulk SQLite queries — one query per table, grouped in memory, not one per session).
2. `models.load()` restores the speech model catalog and readiness; `cloud.load()` restores the VoxBar Cloud session from the OS keystore.
3. Each `domain.start()` begins background work: calendar auto-prep timer, security auto-lock timer, recording stream bindings, tray/hotkey subscriptions.
4. Restores and imports call `reloadWorkspaceFromDb()` again; `dispose()` cancels each domain's own timers and subscriptions.

Controllers reach services and sibling domains through `WorkspaceDomain` getters (`db`, `aiRouter`, `meetings`, `tasks`, …). Widgets select only the slice they render (`StateSelector`, `ValueListenableBuilder`) and call the owning controller directly (`state.system.clearSampleData()`); `AppState` has no per-domain delegation layer.

### Key Architectural Invariants
1. **Single Cross-Platform Speech Logic**: Every platform (Windows, Linux, macOS, Android, iOS) invokes the exact same `activateLocalModel(modelId)` → `NativeFfiEngineService` → `voxbar_crispasr` / `voxbar_sherpa` C ABI pipeline. Zero external `.exe` sidecars.
2. **Speech on the device, AI on the server**:
   - Desktops with ≥16 GB RAM and a strong CPU get Cohere Transcribe 2.0 (full) for the best accuracy; low-end PCs and phones get SenseVoice (≈7× faster than Cohere Nano). Benchmark numbers are in `app/README.md` › Speech Models.
   - AI features name a feature (`summary`, `ask`, `catch_up`, …), never a model; `server/config/models.yaml` maps feature × plan to a model, so models change without an app update. The server stores token counts, never content.
   - Bring-your-own-key stays available; Private AI mode blocks every cloud call and falls back to on-device extraction.
3. **Strict UTF-8 & Off-UI-Thread Execution**: Windows C shim loads models via `_wfopen` (supporting CJK/spaces in user paths), and all model warm-up/inference/benchmarking runs in background Dart isolates so Windows never hits "Not Responding".

---

## 3. UI Architecture Summary

See `docs/UI_DESIGN_SPEC.md` for full design tokens, breakpoints, and `Vb*` component props contracts.
- **Default Landing**: rail + notes list + note on desktop (`>= 1100px`), rail + list/note on tablets, bottom navigation with full-screen notes on phones (`< 640px`).
- **Contextual Awareness**: `VbMeetingDetectorBanner` only appears while a call is on (Teams/Zoom/etc. holding the microphone), offering 1-tap `Take Notes` or `Dismiss`.
- **Visible Modules**: every module is a labelled destination in the navigation rail (desktop/tablet) or bottom bar + More sheet (phone); first visits show a dismissible hint, first launch runs the setup wizard.
- **Transparent Model UX**: speech presets first; `ModelSetupSheet` keeps `VbDeviceBenchmarkCard` + per-model `VbModelFitBadge` rows under "Choose speech models individually". The setup wizard's AI step and Settings › Speech & models show the VoxBar Cloud account (plan, usage, upgrade) or the own-key choice.

---

## 4. Implementation & Release Roadmap to Production Maturity

### Phase 1 — Core Runtime & Architectural Foundation *(Completed in current milestone)*
- [x] Isolated in-process native FFI libraries (`voxbar_crispasr`, `voxbar_sherpa`) with `voxbar_shim_capabilities()` bitmask, Windows `_wfopen` UTF-8 loader, and CI builds across Windows, Linux, macOS, Android, and iOS.
- [x] `DeviceBenchmarkService` hardware probe + off-UI-thread float32 benchmark + speech model advisor.
- [x] Unified `activateLocalModel()` & off-UI-thread FFI warmup for all speech models.
- [x] One home per job: Docs merged into Notes (one list, one trash), one skill library replaces note AI commands / dictation prompts / brief presets, automation rules + destinations replace export rules / connectors / notification channels / workflows, one Ask AI conversation component, Memory reduced to four tabs, tags shared by notes and tasks, one backup, one speech setup UI.
- [x] VoxBar Cloud: Go server (`server/`) with email accounts, rotating refresh tokens, Free/Pro plans and monthly token allowances, per-feature model routing, SSE streaming, Stripe Checkout/Portal/webhooks; app `CloudController` + sign-in sheet + account card; local LLM, embeddings and Ollama/LM Studio support removed.
- [x] React.js-style `Vb*` presentational component library (`lib/ui/components/`) + `docs/UI_DESIGN_SPEC.md`.
- [x] Responsive shell (`AppNavigationRail` / bottom navigation), `NotesListPane`, categorized `SettingsPage`, `SetupWizard`, and per-page `HintCard`s; AppState split into Shell/Settings/Model controllers + LiveCaptureStore.
- [x] Workspace content moved out of `AppState` into 11 domain controllers with an explicit lifecycle (bulk `load()` on startup/restore, `start()` for timers and subscriptions, `dispose()` per domain); the old ~1,800-line delegation facade was removed and every screen/test now calls controllers directly (`AppState` is ~500 lines).
- [x] UI localization via `tx()` / `txf()` (`lib/l10n/ui_text.dart`), compact module pages (calendar event card with a single primary action + ⋯ menu, one AI menu in Docs), Markdown rendering for AI answers, removable sample content (setup wizard toggle + Settings › General), first-launch UI language from the OS locale, and a Chinese sample workspace on Chinese systems.
- [x] CPU/memory budget: lazy per-session transcripts with an LRU cache and SQLite-backed search, idle model unloading, visibility-gated and duty-cycled interim captions, no per-turn full-text re-index, scoped note/module rebuilds and windowed transcripts, cached hardware probe.

### Phase 2 — Real-Time Audio & Hardware Acceleration Hardening
- [x] Mic + system audio as two channels without virtual cable drivers (WASAPI loopback, ScreenCaptureKit, PulseAudio/PipeWire monitor): the mic is "You", system audio is diarized; an adaptive echo canceller (and a text-level filter) keeps the mic's copy of the speakers' sound from being transcribed twice.
- [x] Noise reduction for noisy places (DPDFNet, downloaded on demand) with automatic detection.
- [x] Native crash guard, crash notes per pipeline stage, and a UI stall watchdog.
- [ ] GPU / NPU backend toggle inside `voxbar_crispasr` & `voxbar_sherpa` builds: Vulkan / DirectML (Windows), Metal (macOS/iOS), NNAPI / Vulkan (Android), surfaced in `DeviceBenchmarkService` telemetry.
- [ ] Sub-second streaming partial captions via a streaming ASR model (e.g. sherpa-onnx online models) with automatic punctuation.

### Phase 3 — Persistence, Sync & Enterprise Reliability
- [x] Local SQLite + FTS5 full-text index (CJK substring search), sealable as `.voxdb.enc`; encrypted `.voxvault` backups; end-to-end encrypted WebDAV / LAN sync.
- [x] Resumable model downloads with SHA-256 verification and a disk-space check before downloading and while recording.
- [x] Calendar sync (Google Calendar, Microsoft 365 / Outlook, CalDAV, ICS feeds) with meeting prep and attendee pre-fill.
- [ ] Calendar OAuth sign-in (today a token or ICS URL is pasted).
- [x] Destinations after each meeting (folder / Markdown, Obsidian, Notion, Slack, Teams, Telegram, webhook, desktop notification).
- [ ] Task destinations (Jira, Linear).

### Phase 4 — VoxBar Cloud Launch (overseas first)
- [x] Server image on GHCR with each release; an Azure template (`server/deploy/azure/main.bicep`) and continuous deployment to Azure Container Apps (nightly → staging, stable → production) once configured; Prometheus alert rules (`server/deploy/prometheus/alerts.yml`).
- [ ] Production deployment (managed Postgres, TLS, secrets), Stripe live mode with prices per region, and the voxbar.app checkout landing pages.
- [ ] Privacy policy and terms: drafts in [legal/](legal/) need the operator's details and a legal review.
- [ ] Email verification and password reset; Sign in with Apple / Google.
- [x] Observability: request IDs and traces shared with the app, JSON logs, Prometheus metrics (tokens per feature and model = cost), `/readyz`, problem reports (`FB-` references), opt-in app statistics, service notices and a minimum app version; runbook in [OPERATIONS.md](OPERATIONS.md).
- [ ] Usage dashboards (Grafana) on those metrics.

### Phase 5 — Release Engineering & Store Distribution
- [x] GitHub Releases for every platform on two channels (nightly pre-release from every commit, stable on demand): signed Android APKs and App Bundle, Windows installer and ZIP, Linux AppImage and tarball, macOS DMG, unsigned iOS IPA, with checksums and build-provenance attestations; the app checks for a newer stable release once a day ([RELEASING.md](RELEASING.md)).
- [x] Signing and store uploads wired to switch on with their secrets: Windows code signing, macOS notarization, TestFlight, Google Play internal track.
- [ ] The certificates and accounts themselves: a Windows code-signing certificate, the Apple Developer Program, a Google Play developer account. Then: Flatpak, App Store and Play production releases.
- [x] CI smoke tests with the real FFI libraries (`voxbar_shim_capabilities()`), real speech-to-text, echo, noise, import and crash-guard tests on Windows, Linux and macOS, and a real-time pipeline benchmark.
- [x] Golden screenshot tests (design system, first launch) at phone and desktop sizes; Android release APK started on an emulator; AppImage started on a virtual display.
- [x] Dependency and security hygiene: Dependabot, CodeQL, govulncheck, pinned actions and Flutter, secret scanning.
- [x] Crash reporting (Dart errors, native crashes, UI stalls) and a support report without notes, transcripts or audio, sent from "Report a problem" or copied.

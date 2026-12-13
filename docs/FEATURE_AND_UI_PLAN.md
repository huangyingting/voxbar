# VoxBar Feature & UI Architecture Plan

> **Historical.** This was the original parity plan. The current structure (5 places + 2 tools, merged skills/automation/destinations) is in [PRODUCT_ARCHITECTURE_PLAN.md](PRODUCT_ARCHITECTURE_PLAN.md).

> Derived from static analysis of `/home/azadmin/talkbar/extracted/readable/assets/` (~240 JS modules, 54 routes, 294 backend commands, 3 UI surfaces) mapped onto VoxBar's cross-platform Flutter architecture and existing `Vb*` React-style UI framework (`lib/ui/components/`).

---

## 1. Design Principles

1. **Single Modern UI Framework (`Vb*`)**: All new and updated UI surfaces use `lib/ui/components/` (`VbSurface`, `VbCard`, `VbButton`, `VbIconButton`, `VbSwitch`, `VbSwitchTile`, `VbSegmentedControl`, `VbChip`, `VbSelect`, `VbMenuButton`, `VbInput`, `VbProgressBar`, `VbPageHeader`, `VbEmptyState`, `VbToast`, `VbModal`, `VbModalFrame`, `VbConfirmModal`, `VbPickerModal`, `VbWorkspaceNavItem`, `VbWorkspaceRailSwitcher`) plus focused `Vb*` extensions. No raw `AlertDialog`, `showDialog`, or `showModalBottomSheet`.
2. **Clean Implementation (Zero Legacy / Zero Fallback)**: Consolidate onto `WorkspaceShell` as the sole application shell. Remove unused legacy shell and superseded screen files (`app_shell.dart`, `home_screen.dart`, `sessions_list_screen.dart`, `live_session_screen.dart`, `session_detail_screen.dart`, `session_prep_screen.dart`) after ensuring all capabilities live cleanly in `WorkspaceShell` and its module views.
3. **Pure VoxBar Identity**: Zero legacy third-party naming anywhere; omit upstream paywall, licensing, telemetry, and proprietary account sync while keeping on-device FFI speech, VoxBar Cloud AI and BYOK (Bring Your Own Key) support.
4. **Desktop & Mobile Responsive**: Every view adapts smoothly across Windows/Linux/macOS desktop split layouts and narrow Android/iOS widths with zero horizontal overflow and centered floating `VbModal` dialogs.

---

## 2. Extracted Feature Inventory & Gap Audit

### 2.1 Application Surfaces (3 Surfaces in Extracted Bundle)

| Extracted Surface | Purpose | Current VoxBar Status | Target Action |
|---|---|---|---|
| `index.html` (Main Workspace) | Primary responsive workspace with sidebar navigation, Projects/Topics, Meetings, Notes, Chats, Calendar, Tasks, Dictation, Knowledge, Briefs/Workflows, Settings | `WorkspaceShell` active, but missing `Notes`, `Chats`, Projects/Topics bar, Trash view, Workspace Switcher, Global Chat Drawer, Onboarding & Vault Lock | Extend `WorkspaceShell` to unify all modules & overlays; delete dead `app_shell.dart` |
| `sessionbar.html` (Compact Session Bar) | Persistent floating mini-controller during live recording when navigating away | `CompactSessionBar` exists in `lib/ui/widgets/` but is **not mounted** in `WorkspaceShell` | Restyle with `Vb*` tokens and mount in `WorkspaceShell` overlay stack |
| `overlay.html` (Dictation Overlay HUD) | Compact floating dictation pill with language lock, live preview, polish toggle, copy/insert | `DictationOverlayHud` exists in `lib/ui/widgets/` but is **not mounted** in `WorkspaceShell` and uses raw `FilledButton` | Upgrade with `VbButton` + `dictationPolish` toggle and mount in `WorkspaceShell` |

### 2.2 Domain & Feature Gap Matrix

| Domain | Extracted Reference (`extracted/readable/assets/`) | Current VoxBar State | Implementation Target |
|---|---|---|---|
| **Session Memory Privacy** | `memoryModes`: 4 explicit modes (`normal`, `session_only`, `manual_only`, `sensitive`) controlling live recall, Ask AI, suggestions, and search | Only boolean `privateAiOnly` on `SessionRecord` | Add `SessionMemoryMode` enum (`normal`, `sessionOnly`, `manualOnly`, `sensitive`) on `SessionRecord` + `VbMemoryModeSelector` in session header |
| **Summary Length & Sections** | `SessionSummaryLengthControl` (`short`, `standard`, `detailed`) + `SectionsPanel` (edit/regenerate individual sections, custom instructions) | `AppState` already has `selectOrGenerateSummaryVariant`, `updateSessionSummarySection`, `regenerateSessionSummarySection`, but **unwired** in `WorkspaceNotepadView` | Expose `VbSummaryLengthControl` (`Short` / `Standard` / `Detailed`) and Summary Sections Editor `VbModal` in `WorkspaceNotepadView` |
| **Topics & 16 Color Tokens** | `colorTokens`: 16 named tokens (`slate`, `sky`, `stone`, `teal`, `indigo`, `green`, `yellow`, `blue`, `purple`, `rose`, `lime`, `emerald`, `amber`, `cyan`, `fuchsia`, `pink`) across Topics/Tags | `TopicRecord` & `createTopic`/`toggleSessionTopic`/`setTopicFilter` exist in `AppState`, but **not exposed** in `WorkspaceHomeView` or `WorkspaceNotepadView` | Add `VbColorToken` palette + `VbColorTokenPicker` + `VbTagPill`; add Topic filter strip to sidebar and Topic/Keyword tagging bar to session header |
| **Projects & Session Trash** | `/projects`, `/projects/$projectId`, Trash & Restore for sessions/projects | Only a folder dropdown in `WorkspaceHomeView`; `createProject`, `trashProject`, `restoreProject`, `trashSession`, `restoreSession`, `emptySessionTrash` exist in `AppState` | Add Project Manager `VbModal` (create/trash/restore projects) and Session Trash toggle + restore/empty controls in `WorkspaceHomeView` |
| **Speaker Labels & Markers** | `SpeakerLabelsPanel` (rename, merge, exclude from AI) + timestamped markers + audio playback | `renameSpeakerInSession`, `mergeSpeakersInSession`, `setSpeakerExcludedFromAi`, `addSessionMarker`, `toggleAudioPlayback` exist in `AppState`, **unwired** in `WorkspaceNotepadView` | Add Speaker Labels `VbModal`, live/post-meeting Marker strip, and inline Audio Playback bar in `WorkspaceNotepadView` |
| **Live Layouts** | `LiveLayoutsManagerModal`: switchable layouts (`Notepad`, `Split`, `Transcript Focus`) | `selectLiveLayout` & `LiveLayoutPreset` exist in `AppState`, **unwired** in `WorkspaceNotepadView` | Add `VbSegmentedControl` live/review view switcher (`Notes` / `Split` / `Transcript` / `Tasks`) right inside `WorkspaceNotepadView` |
| **Session Export & Branded Share** | `SessionExportDialog` + `ShareContentDialog`: pick sections (Summary, Transcript, Action Items, My Notes), format (Markdown, JSON, TXT, Branded Share), hide speaker names | `WorkspaceNotepadView` only copies raw markdown | Add centered `SessionExportModal` (`VbModal`) with section checkboxes, hide-speakers switch, format selector, live preview, copy & file export |
| **Standalone Notes & Templates** | `/notes`, `/notes/$noteId`, `NoteTemplatesPanel`, voice memo notes, AI commands, trash | `NotesScreen` (813L) already built with `VbModal` & `VbInput` but **not in `WorkspaceShell`** | Wire `VbWorkspaceModule.standaloneNotes` into `WorkspaceShell` and replace remaining raw buttons with `VbButton` |
| **Dedicated Chats & Global Drawer** | `/chats`, `/chats/$chatId`, `ChatDrawer`, Skills picker, Save-Answer-to-Note, citations | `ChatsScreen` (1021L) and `GlobalChatDrawerOverlay` (367L) exist but are **not in `WorkspaceShell`**; `ChatsScreen` has 10 raw Material button/dialog calls | Wire `VbWorkspaceModule.chats` + `GlobalChatDrawerOverlay` into `WorkspaceShell`; modernize `ChatsScreen` to 100% `Vb*` |
| **Knowledge Base (12 Memory Types)** | `memoryTypes`: 12 structured types (`fact`, `preference`, `decision`, `commitment`, `risk`, `open_question`, `relationship_context`, `instruction`, `key_moment`, `contract_term`, `pricing_detail`, `technical_detail`) + Review Queue | `KnowledgeCategory` only has 6 values (`fact`, `keyMoment`, `preference`, `risk`, `decision`, `workflow`) | Expand `KnowledgeCategory` to all 12 TalkBar memory types (with icons/colors/labels) and update `KnowledgeScreen` filters, card composer & badges |
| **Dictation Polish Parity** | `dictationPolish`: `polishEnabled` + `polishOnInsert` toggles + floating HUD | `DictationScreen` has style presets; missing explicit `polishEnabled` & `polishOnInsert` controls | Add `dictationPolishEnabled` & `dictationPolishOnInsert` to `WorkspaceSettings`, expose in `DictationScreen` and `DictationOverlayHud` |
| **Workspace Switcher & Shortcuts** | Multi-workspace selector + `Ctrl/Cmd+K` palette, `Ctrl/Cmd+N` new meeting, `Ctrl/Cmd+Shift+A` Ask AI drawer, `Ctrl/Cmd+Shift+D` Dictation HUD | Only present in unused legacy `app_shell.dart` | Wire Workspace Switcher modal, global keyboard shortcuts, Vault Lock & Onboarding into `WorkspaceShell` |

---

## 3. UI Framework Extensions (`lib/ui/components/`)

To keep the component library clean, composable, and React-like, add two focused files exported through `vb_components.dart`:

1. **`lib/ui/components/vb_tokens.dart`**
   - `VbColorToken`: all 16 TalkBar semantic color tokens (`slate`, `sky`, `stone`, `teal`, `indigo`, `green`, `yellow`, `blue`, `purple`, `rose`, `lime`, `emerald`, `amber`, `cyan`, `fuchsia`, `pink`) with exact hex values, light/dark surface tints, and lookup by id/hex.
   - `VbColorTokenPicker`: compact 16-swatch wrap grid for selecting topic/project colors inside `VbModal`.
   - `VbTagPill`: color-token badge with optional remove button or active selection state.
2. **`lib/ui/components/vb_session_controls.dart`**
   - `VbMemoryModeSelector`: compact pill + `VbModal` picker for the 4 `SessionMemoryMode` privacy presets with clear capability summary rows (Live Recall, Ask AI, Suggestions, Search).
   - `VbSummaryLengthControl`: `Short` / `Standard` / `Detailed` segmented control backed by `VbSegmentedControl`.

---

## 4. Unified Navigation Architecture (`WorkspaceShell`)

### Primary Modules (`VbWorkspaceModule`)
1. **Meetings** (`notes` — Meetings feed + `WorkspaceNotepadView` split/focus workspace)
2. **Notes** (`standaloneNotes` — Standalone `NotesScreen` + Note Templates + Voice Memos)
3. **Chats** (`chats` — Grounded `ChatsScreen` + Citations + Action Proposals)
4. **Calendar** (`calendar` — `CalendarScreen` + Meeting Prep)
5. **Tasks** (`tasks` — `TasksBoardScreen` Kanban + Labels)
6. **Dictation** (`dictation` — `DictationScreen` + Polish + Styles)
7. **Knowledge** (`knowledge` — `KnowledgeScreen`: 12 Memory Types, Review Queue, Docs, People, Companies)
8. **Workflows** (`workflows` — `WorkflowsScreen`: Rules, Skills, Briefs)
9. **Settings** (`settings` — `SettingsScreen`: Local/Cloud Models, Audio, Privacy, Retention, Diagnostics)

### Persistent Workspace Chrome & Floating Overlays
- **Sidebar Top**: Brand mark + compact **Workspace Switcher** trigger (`VbModal` for switching/creating/trashing workspaces) + quick **Dictation HUD** & **Ask AI Drawer** icon triggers.
- **Global Shortcuts**: `Ctrl/Cmd+N` (New Meeting), `Ctrl/Cmd+Shift+A` (Toggle Ask AI Drawer), `Ctrl/Cmd+Shift+D` (Toggle Dictation Overlay HUD), `Escape` (Close active drawer/overlay).
- **Floating Overlays Stack**:
  - `CompactSessionBar` docked at bottom-center whenever a recording is active outside its meeting note.
  - `DictationOverlayHud` docked at bottom-center when toggled on.
  - `GlobalChatDrawerOverlay` docked at right (desktop) or full-width sheet (mobile) when toggled on.

---

## 5. Phased Implementation Plan

### Phase 1 — Domain Parity & `Vb*` Framework Extensions
- Add `SessionMemoryMode` enum (`normal`, `sessionOnly`, `manualOnly`, `sensitive`) with capability helpers (`allowsLiveRecall`, `allowsAskAi`, `allowsSuggestions`, `allowsSearch`) to `SessionRecord` + `AppState.updateSessionMemoryMode`.
- Expand `KnowledgeCategory` to all 12 TalkBar memory types (`fact`, `preference`, `decision`, `commitment`, `risk`, `openQuestion`, `relationshipContext`, `instruction`, `keyMoment`, `contractTerm`, `pricingDetail`, `technicalDetail`) cleanly across models, catalogs, state, and UI.
- Add `dictationPolishEnabled` and `dictationPolishOnInsert` to `WorkspaceSettings` + `AppState.updateDictationPreferences`.
- Create `lib/ui/components/vb_tokens.dart` (`VbColorToken`, `VbColorTokenPicker`, `VbTagPill`) and `lib/ui/components/vb_session_controls.dart` (`VbMemoryModeSelector`, `VbSummaryLengthControl`), and export them from `vb_components.dart`.

### Phase 2 — Unified `WorkspaceShell`, Floating Overlays & Legacy Cleanup
- Extend `VbWorkspaceModule` with `standaloneNotes` and `chats`.
- Wire `NotesScreen`, `ChatsScreen`, `CompactSessionBar`, `DictationOverlayHud`, `GlobalChatDrawerOverlay`, `WorkspaceSwitcher`, `OnboardingTourDialog`, and global keyboard shortcuts into `WorkspaceShell`.
- Upgrade `CompactSessionBar` and `DictationOverlayHud` to use `Vb*` components (`VbButton`, `VbIconButton`, `VbStatusBadge`, polish toggle).
- Delete unused legacy files (`lib/ui/shell/app_shell.dart`, `lib/ui/screens/home_screen.dart`, `lib/ui/screens/sessions_list_screen.dart`, `lib/ui/screens/live_session_screen.dart`, `lib/ui/screens/session_detail_screen.dart`, `lib/ui/screens/session_prep_screen.dart`) and verify zero dead references.

### Phase 3 — Meetings Sidebar & Rich Session Workspace (`WorkspaceHomeView` & `WorkspaceNotepadView`)
- **Meetings Sidebar (`WorkspaceHomeView`)**:
  - Add horizontal 16-color **Topics** filter strip + `+ Topic` `VbModal` (with `VbColorTokenPicker`).
  - Add **Manage Projects** `VbModal` (create, trash, restore projects).
  - Add **Trash** view toggle for sessions (restore or empty trash).
- **Session Notepad (`WorkspaceNotepadView`)**:
  - Replace 2-state private toggle with `VbMemoryModeSelector` (4 TalkBar memory modes).
  - Add view layout switcher (`Notes` / `Split` / `Transcript` / `Tasks`) so live/completed transcripts, notes, markers, and action items can be worked on side-by-side.
  - Add `VbSummaryLengthControl` (`Short` / `Standard` / `Detailed`) wired to `selectOrGenerateSummaryVariant`.
  - Add **Topics & Keywords** strip (toggle session topics + extract/convert keywords).
  - Add **Summary Sections Editor `VbModal`** (edit/regenerate individual sections).
  - Add **Speaker Labels `VbModal`** (rename speakers, merge speakers, exclude from AI).
  - Add **Session Markers & Inline Audio Playback** bar (add bookmark/decision/risk markers, play/pause/seek local recording).
  - Add **Session Export & Branded Share `VbModal`** (section selection, hide speaker names, format Markdown/JSON/TXT/Share preview).

### Phase 4 — Modernize `ChatsScreen`, `NotesScreen`, `KnowledgeScreen` & `DictationScreen`
- Complete `Vb*` migration on `ChatsScreen` and `NotesScreen` (zero raw Material `FilledButton`/`ElevatedButton`/`OutlinedButton`/`TextButton`/`AlertDialog`).
- Update `KnowledgeScreen` for all 12 memory card types with category filter pills, type icons/tones, and full Review Queue workflow.
- Expose `dictationPolishEnabled` & `dictationPolishOnInsert` in `DictationScreen` and `DictationOverlayHud`.

### Phase 5 — Verification, Tests & Release
- Add focused unit and widget tests for:
  - `SessionMemoryMode` capabilities & persistence
  - 12 `KnowledgeCategory` types & `VbColorToken` palette
  - `WorkspaceShell` unified navigation (`Meetings`, `Notes`, `Chats`, floating `CompactSessionBar`, `DictationOverlayHud`, `GlobalChatDrawerOverlay`)
  - `WorkspaceNotepadView` (4-mode memory privacy, summary length switcher, speaker labels modal, export modal, split layout)
- Run `flutter analyze --no-pub --fatal-infos` (must be 0 issues) and `flutter test` (100% pass).
- Commit with required trailers and push to `origin main`.

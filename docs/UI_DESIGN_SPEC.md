# VoxBar UI Design & React-Style Component Specification

## 1. Design Philosophy: Calm Core, Folded Power

VoxBar follows a **Granola-inspired editorial workspace** with strict **progressive disclosure**:

1. **Primary Surface (80% of screen time)**: A calm warm-parchment notepad (`GranolaShell` → `GranolaHomeView` + `GranolaNotepadView`) focused exclusively on *Record → Live Transcript → Enhance Notes → Ask*.
2. **Folded Full Capabilities (1 click away)**: Mature capabilities — **Automatic Meeting Detection** (Teams / Zoom / Tencent Meeting / Feishu / DingTalk / Webex), **Calendar & Prep**, **Tasks Board**, **Voice Dictation**, **Knowledge Base**, **Workflows**, and **Full Settings** — live inside collapsible `VbWorkspaceRailSwitcher` and contextual banners, never cluttering the writing canvas.
3. **Cross-Platform Parity**: Identical information hierarchy and component contracts across Windows, macOS, Linux, iOS, and Android via responsive breakpoints.

---

## 2. React.js-Style Component Architecture in Flutter

All reusable UI widgets follow the React **Container / Presentational** pattern:

| Layer | Location | Allowed Dependencies | Rules |
|---|---|---|---|
| **Atoms & Molecules (`Vb*`)** | `lib/ui/components/` | `package:material_ui/material_ui.dart`, `VoxbarColors`, pure value models | **Zero `AppState` imports**, **Props-Down / Callbacks-Up** only, `const` constructors, stateless unless holding ephemeral UI state (e.g., accordion open/closed). |
| **Feature Containers** | `lib/ui/granola/`, `lib/ui/widgets/`, `lib/ui/screens/` | `AppState` via `ListenableBuilder`, `Vb*` components | Bind `AppState` slices to `Vb*` props, dispatch user intents back to `AppState` methods, own navigation & modal sheets. |

### Core Component Inventory (`lib/ui/components/`)

| Component | React Equivalent | Props-Down | Callbacks-Up |
|---|---|---|---|
| `VbSurface` | `<Surface tone radius padding>` | `tone`, `padding`, `radius`, `backgroundColor`, `borderColor`, `child` | `onTap` |
| `VbStatusBadge` | `<Badge tone icon showDot compact>` | `label`, `tone`, `icon`, `showDot`, `compact` | — |
| `VbSectionHeader` | `<SectionHeader title trailing>` | `title`, `trailing`, `padding` | — |
| `VbCollapsibleSection` | `<Accordion title subtitle badge>` | `title`, `subtitle`, `leadingIcon`, `badge`, `initiallyExpanded`, `child` | internal fold toggle |
| `VbModelStatusPill` | `<ModelStatusPill label isReady isHybrid>` | `label`, `isReady`, `isHybrid`, `fullWidth` | `onTap` |
| `VbMeetingDetectorBanner` | `<MeetingDetectorBanner appName>` | `appName`, `isChinese`, `compact` | `onStartRecording`, `onDismiss` |
| `VbDeviceBenchmarkCard` | `<BenchmarkAdvisorCard report isRunning>` | `report`, `isRunning`, `isChinese` | `onRerun`, `onApplyRecommended`, `onSwitchToCloudLlmTab` |
| `VbModelFitBadge` | `<ModelFitBadge fit>` | `fit`, `isChinese` | — |
| `VbWorkspaceRailSwitcher` | `<WorkspaceNav activeModule items>` | `activeModule`, `items`, `isChinese`, `initiallyExpanded` | `onSelect(VbWorkspaceModule)` |

---

## 3. Design Tokens (`VoxbarColors`)

- **Surfaces**: `canvas` (`#F7F7F2` light / `#141412` dark), `rail` (`#F2F2EC` / `#161613`), `paper` (`#FFFFFF` / `#1C1C19`), `elevated` (`#EFEFE8` / `#252521`), `border` (`#E6E4DC` / `#2F2F2A`).
- **Semantic Accents (`VbTone`)**:
  - `accent`: `olive` (`#5B6F00` / `#A7BE3B`) on `oliveSoft`
  - `success`: `decisionGreen` (`#3E6B1E` / `#84CC5C`)
  - `info`: `questionBlue` (`#2563EB` / `#60A5FA`) — used for **Hybrid Mode (Local ASR + Cloud LLM)**
  - `warning`: `followUpAmber` (`#D98218` / `#F5B742`) — used for "Tight on this device"
  - `danger`: `liveRed` (`#D93838` / `#EF5350`) — used for Live recording dot & "Cloud suggested"
- **Typography Scale**:
  - Document Title: `26px` w700
  - Section Title: `15–16px` w700
  - Body / Notes: `14–15px` w400, line-height `1.55`
  - UI Labels / Controls: `12–13.5px` w600
  - Uppercase Eyebrow / Metadata: `10.5–11.5px` w600–w700, tracking `0.9`
- **Spacing & Radii**: 4px base grid (`6 / 8 / 10 / 12 / 14 / 16 / 20`), radii `8px` (buttons), `12px` (cards/banners), `14px` (surfaces), `999px` (pills).

---

## 4. Responsive Breakpoints & Threading Rules

| Breakpoint | Layout | Navigation |
|---|---|---|
| `>= 820px` (Desktop / Tablet Landscape) | Two-column split: `272px` left rail (`GranolaHomeView` + folded `VbWorkspaceRailSwitcher` + `VbMeetingDetectorBanner`) + flexible right canvas (`GranolaNotepadView` or active workspace module). | In-place switching inside the right canvas; zero page push lag. |
| `< 820px` (Phone / Narrow Window) | Single-column feed (`GranolaHomeView`) with top `VbModelStatusPill`, contextual `VbMeetingDetectorBanner`, and folded `VbWorkspaceRailSwitcher`. | Tapping a note or module switches smoothly to the detail view with a single back bar. |

### Flutter Best Practices & Anti-Freeze Rules
1. **Zero UI-thread blocking**: Hardware benchmarks (`DeviceBenchmarkService`), native FFI inference/warmup (`MobileFfiEngineService`), and audio resampling run inside `Isolate.run` / worker isolates.
2. **Scoped rebuilds**: Subscribe to `AppState` at container boundaries using `ListenableBuilder`; keep leaf `Vb*` widgets pure and cheap to diff.
3. **Never hard-lock user model choice**: Benchmark recommendations advise **Full Local** or **Hybrid (Local ASR + Cloud LLM)** with clear fit badges, while every downloaded local model remains selectable and switchable in 1 tap.

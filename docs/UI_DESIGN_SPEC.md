# VoxBar UI Design & React-Style Component Specification

## 1. Design Philosophy: Calm Core, Visible Navigation

VoxBar follows a **calm editorial workspace** design with strict **progressive disclosure**:

1. **Primary Surface (80% of screen time)**: A calm warm-parchment notepad (`WorkspaceShell` → `WorkspaceHomeView` + `WorkspaceNotepadView`) focused exclusively on *Record → Live Transcript → Enhance Notes → Ask*.
2. **Every destination visible, icon + label**: Notes, Tasks, Calendar, Ask AI, Memory, Docs, Dictation, Automate and Settings are always one tap away in the navigation rail (desktop/tablet) or bottom bar + "More" sheet (phone). Nothing is hidden behind a collapsed switcher; secondary note actions live in a single ⋯ menu.
3. **Self-explaining pages**: the first visit to each page shows a dismissible `HintCard` ("what is this / how to use it"), first launch runs the 4-step `SetupWizard` (language → speech engine → recording → ready), empty states explain the next step, and status messages surface as snackbars.
4. **Cross-Platform Parity**: Identical information hierarchy and component contracts across Windows, macOS, Linux, iOS, and Android via responsive breakpoints.

---

## 2. React.js-Style Component Architecture in Flutter

All reusable UI widgets follow the React **Container / Presentational** pattern:

| Layer | Location | Allowed Dependencies | Rules |
|---|---|---|---|
| **Atoms & Molecules (`Vb*`)** | `lib/ui/components/` | `package:material_ui/material_ui.dart`, `VoxbarColors`, pure value models | **Zero `AppState` imports**, **Props-Down / Callbacks-Up** only, `const` constructors, stateless unless holding ephemeral UI state (e.g., accordion open/closed). |
| **Feature Containers** | `lib/ui/shell/`, `lib/ui/notes/`, `lib/ui/settings/`, `lib/ui/onboarding/`, `lib/ui/workspace/`, `lib/ui/widgets/`, `lib/ui/screens/` | Controllers (`AppState.shell`, `.settingsController`, `.models`, `.live`, and the domain controllers `.meetings`, `.calendar`, `.system`, …) via `StateSelector` / `ValueListenableBuilder`, `Vb*` components | Select only the slice they render, dispatch intents to controllers, own navigation & modal sheets. |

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

---

## 3. Design Tokens (`VoxbarColors`)

- **Surfaces & Contrast (WCAG AA >= 4.5:1)**:
  - `canvas` (`#F7F7F2` light / `#141412` dark), `rail` (`#F2F2EC` / `#161613`), `paper` (`#FFFFFF` / `#1C1C19`), `elevated` (`#EFEFE8` / `#252521`), `border` (`#E6E4DC` / `#2F2F2A`).
  - `ink` (`#181816` / `#F2F1EC`), `inkSecondary` (`#4A4942` / `#C4C2B9`), `inkMuted` (`#6B6961` light ~5.4:1 / `#97948C` dark ~5.6:1 — AA compliant on both `canvas` and `paper`).
- **Semantic Accents (`VbTone`)**:
  - `accent`: `olive` (`#5B6F00` / `#A7BE3B`) on `oliveSoft`
  - `success`: `decisionGreen` (`#3E6B1E` / `#84CC5C`)
  - `info`: `questionBlue` (`#2563EB` / `#60A5FA`) — used for **Hybrid Mode (Local ASR + Cloud LLM)**
  - `warning`: `followUpAmber` (`#D98218` / `#F5B742`) — used for "Tight on this device"
  - `danger`: `liveRed` (`#D93838` / `#EF5350`) — used for Live recording dot & "Cloud suggested"
- **Bundled Cross-Platform Typography (`VoxbarTypography`, SIL OFL 1.1)**:
  - Primary Latin UI: bundled static **Inter** (`Inter-Regular.ttf` 400, `Inter-Medium.ttf` 500, `Inter-SemiBold.ttf` 600, `Inter-Bold.ttf` 700) — consistent metrics and anti-aliasing across Windows, Linux, macOS, Android, and iOS.
  - Primary Chinese / CJK Fallback: bundled static **Noto Sans SC** (`NotoSansSC-Regular.otf` 400, `NotoSansSC-Medium.otf` 500, `NotoSansSC-Bold.otf` 700) first in `ThemeData.fontFamilyFallback` so mixed Chinese/English notes never drop to jagged system fallback fonts.
  - Monospace & Timers: bundled static **JetBrains Mono** (`JetBrainsMono-Regular.ttf` 400, `JetBrainsMono-Medium.ttf` 500) via `VoxbarTypography.mono(...)` with `FontFeature.tabularFigures()` for live `MM:SS` timers and transcript timestamps.
  - Type Scale:
    - Document Title (`headlineMedium`): `26px` w700, line-height `1.28`, tracking `-0.45`
    - Section Title (`titleLarge` / `titleMedium`): `18px` / `15px` w600
    - Editorial Notes (`bodyLarge` / `bodyMedium`): `15.5px` (height `1.65`) / `14px` (height `1.58`) w400 — tuned for comfortable long-form Chinese & English reading
    - UI Labels / Controls: `12–13.5px` w500–w600
    - Uppercase Eyebrow / Metadata: `10.5–11.5px` w600–w700, tracking `0.9`
- **Spacing & Radii**: 4px base grid (`6 / 8 / 10 / 12 / 14 / 16 / 20`), radii `8px` (buttons), `12px` (cards/banners), `14px` (surfaces), `999px` (pills).

---

## 4. Responsive Breakpoints & Threading Rules

| Breakpoint | Layout | Navigation |
|---|---|---|
| `>= 1100px` (Desktop) | 76px `AppNavigationRail` (icon + label, model status + Settings pinned bottom) + 340px `NotesListPane` + note canvas. | Rail destinations switch in place. |
| `640–1100px` (Tablet / half-screen) | Rail + 300px list + note when content ≥ 760px, otherwise list → note. | Same rail. |
| `< 640px` (Phone) | Bottom `NavigationBar` (Notes, Tasks, Ask AI, Memory, More), floating "New note" button; notes open full-screen with a back button. | "More" sheet lists remaining destinations with one-line descriptions. |

### Desktop Keyboard Shortcuts (`WorkspaceShell`)
- `Ctrl/⌘ + N`: Create a fresh meeting note immediately.
- `Ctrl/⌘ + K`: Focus the sidebar note search bar.
- `Esc`: Clear active search or return to the primary Notes view.

### Usability & Safety Guardrails
1. **Non-destructive deletion**: Deleting a note immediately offers a 5-second **Undo** SnackBar that restores the note and reopens it.
2. **Recoverable empty states**: Filtered search empty states in both the Note Feed and Transcript drawer always offer a 1-tap **Clear filters** button.
3. **Zero-click status clarity**: Active recording shows a tabular-figures `MM:SS` timer and accurate **Pause / Resume** state; Enhanced notes expose 1-tap **Copy summary** / **Template** / task progress; Ask AI surfaces the active engine badge (`Local AI` / `Cloud AI` / `Private local` / `Offline fallback`) and 1-tap reply copy.
4. **Narrow-screen resilience**: Settings theme picker stacks full-width vertically so 360–390px viewports never clip or overflow; API key inputs provide show/hide toggles and blank-key validation.
5. **One primary action per card**: List cards (calendar events, notes) expose a single primary button; secondary actions (prep, snooze, status, delete) live in a ⋯ `VbMenuButton`. `VbPageHeader` collapses secondary header buttons into ⋯ below 600px, and the Docs editor groups all AI rewrites in one **AI ▾** menu.
6. **Localized labels**: UI strings go through `tx('English')` (or `txf('… {0} …', [value])` when a value is embedded) from `lib/l10n/ui_text.dart`; add the Chinese text to `UiText._zh`. Built-in catalog names (templates, presets, skills, labels) are translated at display time, so user-created names pass through unchanged.
7. **Sample content is optional**: The setup wizard offers "Keep sample content"; Settings › General can remove it later (`SystemController.clearSampleData`). Removal only touches the fixed sample IDs and is remembered so samples are never re-seeded. Samples are seeded in the first-launch UI language (Chinese systems get Chinese samples).

### Flutter Best Practices & Anti-Freeze Rules
1. **Zero UI-thread blocking**: Hardware benchmarks (`DeviceBenchmarkService`), native FFI inference/warmup (`NativeFfiEngineService`), and audio resampling run inside `Isolate.run` / worker isolates.
2. **Scoped rebuilds**: Use `StateSelector` to rebuild only when the selected slice changes; high-frequency values (download bytes, recording clock, meters, captions, playback) go through dedicated `ValueNotifier`s, never `AppState.notifyListeners`; keep leaf `Vb*` widgets pure and cheap to diff.
3. **Never hard-lock user model choice**: Benchmark recommendations advise **Full Local** or **Hybrid (Local ASR + Cloud LLM)** with clear fit badges, while every downloaded local model remains selectable and switchable in 1 tap.

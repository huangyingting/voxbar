# VoxBar UI Design & React-Style Component Specification

## 1. Design Philosophy: Calm Core, Visible Navigation

VoxBar follows a **calm editorial workspace** design with strict **progressive disclosure**:

1. **Primary Surface (80% of screen time)**: A calm warm-parchment notepad (`WorkspaceShell` → `WorkspaceHomeView` + `WorkspaceNotepadView`) focused exclusively on *Record → Live Transcript → Enhance Notes → Ask*.
2. **Every destination visible, icon + label**: Notes, Tasks, Calendar, Ask AI and Memory, then the Skills and Dictation tools, and Settings are always one tap away in the navigation rail (desktop/tablet) or bottom bar + "More" sheet (phone). Nothing is hidden behind a collapsed switcher; secondary note actions live in a single ⋯ menu.
3. **Self-explaining pages**: the first visit to each page shows a dismissible `HintCard` ("what is this / how to use it"), first launch runs the 4-step `SetupWizard` (language → speech engine → recording → ready), empty states explain the next step, and status messages surface as snackbars.
4. **Cross-Platform Parity**: Identical information hierarchy and component contracts across Windows, macOS, Linux, iOS, and Android via responsive breakpoints.

---

## 2. React.js-Style Component Architecture in Flutter

All reusable UI widgets follow the React **Container / Presentational** pattern:

| Layer | Location | Allowed Dependencies | Rules |
|---|---|---|---|
| **Atoms & Molecules (`Vb*`)** | `lib/ui/components/` | `package:material_ui/material_ui.dart`, `VoxbarColors`, pure value models | **Zero `AppState` imports**, **Props-Down / Callbacks-Up** only, `const` constructors, stateless unless holding ephemeral UI state (e.g., accordion open/closed). |
| **Feature Containers** | `lib/ui/shell/`, `lib/ui/notes/`, `lib/ui/settings/`, `lib/ui/onboarding/`, `lib/ui/workspace/`, `lib/ui/widgets/`, `lib/ui/screens/` | Controllers (`AppState.shell`, `.settingsController`, `.models`, `.live`, and the domain controllers `.meetings`, `.calendar`, `.system`, …) via `StateSelector` / `ValueListenableBuilder`, `Vb*` components | Select only the slice they render, dispatch intents to controllers, own navigation & modal sheets. |

### Component inventory (`lib/ui/components/`, one import: `vb_components.dart`)

Use these; the Material widgets underneath them are an implementation detail. `test/ui/design_system_test.dart` fails when a screen uses Material buttons, chips or dialogs, or hard-coded colours, directly.

| Need | Use | Notes |
| --- | --- | --- |
| An action | `VbButton` | Variants: `primary` (the one main action of a view), `secondary` (other actions), `ghost` (tertiary, inline links), `outline`, `accent`, `danger` (destructive, after a confirm). Sizes `xs`/`sm`/`md`/`lg`: `sm` in cards and settings rows, `xs` in dense rows. `loading` while it runs. |
| An icon-only action | `VbIconButton` | Always with a `tooltip`. |
| More actions | `VbMenuButton` + `VbMenuItem` | Secondary actions of a card or page: one primary button, the rest in ⋯. On phones, `VbNative.actionSheet` with `VbSheetAction`. |
| A state or count | `VbStatusBadge` | `tone` from `VbTone` (neutral, accent, success, warning, danger, info); `compact` in rows. Not tappable. |
| A filter or a removable tag | `VbChip` | `selected` + `onTap` for filters, `onDelete` for removable items; `VbTopicChip` for coloured topics. |
| Text input | `VbInput` | `label` above, `hint` inside, `errorText` below; multi-line with `minLines`/`maxLines`. |
| A choice | `VbSegmentedControl` (2–4 options, visible), `VbSelect` (more), `VbPickerModal` (long or searchable lists), `VbChoiceCard` (choices that need a line of explanation) | |
| On/off | `VbSwitchTile` (title + subtitle) or `VbSwitch` (beside a label you lay out) | |
| A container | `VbCard` (titled section of a page), `VbSurface` (a plain toned area), `VbCollapsibleSection` (advanced or long content, closed by default) | |
| Page structure | `VbPageHeader`, `VbSectionHeader`, `VbResponsiveGrid` | The header folds secondary actions into ⋯ below 600 px. |
| Nothing to show | `VbEmptyState` | Says what goes here and how to get it, with an action when there is one. |
| A dialog | `VbModal.show` + `VbModalFrame` | A centred dialog on computers, a sheet on phones. `VbConfirmModal` for yes/no, destructive ones in `danger`. Never `showDialog`/`AlertDialog`. |
| Progress | `VbProgressBar`; `VbWaveform` for audio | |
| Text with formatting | `VbMarkdownText` | |

### Telling the user something

| Situation | Pattern |
| --- | --- |
| An action finished, or failed in a way that needs no decision | A toast (`message()` from a controller, `VbToast.show` in a widget): one sentence, past tense ("Report sent."). |
| Something about the current page that lasts (recording interrupted, still recording?, an update or a service notice) | An inline notice in place (the notes list's notice cards, the live note's notice row) with at most one action, and a close button when it can be dismissed. |
| A decision is needed before going on | `VbConfirmModal`. |
| Setup is missing | An empty state or notice that says what to set up, with the button that does it. |

Error text says **what happened and what to do**: "VoxBar Cloud is not reachable. Check your connection." Failures on VoxBar Cloud's side end with the reference support needs: "The AI service is not responding. Try again. (ref 3f9a1c2b)". Never show raw exceptions or codes alone. All of it goes through `tx`/`txf` (see Localized labels below).

---

## 3. Design Tokens

Colours come from `context.vox` (`VoxbarColors`), sizes from `VbFont`, radii from `VbRadius` (both in `lib/theme/voxbar_theme.dart`). Screens don't write colour values or one-off numbers: the design lint test allows no hard-coded colours outside `lib/ui/components` and the theme, and lets the remaining one-off font sizes and radii only go down (a per-file baseline).

- **Surfaces & Contrast (WCAG AA >= 4.5:1)**:
  - `canvas` (`#F7F7F2` light / `#141412` dark), `rail` (`#F2F2EC` / `#161613`), `surface` (`#FFFFFF` / `#1C1C19`), `elevated` (`#EFEFE8` / `#252521`), `border` (`#E6E4DC` / `#2F2F2A`).
  - `ink` (`#1A1A17` / `#F3F2EC`), `inkSecondary`, `inkMuted` (`#6B6961` light ~5.4:1 / `#97948C` dark ~5.6:1, AA on both `canvas` and `surface`).
- **Semantic accents (`VbTone`)**:
  - `accent`: `olive` (`#5B6F00` / `#A7BE3B`) on `oliveSoft`
  - `success`: `decisionGreen` (`#3E6B1E` / `#84CC5C`)
  - `info`: `questionBlue` (`#2563EB` / `#60A5FA`)
  - `warning`: `followUpAmber` (`#D98218` / `#F5B742`)
  - `danger`: `liveRed` (`#D93838` / `#EF5350`): the live recording dot, destructive actions
- **On a fill**: `onAccent` for text and icons on an accent fill (white on a dark accent, near-black on a light one: the dark theme's olive or a light custom accent); `onColor` (white) on saturated fills such as the live red or a colour swatch. Never `Colors.white`/`Colors.black`.
- **Type scale (`VbFont`)**: `micro` 10.5 (eyebrows, smallest metadata) · `caption` 11.5 (badges, timestamps, helper text) · `small` 12 (secondary lines) · `label` 12.5 (control labels, card text) · `body` 13 (UI text) · `bodyStrong` 13.5 (emphasised UI text, list titles) · `reading` 14 (inputs, longer text in cards) · `title` 15 (card and section titles) · `heading` 18 · `display` 22 (page titles). Document text uses the theme's text styles (`headlineMedium` 26, `bodyLarge` 15.5 / 1.65 for notes).
- **Bundled fonts (SIL OFL 1.1)**: **Inter** for Latin UI, **Noto Sans SC** first in `fontFamilyFallback` for Chinese, **JetBrains Mono** via `VoxbarTypography.mono(...)` with tabular figures for timers and timestamps.
- **Radii (`VbRadius`)**: `xs` 6 (small marks) · `sm` 8 (buttons, inputs) · `md` 10 (rows, small cards) · `lg` 12 (cards, banners) · `xl` 14 (surfaces, sheets) · `pill` 999.
- **Spacing**: a 4 px grid (`4 / 6 / 8 / 10 / 12 / 14 / 16 / 20 / 24`).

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
3. **Never hard-lock user model choice**: Benchmark recommendations suggest a speech model with clear fit badges, while every downloaded speech model remains selectable and switchable in 1 tap.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The design system holds (docs/UI_DESIGN_SPEC.md): buttons, badges and
/// modals come from `lib/ui/components`, colours from the theme, and text
/// sizes and radii from `VbFont` / `VbRadius`. One-off sizes and radii
/// that predate the tokens may only go away: each file's count can't grow
/// (lower the baseline below when you remove some).
void main() {
  final files = {
    for (final f in Directory('lib/ui').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart'))
        f.path.replaceAll(r'\\', '/'): f.readAsStringSync(),
  };
  bool inComponents(String path) => path.startsWith('lib/ui/components/');

  test('buttons, chips and dialogs are the Vb ones', () {
    final raw = RegExp(
      r'(?<![A-Za-z])(ElevatedButton|FilledButton|OutlinedButton|TextButton|'
      r'Chip|ActionChip|FilterChip|ChoiceChip|InputChip|AlertDialog)\s*[.(]|'
      r'\bshowDialog\s*[<(]',
    );
    final found = [
      for (final e in files.entries)
        if (!inComponents(e.key))
          for (final m in raw.allMatches(e.value))
            '${e.key}:${_line(e.value, m.start)} ${m[0]}',
    ];
    expect(found, isEmpty, reason: 'use VbButton, VbStatusBadge, VbModal');
  });

  test('colours come from the theme', () {
    final raw = RegExp(r'Colors\.(?!transparent\b)\w+|Color\(0x');
    final found = [
      for (final e in files.entries)
        if (!inComponents(e.key))
          for (final m in raw.allMatches(e.value))
            '${e.key}:${_line(e.value, m.start)} ${m[0]}',
    ];
    expect(
      found,
      isEmpty,
      reason: 'use context.vox (ink, accent, onAccent, onColor, liveRed…)',
    );
  });

  test('text sizes and radii come from VbFont and VbRadius', () {
    final grew = <String>[];
    for (final e in files.entries) {
      final fonts = RegExp(r'fontSize: \d').allMatches(e.value).length;
      final radii = RegExp(r'BorderRadius\.circular\(\d')
          .allMatches(e.value)
          .length;
      if (fonts > (_fontBaseline[e.key] ?? 0)) {
        grew.add(
          '${e.key}: $fonts fontSize numbers (was ${_fontBaseline[e.key] ?? 0})',
        );
      }
      if (radii > (_radiusBaseline[e.key] ?? 0)) {
        grew.add(
          '${e.key}: $radii radius numbers (was ${_radiusBaseline[e.key] ?? 0})',
        );
      }
    }
    expect(grew, isEmpty, reason: 'use VbFont.* and VbRadius.*');
  });
}

int _line(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;

/// One-off text sizes per file, as of the tokens' introduction.
const _fontBaseline = <String, int>{
  'lib/ui/components/vb_controls.dart': 4,
  'lib/ui/components/vb_layout.dart': 1,
  'lib/ui/components/vb_modal.dart': 1,
  'lib/ui/notes/document_view.dart': 1,
  'lib/ui/notes/note_outputs.dart': 1,
  'lib/ui/notes/notes_list_pane.dart': 4,
  'lib/ui/notes/subject_page.dart': 1,
  'lib/ui/onboarding/setup_wizard.dart': 2,
  'lib/ui/screens/calendar_screen.dart': 3,
  'lib/ui/screens/dictation_screen.dart': 1,
  'lib/ui/screens/tasks_board_screen.dart': 1,
  'lib/ui/settings/settings_page.dart': 3,
  'lib/ui/shell/app_navigation.dart': 1,
  'lib/ui/widgets/compact_session_bar.dart': 1,
  'lib/ui/widgets/global_chat_drawer.dart': 1,
  'lib/ui/widgets/model_preset_picker.dart': 1,
  'lib/ui/workspace/cloud_ai.dart': 2,
  'lib/ui/workspace/command_palette.dart': 4,
  'lib/ui/workspace/interrupted_recording_dialog.dart': 1,
  'lib/ui/workspace/workspace_ask_sheet.dart': 1,
  'lib/ui/workspace/workspace_diagnostics_sheet.dart': 10,
  'lib/ui/workspace/workspace_notepad_view.dart': 10,
  'lib/ui/workspace/workspace_session_modals.dart': 1,
  'lib/ui/workspace/workspace_shell.dart': 1,
  'lib/ui/workspace/workspace_transcript_sheet.dart': 1,
};

/// One-off radii per file, as of the tokens' introduction.
const _radiusBaseline = <String, int>{
  'lib/ui/chat/chat_conversation.dart': 2,
  'lib/ui/components/vb_controls.dart': 2,
  'lib/ui/components/vb_layout.dart': 1,
  'lib/ui/components/vb_modal.dart': 2,
  'lib/ui/components/vb_session_controls.dart': 3,
  'lib/ui/notes/document_view.dart': 1,
  'lib/ui/onboarding/setup_wizard.dart': 1,
  'lib/ui/screens/settings_screen.dart': 1,
  'lib/ui/shell/app_navigation.dart': 1,
  'lib/ui/widgets/compact_session_bar.dart': 2,
  'lib/ui/widgets/dictation_overlay_hud.dart': 2,
  'lib/ui/widgets/global_chat_drawer.dart': 2,
  'lib/ui/widgets/model_preset_picker.dart': 1,
  'lib/ui/workspace/cloud_ai.dart': 2,
  'lib/ui/workspace/command_palette.dart': 1,
  'lib/ui/workspace/interrupted_recording_dialog.dart': 1,
  'lib/ui/workspace/workspace_diagnostics_sheet.dart': 1,
  'lib/ui/workspace/workspace_notepad_view.dart': 2,
  'lib/ui/workspace/workspace_transcript_sheet.dart': 1,
};

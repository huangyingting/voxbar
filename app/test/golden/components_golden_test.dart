@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/components/vb_components.dart';

/// The design system's building blocks, light and dark, at a phone and a
/// desktop width. A change to a token, a component or the theme shows up
/// here as a picture. Update with
/// `flutter test --update-goldens --tags golden` and look at the diff.
void main() {
  for (final (name, size) in [
    ('phone', const Size(390, 1500)),
    ('desktop', const Size(1100, 1000)),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('components, $name, ${brightness.name}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: VoxbarTheme.build(brightness),
            home: const _Gallery(),
          ),
        );
        // The loading spinner never settles; time is fake, so a fixed
        // step draws the same frame every run.
        await tester.pump(const Duration(milliseconds: 400));
        await expectLater(
          find.byType(_Gallery),
          matchesGoldenFile(
            'goldens/components_${name}_${brightness.name}.png',
          ),
        );
      });
    }
  }
}

class _Gallery extends StatelessWidget {
  const _Gallery();

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final wide = MediaQuery.sizeOf(context).width > 700;
    final columns = [
      _section(context, 'Buttons', [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in VbButtonVariant.values)
              VbButton(label: v.name, variant: v, onPressed: () {}),
            const VbButton(label: 'Disabled', onPressed: null),
            VbButton(
              label: 'With icon',
              icon: Icons.send_rounded,
              size: VbButtonSize.sm,
              onPressed: () {},
            ),
            VbButton(label: 'Loading', loading: true, onPressed: () {}),
          ],
        ),
      ]),
      _section(context, 'Badges and chips', [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final t in VbTone.values)
              VbStatusBadge(label: t.name, tone: t, showDot: true),
            VbChip(label: 'Selected', selected: true, onTap: () {}),
            VbChip(label: 'Chip', onTap: () {}),
          ],
        ),
      ]),
      _section(context, 'Inputs', [
        VbInput(
          controller: TextEditingController(text: 'Weekly sync'),
          label: 'Title',
          prefixIcon: Icons.edit_outlined,
        ),
        const SizedBox(height: 10),
        VbInput(
          controller: TextEditingController(),
          label: 'Email',
          hint: 'you@example.com',
        ),
        const SizedBox(height: 10),
        VbSegmentedControl<int>(
          value: 1,
          expand: true,
          options: const [
            VbSegmentOption(value: 0, label: 'Sign in'),
            VbSegmentOption(value: 1, label: 'Create account'),
          ],
          onChanged: (_) {},
        ),
        VbSwitchTile(
          value: true,
          onChanged: (_) {},
          title: 'Include the diagnostic report',
          subtitle: 'No notes, transcripts or audio.',
        ),
        const VbProgressBar(value: 0.62, label: 'Downloading SenseVoice'),
      ]),
      _section(context, 'Cards and text', [
        VbCard(
          title: 'Speech-to-text not set up',
          subtitle: 'Download an on-device speech model',
          leadingIcon: Icons.mic_off_outlined,
          tone: VbTone.warning,
          child: Text(
            '会议纪要 · 中文排版 · Mixed 中英文 text',
            style: TextStyle(fontSize: VbFont.body, color: c.ink),
          ),
        ),
        const SizedBox(height: 12),
        const VbEmptyState(
          icon: Icons.notes_rounded,
          title: 'No notes yet',
          subtitle: 'Record a meeting or import a recording.',
        ),
      ]),
      _section(context, 'Modal', [
        VbModalFrame(
          title: 'Report a problem',
          subtitle: 'Tell us what happened.',
          icon: Icons.support_agent_rounded,
          onClose: () {},
          body: Text(
            'The VoxBar team reads every report.',
            style: TextStyle(fontSize: VbFont.body, color: c.inkSecondary),
          ),
          actions: [
            VbButton(
              label: 'Copy report',
              variant: VbButtonVariant.ghost,
              onPressed: () {},
            ),
            VbButton(label: 'Send', onPressed: () {}),
          ],
        ),
      ]),
    ];
    return Scaffold(
      backgroundColor: c.canvas,
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: columns.sublist(0, 3))),
                  const SizedBox(width: 16),
                  Expanded(child: Column(children: columns.sublist(3))),
                ],
              )
            : Column(children: columns),
      ),
    );
  }

  Widget _section(BuildContext context, String title, List<Widget> children) {
    final c = context.vox;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: VbFont.label,
              fontWeight: FontWeight.w600,
              color: c.inkMuted,
            ),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

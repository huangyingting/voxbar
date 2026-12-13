import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';

/// Icon, label, and plain-language purpose of each top-level destination.
///
/// The description answers "what is this page for?" and the tips answer
/// "how do I use it?" — both are shown the first time a page is opened.
class DestinationInfo {
  const DestinationInfo({
    required this.destination,
    required this.icon,
    required this.selectedIcon,
    required this.labelZh,
    required this.labelEn,
    required this.descriptionZh,
    required this.descriptionEn,
    this.tipsZh = const [],
    this.tipsEn = const [],
  });

  final AppDestination destination;
  final IconData icon;
  final IconData selectedIcon;
  final String labelZh;
  final String labelEn;
  final String descriptionZh;
  final String descriptionEn;
  final List<(IconData, String)> tipsZh;
  final List<(IconData, String)> tipsEn;

  String label(bool zh) => zh ? labelZh : labelEn;
  String description(bool zh) => zh ? descriptionZh : descriptionEn;
  List<(IconData, String)> tips(bool zh) => zh ? tipsZh : tipsEn;

  /// Settings key remembering that this page's intro hint was dismissed.
  String get hintId => 'page:${destination.name}';
}

class Destinations {
  const Destinations._();

  static const notes = DestinationInfo(
    destination: AppDestination.notes,
    icon: Icons.sticky_note_2_outlined,
    selectedIcon: Icons.sticky_note_2,
    labelZh: '笔记',
    labelEn: 'Notes',
    descriptionZh: '会议记录和文档：录音、实时转写并生成纪要',
    descriptionEn:
        'Meetings and documents: record, transcribe live, get AI notes',
    tipsZh: [
      (Icons.mic_rounded, '点击「新建笔记」开始录音，说话内容会实时转成文字'),
      (Icons.edit_note_rounded, '录音时可以随手记要点，结束后 AI 会合并整理成纪要'),
      (Icons.auto_awesome_rounded, '打开任意笔记，点「问 AI」可就这场会议提问'),
    ],
    tipsEn: [
      (
        Icons.mic_rounded,
        'Tap “New note” to start recording — speech is transcribed live',
      ),
      (
        Icons.edit_note_rounded,
        'Jot quick notes while recording; AI merges them into a summary',
      ),
      (
        Icons.auto_awesome_rounded,
        'Open any note and tap “Ask AI” to question that meeting',
      ),
    ],
  );

  static const tasks = DestinationInfo(
    destination: AppDestination.tasks,
    icon: Icons.task_alt_outlined,
    selectedIcon: Icons.task_alt,
    labelZh: '待办',
    labelEn: 'Tasks',
    descriptionZh: '从会议中提取的行动项、决策和待解答问题',
    descriptionEn: 'Action items, decisions, and open questions from meetings',
    tipsZh: [
      (Icons.auto_awesome_rounded, 'AI 整理纪要时会自动把行动项放到这里'),
      (Icons.more_horiz_rounded, '点卡片上的「⋯」可移动到其他列、设置优先级或标签'),
      (Icons.add_task_rounded, '也可以点「新建事项」手动添加'),
    ],
    tipsEn: [
      (
        Icons.auto_awesome_rounded,
        'Action items found by AI in your notes appear here automatically',
      ),
      (
        Icons.more_horiz_rounded,
        'Use a card’s “⋯” menu to move it, set priority, or add labels',
      ),
      (Icons.add_task_rounded, 'Or add one yourself with “New item”'),
    ],
  );

  static const calendar = DestinationInfo(
    destination: AppDestination.calendar,
    icon: Icons.event_outlined,
    selectedIcon: Icons.event,
    labelZh: '日程',
    labelEn: 'Calendar',
    descriptionZh: '即将开始的会议，会前准备与一键记录',
    descriptionEn: 'Upcoming meetings, prep, and one-tap note taking',
    tipsZh: [
      (Icons.link_rounded, '导入 ICS 或连接日历账户同步会议'),
      (Icons.play_circle_outline_rounded, '会议开始时点「开始记笔记」直接录音'),
    ],
    tipsEn: [
      (
        Icons.link_rounded,
        'Import an ICS file or connect a calendar to sync meetings',
      ),
      (
        Icons.play_circle_outline_rounded,
        'Tap “Take notes” when a meeting starts to record it',
      ),
    ],
  );

  static const ask = DestinationInfo(
    destination: AppDestination.ask,
    icon: Icons.forum_outlined,
    selectedIcon: Icons.forum,
    labelZh: '问答',
    labelEn: 'Ask AI',
    descriptionZh: '基于你所有笔记和资料向 AI 提问，回答附带出处',
    descriptionEn: 'Ask questions across all your notes; answers cite sources',
    tipsZh: [
      (Icons.chat_bubble_outline_rounded, '直接提问，例如「上周关于发布日期的结论是什么？」'),
      (Icons.attach_file_rounded, '可以限定在某些会议或文档中检索'),
    ],
    tipsEn: [
      (
        Icons.chat_bubble_outline_rounded,
        'Just ask, e.g. “What did we decide about the launch date?”',
      ),
      (
        Icons.attach_file_rounded,
        'Limit the search to specific meetings or documents',
      ),
    ],
  );

  static const memory = DestinationInfo(
    destination: AppDestination.memory,
    icon: Icons.lightbulb_outline_rounded,
    selectedIcon: Icons.lightbulb_rounded,
    labelZh: '知识库',
    labelEn: 'Memory',
    descriptionZh: '人物、术语和关键知识卡片，会议中自动提示',
    descriptionEn:
        'People, terms, and knowledge cards surfaced during meetings',
    tipsZh: [
      (Icons.fact_check_outlined, 'AI 发现的新知识会先进入「待审核」，确认后才入库'),
      (Icons.notifications_active_outlined, '会议中提到相关关键词时会自动提示对应卡片'),
    ],
    tipsEn: [
      (
        Icons.fact_check_outlined,
        'Knowledge AI finds waits for your review before it is saved',
      ),
      (
        Icons.notifications_active_outlined,
        'Cards pop up during meetings when their keywords are mentioned',
      ),
    ],
  );

  static const dictation = DestinationInfo(
    destination: AppDestination.dictation,
    icon: Icons.keyboard_voice_outlined,
    selectedIcon: Icons.keyboard_voice,
    labelZh: '听写',
    labelEn: 'Dictation',
    descriptionZh: '说话转成文字，润色后复制到任何地方使用',
    descriptionEn: 'Speak to type; copy the polished text anywhere',
    tipsZh: [(Icons.keyboard_rounded, 'Ctrl+Shift+V 随时打开听写浮窗，润色后的文字可一键复制')],
    tipsEn: [
      (
        Icons.keyboard_rounded,
        'Ctrl+Shift+V opens the dictation overlay; copy polished text in one tap',
      ),
    ],
  );

  static const workflows = DestinationInfo(
    destination: AppDestination.workflows,
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome,
    labelZh: 'AI 技能',
    labelEn: 'Skills',
    descriptionZh: 'AI 技能、会后自动执行的规则与模板',
    descriptionEn: 'AI skills, what runs after each meeting, and templates',
    tipsZh: [
      (Icons.auto_fix_high_rounded, '改写类技能在文档的 AI 菜单和听写里使用'),
      (Icons.bolt_rounded, '自动化规则在每场会议结束后运行技能，或把纪要发送到 Obsidian、Slack 等'),
    ],
    tipsEn: [
      (
        Icons.auto_fix_high_rounded,
        'Rewrite skills appear in a document\'s AI menu and in Dictation',
      ),
      (
        Icons.bolt_rounded,
        'Automations run a skill after each meeting, or send the notes to Obsidian, Slack and more',
      ),
    ],
  );

  static const settings = DestinationInfo(
    destination: AppDestination.settings,
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    labelZh: '设置',
    labelEn: 'Settings',
    descriptionZh: '语音模型、录音、隐私与集成',
    descriptionEn: 'Speech models, recording, privacy, and integrations',
  );

  /// The main places, in the rail (desktop/tablet) in this order.
  static const rail = [notes, tasks, calendar, ask, memory];

  /// Tools under the main places in the rail; settings is pinned to the
  /// rail's bottom.
  static const railTools = [workflows, dictation];

  /// Bottom bar on phones: what you reach for around a meeting (the
  /// calendar with its reminders, the note, asking, the tasks); the rest
  /// live under "More".
  static const phonePrimary = [notes, calendar, ask, tasks];
  static const phoneMore = [memory, workflows, dictation, settings];

  static DestinationInfo of(AppDestination destination) =>
      switch (destination) {
        AppDestination.notes => notes,
        AppDestination.tasks => tasks,
        AppDestination.calendar => calendar,
        AppDestination.ask => ask,
        AppDestination.memory => memory,
        AppDestination.dictation => dictation,
        AppDestination.workflows => workflows,
        AppDestination.settings => settings,
      };
}

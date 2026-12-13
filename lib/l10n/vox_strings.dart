/// en, es, fr, de, ja, ko, zh-CN, zh-TW, pt-BR, pt-PT, it, nl, pl, ru, tr, uk.
class VoxStrings {
  const VoxStrings._(this.locale, this._map);

  final String locale;
  final Map<String, String> _map;

  bool get isChinese => locale == 'zh-CN' || locale == 'zh-TW';

  static VoxStrings of(String localeCode) {
    final normalized = normalizeLocale(localeCode);
    return VoxStrings._(normalized, _tables[normalized] ?? _en);
  }

  static String normalizeLocale(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'en';
    if (_tables.containsKey(trimmed)) return trimmed;
    final lower = trimmed.toLowerCase().replaceAll('_', '-');
    for (final key in _tables.keys) {
      if (key.toLowerCase() == lower) return key;
    }
    if (lower.startsWith('zh-tw') ||
        lower.startsWith('zh-hk') ||
        lower.startsWith('zh-mo') ||
        lower.contains('hant')) {
      return 'zh-TW';
    }
    if (lower.startsWith('zh')) return 'zh-CN';
    if (lower.startsWith('pt-pt')) return 'pt-PT';
    if (lower.startsWith('pt')) return 'pt-BR';
    final prefix = lower.split('-').first;
    for (final key in _tables.keys) {
      if (key.toLowerCase() == prefix) return key;
    }
    return 'en';
  }

  String t(String key) => _map[key] ?? _en[key] ?? key;

  String get appTitle => t('app_title');
  String get assistantDrawer => t('assistant_drawer');
  String get pocketStartMic => t('pocket_start_mic');
  String get pocketResume => t('pocket_resume');
  String get pocketPause => t('pocket_pause');
  String get close => t('close');
  String get cancel => t('cancel');
  String get save => t('save');

  // Settings & pocket mode
  String get settingsTitle => t('settings_title');
  String get pocketCardTitle => t('pocket_card_title');
  String get pocketCardDesc => t('pocket_card_desc');
  String get pocketPresetBtn => t('pocket_preset_btn');
  String get pocketPresetBadge => t('pocket_preset_badge');
  String get pocketModeToggle => t('pocket_mode_toggle');
  String get pocketModeSub => t('pocket_mode_sub');
  String get wifiOnlyToggle => t('wifi_only_toggle');
  String get wifiOnlySub => t('wifi_only_sub');
  String get keepAwakeToggle => t('keep_awake_toggle');
  String get keepAwakeSub => t('keep_awake_sub');
  String get interfaceLanguageLabel => t('interface_language_label');
  String get runHardwareBenchmark => t('run_hardware_benchmark');
  String get applyRecommendedStack => t('apply_recommended_stack');

  // Compact bar & Chat drawer
  String get compactRecording => t('compact_recording');
  String get compactPaused => t('compact_paused');
  String get compactMark => t('compact_mark');
  String get compactStop => t('compact_stop');
  String get compactExpand => t('compact_expand');
  String get chatAskHint => t('chat_ask_hint');
  String get chatEmptyHint => t('chat_empty_hint');
  String get chatSend => t('chat_send');

  // Sessions
  String get trashLabel => t('trash_label');
  String get emptyTrash => t('empty_trash');
  String get restoreLabel => t('restore_label');
  String get carryOver => t('carry_over');

  // Notes & attachments
  String get newNote => t('new_note');
  String get newVoiceMemo => t('new_voice_memo');
  String get activeLabel => t('active_label');
  String get attachFile => t('attach_file');
  String get attachmentsLabel => t('attachments_label');
  String get deleteForever => t('delete_forever');

  // Vault & encrypted sync
  String get vaultCardTitle => t('vault_card_title');
  String get vaultKeystoreEnable => t('vault_keystore_enable');
  String get vaultSealDbNow => t('vault_seal_db_now');
  String get vaultKeystoreActive => t('vault_keystore_active');
  String get syncCardTitle => t('sync_card_title');
  String get syncCardDesc => t('sync_card_desc');
  String get syncWebDavTitle => t('sync_webdav_title');
  String get syncLanTitle => t('sync_lan_title');
  String get syncPush => t('sync_push');
  String get syncPull => t('sync_pull');
  String get syncStartLanServer => t('sync_start_lan_server');
  String get syncStopLanServer => t('sync_stop_lan_server');

  // Telegram & installed AI tools
  String get aiToolsCardTitle => t('ai_tools_card_title');
  String get aiToolsCardDesc => t('ai_tools_card_desc');
  String get aiToolsRefresh => t('ai_tools_refresh');
  String get aiToolsCopyMcp => t('ai_tools_copy_mcp');
  String get telegramProbeBot => t('telegram_probe_bot');
  String get telegramDetectChats => t('telegram_detect_chats');

  // Screen headers
  String get dictationTitle => t('dictation_title');
  String get tasksBoardTitle => t('tasks_board_title');
  String get calendarTitle => t('calendar_title');
  String get knowledgeTitle => t('knowledge_title');
  String get workflowsTitle => t('workflows_title');
  String get startGroundedChat => t('start_grounded_chat');

  // Chat, glossary, meeting detector & task views
  String get stopGeneration => t('stop_generation');
  String get streamingReply => t('streaming_reply');
  String get smartGlossaryTitle => t('smart_glossary_title');
  String get smartGlossaryDesc => t('smart_glossary_desc');
  String get addGlossaryRule => t('add_glossary_rule');
  String get bulkGlossaryImport => t('bulk_glossary_import');
  String get exportCsv => t('export_csv');
  String get meetingDetectorTitle => t('meeting_detector_title');
  String get meetingDetectorDesc => t('meeting_detector_desc');
  String get newChat => t('new_chat');
  String get retryLast => t('retry_last');
  String get listView => t('list_view');
  String get kanbanView => t('kanban_view');
  String get newLabel => t('new_label');
  String get newItem => t('new_item');
  String get exportMd => t('export_md');

  // Model setup
  String get modelSetupTitle => t('model_setup_title');
  String get modelSetupSubtitle => t('model_setup_subtitle');
  String get onDeviceDefault => t('on_device_default');
  String get cloudModels => t('cloud_models');
  String get speechModelLabel => t('speech_model_label');
  String get aiModelLabel => t('ai_model_label');
  String get continueWithoutModel => t('continue_without_model');
  String get modelReady => t('model_ready');
  String get modelNeedsSetup => t('model_needs_setup');

  // Notepad
  String get gTakeNotes => t('g_take_notes');
  String get gAllNotes => t('g_all_notes');
  String get gNewNote => t('g_new_note');
  String get gAskAnything => t('g_ask_anything');
  String get gAskThisNote => t('g_ask_this_note');
  String get gMyNotes => t('g_my_notes');
  String get gEnhanceNotes => t('g_enhance_notes');
  String get gReEnhance => t('g_re_enhance');
  String get gEnhancing => t('g_enhancing');
  String get gTranscript => t('g_transcript');
  String get gCopyMarkdown => t('g_copy_markdown');
  String get gCopied => t('g_copied');
  String get gUntitledNote => t('g_untitled_note');
  String get gMyNotesPlaceholder => t('g_my_notes_placeholder');
  String get gEnhancedEmptyTitle => t('g_enhanced_empty_title');
  String get gEnhancedEmptyBody => t('g_enhanced_empty_body');
  String get gToday => t('g_today');
  String get gYesterday => t('g_yesterday');
  String get gThisWeek => t('g_this_week');
  String get gEarlier => t('g_earlier');
  String get gNoNotesYet => t('g_no_notes_yet');
  String get gFolder => t('g_folder');
  String get gTemplate => t('g_template');
  String get gActionItems => t('g_action_items');
  String get gDecisions => t('g_decisions');
  String get gKeyTakeaways => t('g_key_takeaways');
  String get gScopeAllNotes => t('g_scope_all_notes');
  String get gScopeThisNote => t('g_scope_this_note');
  String get gScopeFolder => t('g_scope_folder');
  String get gTapToReturnLive => t('g_tap_to_return_live');
  String get gDeleteNote => t('g_delete_note');
  String get gNoTranscriptYet => t('g_no_transcript_yet');
  String get gPrivateNote => t('g_private_note');

  static const Map<String, String> _en = {
    'app_title': 'VoxBar — Local-First Conversation Intelligence',
    'assistant_drawer': 'Workspace Assistant',
    'pocket_start_mic': 'Start Mic Recording',
    'pocket_resume': 'Resume',
    'pocket_pause': 'Pause',
    'close': 'Close',
    'cancel': 'Cancel',
    'save': 'Save',
    'settings_title': 'Settings',
    'pocket_card_title': 'Mobile & Pocket Companion (Chinese Ready)',
    'pocket_card_desc': 'Optimize VoxBar for phones: SenseVoice Small (228 MB, Mandarin/Cantonese/English) + Qwen3 0.6B, low-power mode, one-handed quick recording, and Wi-Fi-only model downloads.',
    'pocket_preset_btn': 'One-Tap Chinese Mobile Preset',
    'pocket_preset_badge': 'Pocket Mode Active',
    'pocket_mode_toggle': 'Pocket Mode (One-Handed Mobile UX)',
    'pocket_mode_sub': 'Show floating quick-record button, compact controls, and battery-friendly local inference',
    'wifi_only_toggle': 'Download AI Models on Wi-Fi Only',
    'wifi_only_sub':
        'Prevent cellular data usage when downloading GGUF / ONNX weights',
    'keep_awake_toggle': 'Keep Screen Awake While Recording',
    'keep_awake_sub':
        'Avoid OS sleep interrupts during long in-person recordings',
    'interface_language_label': 'Interface Language (16 Locales)',
    'run_hardware_benchmark': 'Run Hardware Check',
    'apply_recommended_stack': 'Apply Recommended Stack',
    'compact_recording': 'Recording',
    'compact_paused': 'Paused',
    'compact_mark': 'Bookmark',
    'compact_stop': 'Stop',
    'compact_expand': 'Expand',
    'chat_ask_hint': 'Ask across your sessions, notes & knowledge...',
    'chat_empty_hint':
        'Ask anything in English or Chinese — grounded in your local sessions.',
    'chat_send': 'Send',
    'trash_label': 'Trash',
    'empty_trash': 'Empty Trash',
    'restore_label': 'Restore',
    'carry_over': 'Carry Over',
    'new_note': 'New Note',
    'new_voice_memo': 'Voice Memo',
    'active_label': 'Active',
    'attach_file': 'Attach File / Image',
    'attachments_label': 'Attachments',
    'delete_forever': 'Delete Forever',
    'vault_card_title': 'Encrypted Vault, OS Keystore & App Lock',
    'vault_keystore_enable': 'Enable OS Keystore Sealing',
    'vault_seal_db_now': 'Seal DB Now (.voxdb.enc)',
    'vault_keystore_active': 'OS Keystore Active',
    'sync_card_title': 'Encrypted Phone <-> PC Sync (Zero-Knowledge)',
    'sync_card_desc': 'Sync end-to-end encrypted .voxvault snapshots between your phone and computer via self-hosted WebDAV (Nextcloud / Synology / Jianguoyun) or direct local Wi-Fi LAN.',
    'sync_webdav_title': 'WebDAV Encrypted Cloud Sync',
    'sync_lan_title': 'Direct LAN Wi-Fi Peer Sync',
    'sync_push': 'Push Encrypted',
    'sync_pull': 'Pull & Restore',
    'sync_start_lan_server': 'Start LAN Sync Host',
    'sync_stop_lan_server': 'Stop LAN Host',
    'ai_tools_card_title': 'Installed AI Tools & MCP Auto-Config',
    'ai_tools_card_desc': 'Auto-detects local AI tools (Claude Desktop, Cursor, Windsurf, VS Code, Codex, Ollama, LM Studio) so you can copy the ready-to-use local MCP server config.',
    'ai_tools_refresh': 'Rescan Tools',
    'ai_tools_copy_mcp': 'Copy MCP JSON',
    'telegram_probe_bot': 'Verify Bot Token',
    'telegram_detect_chats': 'Auto-Detect Chats',
    'dictation_title': 'Voice Dictation',
    'tasks_board_title': 'Tasks & Action Items',
    'calendar_title': 'Calendar & Meeting Prep',
    'knowledge_title': 'Knowledge & Memory Graph',
    'workflows_title': 'Skills, Workflows, Templates & Briefs',
    'start_grounded_chat': 'Start Grounded Chat',
    'stop_generation': 'Stop',
    'streaming_reply': 'Streaming answer…',
    'smart_glossary_title': 'Smart Glossary & Auto-Correction',
    'smart_glossary_desc': 'Automatically correct domain acronyms, names, and misheard terms in live and post-hoc transcripts.',
    'add_glossary_rule': 'Add Rule',
    'bulk_glossary_import': 'Bulk Import',
    'export_csv': 'Export CSV',
    'meeting_detector_title': 'Desktop Meeting Auto-Detector',
    'meeting_detector_desc': 'Automatically notice when Zoom, Teams, Tencent Meeting, Feishu, or DingTalk starts and offer 1-click recording.',
    'new_chat': 'New Chat',
    'retry_last': 'Retry Last',
    'list_view': 'List View',
    'kanban_view': 'Kanban',
    'new_label': 'New Label',
    'new_item': 'New Item',
    'export_md': 'Export MD',
    'model_setup_title': 'Choose Your AI & Speech Model',
    'model_setup_subtitle': 'On-device models run privately by default. Download a compact local model or connect a cloud model anytime.',
    'on_device_default': 'On-Device (Default)',
    'cloud_models': 'Cloud Models',
    'speech_model_label': 'Speech-to-Text (STT)',
    'ai_model_label': 'AI Summary & Chat (LLM)',
    'continue_without_model': 'Continue anyway',
    'model_ready': 'Ready',
    'model_needs_setup': 'Setup needed',
    'g_take_notes': 'Take notes',
    'g_all_notes': 'All notes',
    'g_new_note': 'New note',
    'g_ask_anything': 'Ask anything…',
    'g_ask_this_note': 'Ask this note…',
    'g_my_notes': 'My Notes',
    'g_enhance_notes': 'Enhance notes',
    'g_re_enhance': 'Re-enhance',
    'g_enhancing': 'Enhancing…',
    'g_transcript': 'Transcript',
    'g_copy_markdown': 'Copy Markdown',
    'g_copied': 'Copied to clipboard',
    'g_untitled_note': 'Untitled meeting',
    'g_my_notes_placeholder': 'Jot rough bullets during the meeting…\nVoxBar weaves your notes and the live transcript into clean enhanced notes.',
    'g_enhanced_empty_title': 'Ready to enhance',
    'g_enhanced_empty_body': 'Write a few rough notes or record audio, then tap Enhance notes to synthesize takeaways, decisions, and action items.',
    'g_today': 'TODAY',
    'g_yesterday': 'YESTERDAY',
    'g_this_week': 'THIS WEEK',
    'g_earlier': 'EARLIER',
    'g_no_notes_yet': 'No meeting notes yet',
    'g_folder': 'Folder',
    'g_template': 'Template',
    'g_action_items': 'Action items',
    'g_decisions': 'Decisions',
    'g_key_takeaways': 'Key takeaways',
    'g_scope_all_notes': 'All notes',
    'g_scope_this_note': 'This note',
    'g_scope_folder': 'Folder',
    'g_tap_to_return_live': 'Return to live note',
    'g_delete_note': 'Move to trash',
    'g_no_transcript_yet': 'No transcript turns yet. Start recording to capture live speech in the background.',
    'g_private_note': 'On-device only',
  };

  static const Map<String, Map<String, String>> _tables = {
    'en': _en,
    'es': {'assistant_drawer': 'Asistente'},
    'fr': {'assistant_drawer': 'Assistant'},
    'de': {'assistant_drawer': 'Assistent'},
    'ja': {'assistant_drawer': 'アシスタント'},
    'ko': {'assistant_drawer': '어시스턴트'},
    'zh-CN': {
      'app_title': 'VoxBar — 本地优先随身对话智能助手',
      'assistant_drawer': '工作区助手',
      'pocket_start_mic': '一键开始麦克风录音',
      'pocket_resume': '继续录音',
      'pocket_pause': '暂停',
      'close': '关闭',
      'cancel': '取消',
      'save': '保存',
      'settings_title': '设置',
      'pocket_card_title': '手机随身模式与中文优化',
      'pocket_card_desc': '专为手机随身携带优化：自动切换为轻量中文引擎 SenseVoice Small (228 MB，支持普通话/粤语/中英混说) + Qwen3 0.6B，开启省电模式、单手快捷录音悬浮球与仅 Wi-Fi 下载模型。',
      'pocket_preset_btn': '一键开启中文手机随身预设',
      'pocket_preset_badge': '随身模式已开启',
      'pocket_mode_toggle': '手机随身模式（单手快捷交互）',
      'pocket_mode_sub': '显示单手「随手录」悬浮按钮、紧凑底栏与低功耗本地推理',
      'wifi_only_toggle': '仅在 Wi-Fi 下下载 AI 模型',
      'wifi_only_sub': '避免在移动数据网络下消耗流量下载 GGUF / ONNX 模型文件',
      'keep_awake_toggle': '录音时保持屏幕常亮',
      'keep_awake_sub': '防止手机熄屏导致长时间面对面录音被系统挂起',
      'interface_language_label': '界面显示语言（16 种语言）',
      'run_hardware_benchmark': '检测设备硬件',
      'apply_recommended_stack': '应用推荐模型组合',
      'compact_recording': '录音中',
      'compact_paused': '已暂停',
      'compact_mark': '打标记',
      'compact_stop': '结束',
      'compact_expand': '展开',
      'chat_ask_hint': '用中文或英文提问会议记录、笔记和知识库...',
      'chat_empty_hint': '可直接用中文提问，AI 将基于本地会议与笔记溯源回答。',
      'chat_send': '发送',
      'trash_label': '回收站',
      'empty_trash': '清空回收站',
      'restore_label': '恢复',
      'carry_over': '流转待办',
      'new_note': '新建笔记',
      'new_voice_memo': '语音备忘',
      'active_label': '正常',
      'attach_file': '添加图片/附件',
      'attachments_label': '附件',
      'delete_forever': '彻底删除',
      'vault_card_title': '隐私保险库、系统密钥链与应用锁',
      'vault_keystore_enable': '启用系统密钥链保护',
      'vault_seal_db_now': '立即加密封存数据库 (.voxdb.enc)',
      'vault_keystore_active': '密钥链保护已启用',
      'sync_card_title': '手机 ↔ 电脑端到端加密同步（零知识）',
      'sync_card_desc': '通过自建 WebDAV（坚果云 / Nextcloud / 群晖）或同一局域网 Wi-Fi 点对点直连，在手机与电脑之间安全同步加密的 .voxvault 数据包，服务端无法解密内容。',
      'sync_webdav_title': 'WebDAV 加密云同步',
      'sync_lan_title': '局域网 Wi-Fi 直连同步',
      'sync_push': '加密推送',
      'sync_pull': '拉取并恢复',
      'sync_start_lan_server': '启动局域网接收端',
      'sync_stop_lan_server': '停止局域网服务',
      'ai_tools_card_title': '本机 AI 工具检测与 MCP 一键配置',
      'ai_tools_card_desc': '自动检测电脑已安装的 AI 工具（Claude Desktop、Cursor、Windsurf、VS Code、Codex、Ollama、LM Studio），一键复制本地 MCP 配置接入你的会议记忆库。',
      'ai_tools_refresh': '重新扫描',
      'ai_tools_copy_mcp': '复制 MCP 配置',
      'telegram_probe_bot': '校验 Bot Token',
      'telegram_detect_chats': '自动检测群组/会话 ID',
      'dictation_title': '实时语音听写',
      'tasks_board_title': '待办与行动项看板',
      'calendar_title': '日历与会前准备',
      'knowledge_title': '知识库与本地记忆图谱',
      'workflows_title': 'AI 技能、工作流、模板与简报',
      'start_grounded_chat': '开启溯源 AI 对话',
      'stop_generation': '停止生成',
      'streaming_reply': '正在流式生成回答…',
      'smart_glossary_title': '智能术语表与纠错词典',
      'smart_glossary_desc': '在实时转写与历史记录中自动纠正专有名词、缩略语与同音误听。',
      'add_glossary_rule': '添加词条',
      'bulk_glossary_import': '批量导入',
      'export_csv': '导出 CSV',
      'meeting_detector_title': '桌面会议软件自动检测',
      'meeting_detector_desc': '自动感知 Zoom、腾讯会议、飞书、钉钉、Teams 等会议启动，并提供一键开始录制。',
      'new_chat': '新建对话',
      'retry_last': '重试上一条',
      'list_view': '列表视图',
      'kanban_view': '看板视图',
      'new_label': '新建标签',
      'new_item': '新建事项',
      'export_md': '导出 MD',
      'model_setup_title': '配置语音与 AI 模型',
      'model_setup_subtitle':
          '默认优先使用端侧本地模型保护隐私。可一键下载内置轻量模型，或配置 OpenAI / Azure 等云端模型。',
      'on_device_default': '端侧默认模型',
      'cloud_models': '云端大模型',
      'speech_model_label': '语音转写 (STT)',
      'ai_model_label': 'AI 总结与对话 (LLM)',
      'continue_without_model': '暂不配置，继续使用',
      'model_ready': '已就绪',
      'model_needs_setup': '待下载 / 配置',
      'g_take_notes': '开始记笔记',
      'g_all_notes': '全部笔记',
      'g_new_note': '新建笔记',
      'g_ask_anything': '问任何会议记录…',
      'g_ask_this_note': '向本场会议提问…',
      'g_my_notes': '我的笔记',
      'g_enhance_notes': 'AI 增强笔记',
      'g_re_enhance': '重新增强',
      'g_enhancing': '正在整理…',
      'g_transcript': '逐字稿',
      'g_copy_markdown': '复制 Markdown',
      'g_copied': '已复制到剪贴板',
      'g_untitled_note': '未命名会议',
      'g_my_notes_placeholder':
          '随手记下关键要点…\n结束后点击「AI 增强笔记」，VoxBar 会将你的要点与实时转写自动融合成结构化纪要。',
      'g_enhanced_empty_title': '随时可生成增强笔记',
      'g_enhanced_empty_body': '记下几条要点或录制音频，点击「AI 增强笔记」即可自动提炼要点、结论与待办行动项。',
      'g_today': '今天',
      'g_yesterday': '昨天',
      'g_this_week': '本周',
      'g_earlier': '更早',
      'g_no_notes_yet': '还没有会议笔记',
      'g_folder': '文件夹',
      'g_template': '模板',
      'g_action_items': '待办行动项',
      'g_decisions': '核心决议',
      'g_key_takeaways': '核心要点',
      'g_scope_all_notes': '全部笔记',
      'g_scope_this_note': '当前笔记',
      'g_scope_folder': '当前文件夹',
      'g_tap_to_return_live': '返回实时笔记',
      'g_delete_note': '移入回收站',
      'g_no_transcript_yet': '暂无逐字稿。点击下方「录音」即可在后台静默转写。',
      'g_private_note': '仅限本地',
    },
    'zh-TW': {
      'app_title': 'VoxBar — 本地優先隨身對話智慧助手',
      'assistant_drawer': '工作區助手',
      'pocket_start_mic': '一鍵開始麥克風錄音',
      'pocket_resume': '繼續錄音',
      'pocket_pause': '暫停',
      'close': '關閉',
      'cancel': '取消',
      'save': '儲存',
      'settings_title': '設定',
      'pocket_card_title': '手機隨身模式與中文優化',
      'pocket_card_desc': '專為手機隨身攜帶優化：自動切換為輕量中文引擎 SenseVoice Small (228 MB，支援國語/粵語/中英混說) + Qwen3 0.6B，開啟省電模式、單手快捷錄音與僅 Wi-Fi 下載模型。',
      'pocket_preset_btn': '一鍵開啟中文手機隨身預設',
      'pocket_preset_badge': '隨身模式已開啟',
      'pocket_mode_toggle': '手機隨身模式（單手快捷互動）',
      'pocket_mode_sub': '顯示單手「隨手錄」懸浮按鈕、精簡底欄與低功耗本地推論',
      'wifi_only_toggle': '僅在 Wi-Fi 下下載 AI 模型',
      'wifi_only_sub': '避免在行動數據網路下消耗流量下載 GGUF / ONNX 模型檔',
      'keep_awake_toggle': '錄音時保持螢幕恆亮',
      'keep_awake_sub': '防止手機休眠導致長時間面對面錄音中斷',
      'interface_language_label': '介面顯示語言（16 種語言）',
      'run_hardware_benchmark': '檢測裝置硬體',
      'apply_recommended_stack': '套用推薦模型組合',
      'compact_recording': '錄音中',
      'compact_paused': '已暫停',
      'compact_mark': '標記',
      'compact_stop': '結束',
      'compact_expand': '展開',
      'chat_ask_hint': '用中文或英文提問會議記錄、筆記與知識庫...',
      'chat_empty_hint': '可直接用中文提問，AI 將依據本地會議與筆記溯源回答。',
      'chat_send': '傳送',
      'trash_label': '回收桶',
      'empty_trash': '清空回收桶',
      'restore_label': '復原',
      'carry_over': '流轉待辦',
      'new_note': '新增筆記',
      'new_voice_memo': '語音備忘',
      'active_label': '正常',
      'attach_file': '附加圖片/檔案',
      'attachments_label': '附件',
      'delete_forever': '永久刪除',
      'vault_card_title': '隱私保險庫、系統金鑰圈與應用程式鎖',
      'vault_keystore_enable': '啟用系統金鑰圈保護',
      'vault_seal_db_now': '立即加密封存資料庫 (.voxdb.enc)',
      'vault_keystore_active': '金鑰圈保護已啟用',
      'sync_card_title': '手機 ↔ 電腦端對端加密同步（零知識）',
      'sync_card_desc': '透過自建 WebDAV（Nextcloud / Synology）或同一區域網路 Wi-Fi 點對點直連，在手機與電腦之間安全同步加密的 .voxvault 資料包。',
      'sync_webdav_title': 'WebDAV 加密雲端同步',
      'sync_lan_title': '區域網路 Wi-Fi 直連同步',
      'sync_push': '加密推送',
      'sync_pull': '拉取並復原',
      'sync_start_lan_server': '啟動區域網路接收端',
      'sync_stop_lan_server': '停止區域網路服務',
      'ai_tools_card_title': '本機 AI 工具偵測與 MCP 一鍵設定',
      'ai_tools_card_desc': '自動偵測電腦已安裝的 AI 工具（Claude Desktop、Cursor、Windsurf、VS Code、Codex、Ollama、LM Studio），一鍵複製本地 MCP 設定。',
      'ai_tools_refresh': '重新掃描',
      'ai_tools_copy_mcp': '複製 MCP 設定',
      'telegram_probe_bot': '驗證 Bot Token',
      'telegram_detect_chats': '自動偵測群組/對話 ID',
      'dictation_title': '即時語音聽寫',
      'tasks_board_title': '待辦與行動項看板',
      'calendar_title': '行事曆與會前準備',
      'knowledge_title': '知識庫與本地記憶圖譜',
      'workflows_title': 'AI 技能、工作流程、範本與簡報',
      'start_grounded_chat': '開啟溯源 AI 對話',
      'stop_generation': '停止產生',
      'streaming_reply': '正在串流產生回答…',
      'smart_glossary_title': '智慧術語表與糾錯詞典',
      'smart_glossary_desc': '在即時轉寫與歷史記錄中自動修正專有名詞、縮寫與誤聽。',
      'add_glossary_rule': '新增詞條',
      'bulk_glossary_import': '批次匯入',
      'export_csv': '匯出 CSV',
      'meeting_detector_title': '桌面會議軟體自動偵測',
      'meeting_detector_desc': '自動感知 Zoom、騰訊會議、飛書、釘釘、Teams 等會議啟動，並提供一鍵開始錄製。',
      'new_chat': '新增對話',
      'retry_last': '重試上一則',
      'list_view': '清單檢視',
      'kanban_view': '看板檢視',
      'new_label': '新增標籤',
      'new_item': '新增事項',
      'export_md': '匯出 MD',
      'g_take_notes': '開始記筆記',
      'g_all_notes': '全部筆記',
      'g_new_note': '新增筆記',
      'g_ask_anything': '詢問任何會議記錄…',
      'g_ask_this_note': '針對這場會議提問…',
      'g_my_notes': '我的筆記',
      'g_enhance_notes': 'AI 增強筆記',
      'g_re_enhance': '重新增強',
      'g_enhancing': '正在整理…',
      'g_transcript': '逐字稿',
      'g_copy_markdown': '複製 Markdown',
      'g_copied': '已複製到剪貼簿',
      'g_untitled_note': '未命名會議',
      'g_my_notes_placeholder':
          '隨手記下關鍵要點…\n結束後點擊「AI 增強筆記」，VoxBar 會將你的要點與即時轉寫自動融合成結構化紀要。',
      'g_enhanced_empty_title': '隨時可產生增強筆記',
      'g_enhanced_empty_body': '記下幾條要點或錄製音訊，點擊「AI 增強筆記」即可自動提煉要點、結論與待辦事項。',
      'g_today': '今天',
      'g_yesterday': '昨天',
      'g_this_week': '本週',
      'g_earlier': '更早',
      'g_no_notes_yet': '還沒有會議筆記',
      'g_folder': '資料夾',
      'g_template': '範本',
      'g_action_items': '待辦行動項',
      'g_decisions': '核心決議',
      'g_key_takeaways': '核心要點',
      'g_scope_all_notes': '全部筆記',
      'g_scope_this_note': '目前筆記',
      'g_scope_folder': '目前資料夾',
      'g_tap_to_return_live': '返回即時筆記',
      'g_delete_note': '移至垃圾桶',
      'g_no_transcript_yet': '尚無逐字稿。點擊下方「錄音」即可在背景靜默轉寫。',
      'g_private_note': '僅限本機',
    },
    'pt-BR': {'assistant_drawer': 'Assistente'},
    'pt-PT': {'assistant_drawer': 'Assistente'},
    'it': {'assistant_drawer': 'Assistente'},
    'nl': {'assistant_drawer': 'Assistent'},
    'pl': {'assistant_drawer': 'Asystent'},
    'ru': {'assistant_drawer': 'Ассистент'},
    'tr': {'assistant_drawer': 'Asistan'},
    'uk': {'assistant_drawer': 'Асистент'},
  };
}

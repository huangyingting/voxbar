/// Localized UI strings covering all 16 supported UI locales:
/// en, es, fr, de, ja, ko, zh-CN, zh-TW, pt-BR, pt-PT, it, nl, pl, ru, tr, uk.
class VoxStrings {
  const VoxStrings._(this.locale, this._map);

  final String locale;
  final Map<String, String> _map;

  bool get isChinese => locale == 'zh-CN' || locale == 'zh-TW';

  static const List<String> supportedLocales = [
    'en',
    'es',
    'fr',
    'de',
    'ja',
    'ko',
    'zh-CN',
    'zh-TW',
    'pt-BR',
    'pt-PT',
    'it',
    'nl',
    'pl',
    'ru',
    'tr',
    'uk',
  ];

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
  String get navHome => t('nav_home');
  String get navSessions => t('nav_sessions');
  String get navDictation => t('nav_dictation');
  String get navTasks => t('nav_tasks');
  String get navCalendar => t('nav_calendar');
  String get navKnowledge => t('nav_knowledge');
  String get navChats => t('nav_chats');
  String get navNotes => t('nav_notes');
  String get navWorkflows => t('nav_workflows');
  String get navSettings => t('nav_settings');
  String get navMore => t('nav_more');
  String get newSession => t('new_session');
  String get searchHint => t('search_hint');
  String get searchHintShort => t('search_hint_short');
  String get commandPalette => t('command_palette');
  String get privateAiOn => t('private_ai_on');
  String get privateAiHybrid => t('private_ai_hybrid');
  String get assistantDrawer => t('assistant_drawer');
  String get workspaces => t('workspaces');
  String get quickRecord => t('quick_record');
  String get pocketQuickRecordTitle => t('pocket_quick_record_title');
  String get pocketQuickRecordSub => t('pocket_quick_record_sub');
  String get pocketStartMic => t('pocket_start_mic');
  String get pocketOpenLive => t('pocket_open_live');
  String get pocketResume => t('pocket_resume');
  String get pocketPause => t('pocket_pause');
  String get pocketStopSave => t('pocket_stop_save');
  String get pocketRecordingNow => t('pocket_recording_now');
  String get pocketPausedNow => t('pocket_paused_now');
  String get pocketSessionDefaultTitle => t('pocket_session_default_title');
  String get quickDictation => t('quick_dictation');
  String get quickNote => t('quick_note');
  String get lockVault => t('lock_vault');
  String get unlockVault => t('unlock_vault');
  String get setupTour => t('setup_tour');
  String get toggleTheme => t('toggle_theme');
  String get noMatches => t('no_matches');
  String get close => t('close');
  String get cancel => t('cancel');
  String get create => t('create');
  String get save => t('save');

  // Home
  String get homeGreetingSub => t('home_greeting_sub');
  String get homeLocalFirst => t('home_local_first');
  String get homeStartSession => t('home_start_session');
  String get homeStartPocketMic => t('home_start_pocket_mic');
  String get homeOpenDictation => t('home_open_dictation');
  String get homeUpcoming => t('home_upcoming');
  String get homeRecentSessions => t('home_recent_sessions');
  String get homeOpenTasks => t('home_open_tasks');
  String get homeSeeAll => t('home_see_all');
  String get homeNoUpcoming => t('home_no_upcoming');
  String get homeNoSessions => t('home_no_sessions');
  String get homeNoTasks => t('home_no_tasks');

  // New session dialog
  String get newSessionTitle => t('new_session_title');
  String get sessionTitleLabel => t('session_title_label');
  String get sessionTitleHint => t('session_title_hint');
  String get meetingTemplate => t('meeting_template');
  String get captureSource => t('capture_source');
  String get sourceMicOnly => t('source_mic_only');
  String get sourceMicSystem => t('source_mic_system');
  String get sourceSystemOnly => t('source_system_only');
  String get asrLanguage => t('asr_language');
  String get summaryLanguage => t('summary_language');
  String get startLiveCapture => t('start_live_capture');
  String get createWithoutRecording => t('create_without_recording');
  String get privateSessionOnly => t('private_session_only');

  // Settings & Mobile Pocket Companion
  String get settingsTitle => t('settings_title');
  String get settingsSubtitle => t('settings_subtitle');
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
  String get languageAndRegionTitle => t('language_and_region_title');
  String get transcriptionLanguageLabel => t('transcription_language_label');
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
  String get chatClear => t('chat_clear');
  String get moreModulesTitle => t('more_modules_title');

  // v6 Crash Recovery & Shared Inbox
  String get crashRecoveryTitle => t('crash_recovery_title');
  String get crashRecoverySubtitle => t('crash_recovery_subtitle');
  String get recoverSave => t('recover_save');
  String get recoverResume => t('recover_resume');
  String get dismiss => t('dismiss');
  String get importSharedInbox => t('import_shared_inbox');

  // v6 Sessions & Detail
  String get sessionTrash => t('session_trash');
  String get trashLabel => t('trash_label');
  String get emptyTrash => t('empty_trash');
  String get restoreLabel => t('restore_label');
  String get projectsLabel => t('projects_label');
  String get importAudio => t('import_audio');
  String get pickAudioFile => t('pick_audio_file');
  String get allTopics => t('all_topics');
  String get newTopic => t('new_topic');
  String get askAi => t('ask_ai');
  String get enhanceTranscript => t('enhance_transcript');
  String get runSkill => t('run_skill');
  String get knowledgeScan => t('knowledge_scan');
  String get exportLabel => t('export_label');
  String get osShare => t('os_share');
  String get brandedShare => t('branded_share');
  String get carryOver => t('carry_over');
  String get continueRecording => t('continue_recording');
  String get exportWav => t('export_wav');
  String get deleteAudio => t('delete_audio');
  String get publishLabel => t('publish_label');

  // v6 Notes & Attachments
  String get newNote => t('new_note');
  String get newVoiceMemo => t('new_voice_memo');
  String get activeLabel => t('active_label');
  String get attachFile => t('attach_file');
  String get attachmentsLabel => t('attachments_label');
  String get deleteForever => t('delete_forever');

  // v6 Vault Keystore & Encrypted Sync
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
  String get syncSaveConfig => t('sync_save_config');
  String get syncStartLanServer => t('sync_start_lan_server');
  String get syncStopLanServer => t('sync_stop_lan_server');

  // v6 Telegram & Installed AI Tools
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

  // v7 Live Bilingual Subtitles, Catch-up, Coach, Streaming, Glossary, Waveform, Analytics, Batch & Detector
  String get liveBilingual => t('live_bilingual');
  String get liveCatchUp => t('live_catch_up');
  String get liveCoach => t('live_coach');
  String get liveCoachRefresh => t('live_coach_refresh');
  String get liveCatchUpHint => t('live_catch_up_hint');
  String get stopGeneration => t('stop_generation');
  String get streamingReply => t('streaming_reply');
  String get smartGlossaryTitle => t('smart_glossary_title');
  String get smartGlossaryDesc => t('smart_glossary_desc');
  String get applyGlossary => t('apply_glossary');
  String get addGlossaryRule => t('add_glossary_rule');
  String get bulkGlossaryImport => t('bulk_glossary_import');
  String get waveformClipTitle => t('waveform_clip_title');
  String get exportHighlightClip => t('export_highlight_clip');
  String get meetingAnalyticsTitle => t('meeting_analytics_title');
  String get weeklyInsightsTitle => t('weekly_insights_title');
  String get exportMermaid => t('export_mermaid');
  String get exportCsv => t('export_csv');
  String get saveToFile => t('save_to_file');
  String get batchImportAudio => t('batch_import_audio');
  String get batchImportQueueTitle => t('batch_import_queue_title');
  String get meetingDetectorTitle => t('meeting_detector_title');
  String get meetingDetectorDesc => t('meeting_detector_desc');
  String get meetingDetectedAction => t('meeting_detected_action');
  String get newChat => t('new_chat');
  String get retryLast => t('retry_last');
  String get listView => t('list_view');
  String get kanbanView => t('kanban_view');
  String get newLabel => t('new_label');
  String get newItem => t('new_item');
  String get exportMd => t('export_md');

  // v8 Minimalist UI, On-Device Default & Cloud Model Setup
  String get modelSetupTitle => t('model_setup_title');
  String get modelSetupSubtitle => t('model_setup_subtitle');
  String get onDeviceDefault => t('on_device_default');
  String get cloudModels => t('cloud_models');
  String get speechModelLabel => t('speech_model_label');
  String get aiModelLabel => t('ai_model_label');
  String get downloadOnDevice => t('download_on_device');
  String get configureModel => t('configure_model');
  String get continueWithoutModel => t('continue_without_model');
  String get modelReady => t('model_ready');
  String get modelNeedsSetup => t('model_needs_setup');
  String get advancedTools => t('advanced_tools');
  String get moreTools => t('more_tools');
  String get tapToRecord => t('tap_to_record');
  String get importAudioShort => t('import_audio_short');
  String get onDeviceShort => t('on_device_short');
  String get cloudShort => t('cloud_short');
  String get modelSetupNeeded => t('model_setup_needed');

  // v9 Granola-inspired AI Notepad UI strings
  String get gComingUp => t('g_coming_up');
  String get gTakeNotes => t('g_take_notes');
  String get gPrep => t('g_prep');
  String get gAllNotes => t('g_all_notes');
  String get gNewNote => t('g_new_note');
  String get gNewFolder => t('g_new_folder');
  String get gAskAnything => t('g_ask_anything');
  String get gAskThisNote => t('g_ask_this_note');
  String get gMyNotes => t('g_my_notes');
  String get gEnhanced => t('g_enhanced');
  String get gEnhanceNotes => t('g_enhance_notes');
  String get gReEnhance => t('g_re_enhance');
  String get gEnhancing => t('g_enhancing');
  String get gTranscript => t('g_transcript');
  String get gShare => t('g_share');
  String get gCopyMarkdown => t('g_copy_markdown');
  String get gCopied => t('g_copied');
  String get gUntitledNote => t('g_untitled_note');
  String get gMyNotesPlaceholder => t('g_my_notes_placeholder');
  String get gEnhancedEmptyTitle => t('g_enhanced_empty_title');
  String get gEnhancedEmptyBody => t('g_enhanced_empty_body');
  String get gListening => t('g_listening');
  String get gPaused => t('g_paused');
  String get gStopAndEnhance => t('g_stop_and_enhance');
  String get gResumeListening => t('g_resume_listening');
  String get gToday => t('g_today');
  String get gYesterday => t('g_yesterday');
  String get gThisWeek => t('g_this_week');
  String get gEarlier => t('g_earlier');
  String get gSearchNotesHint => t('g_search_notes_hint');
  String get gNoNotesYet => t('g_no_notes_yet');
  String get gNoNotesHint => t('g_no_notes_hint');
  String get gFolder => t('g_folder');
  String get gTemplate => t('g_template');
  String get gMeetingPrep => t('g_meeting_prep');
  String get gImportAudioOrTranscript => t('g_import_audio_or_transcript');
  String get gOpenTasks => t('g_open_tasks');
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
    'nav_home': 'Home',
    'nav_sessions': 'Sessions',
    'nav_dictation': 'Dictation',
    'nav_tasks': 'Tasks',
    'nav_calendar': 'Calendar',
    'nav_knowledge': 'Knowledge',
    'nav_chats': 'Chats',
    'nav_notes': 'Notes',
    'nav_workflows': 'Workflows',
    'nav_settings': 'Settings',
    'nav_more': 'More',
    'new_session': 'New Session',
    'search_hint': 'Search sessions, transcripts, notes, tasks, memories...',
    'search_hint_short': 'Search workspace...',
    'command_palette': 'Command Palette',
    'private_ai_on': 'Private AI On',
    'private_ai_hybrid': 'Hybrid AI',
    'assistant_drawer': 'Workspace Assistant',
    'workspaces': 'Workspaces',
    'quick_record': 'Record',
    'pocket_quick_record_title': 'Pocket Quick Record',
    'pocket_quick_record_sub':
        'One-handed mobile capture with offline Chinese/English ASR',
    'pocket_start_mic': 'Start Mic Recording',
    'pocket_open_live': 'Open Live View',
    'pocket_resume': 'Resume',
    'pocket_pause': 'Pause',
    'pocket_stop_save': 'Stop & Summarize',
    'pocket_recording_now': 'Recording in progress',
    'pocket_paused_now': 'Recording paused',
    'pocket_session_default_title': 'Pocket Voice Note',
    'quick_dictation': 'Quick Dictation',
    'quick_note': 'Quick Note',
    'lock_vault': 'Lock Vault',
    'unlock_vault': 'Unlock Vault',
    'setup_tour': 'Setup Tour',
    'toggle_theme': 'Switch Theme',
    'no_matches': 'No matches found.',
    'close': 'Close',
    'cancel': 'Cancel',
    'create': 'Create',
    'save': 'Save',
    'home_greeting_sub': 'Local-first meeting notes, live transcript & pocket voice capture.',
    'home_local_first': '100% On-Device Ready',
    'home_start_session': 'New Session',
    'home_start_pocket_mic': 'Pocket Record',
    'home_open_dictation': 'Voice Dictation',
    'home_upcoming': 'Upcoming Meetings',
    'home_recent_sessions': 'Recent Sessions',
    'home_open_tasks': 'Open Action Items',
    'home_see_all': 'See all',
    'home_no_upcoming': 'No upcoming meetings scheduled.',
    'home_no_sessions': 'No sessions yet. Tap Pocket Record to capture audio.',
    'home_no_tasks': 'No open tasks.',
    'new_session_title': 'Start New Session',
    'session_title_label': 'Session Title',
    'session_title_hint': 'e.g. Weekly Sync or Pocket Voice Memo',
    'meeting_template': 'Summary Template',
    'capture_source': 'Audio Source',
    'source_mic_only': 'Microphone Only (Mobile / In-Person)',
    'source_mic_system': 'Mic + System Audio (Desktop Meetings)',
    'source_system_only': 'System Audio Only',
    'asr_language': 'Transcription Language',
    'summary_language': 'Summary Language',
    'start_live_capture': 'Start Live Recording',
    'create_without_recording': 'Create Note Only',
    'private_session_only': 'Private AI only (never send off-device)',
    'settings_title': 'Settings',
    'settings_subtitle': 'Local AI models, mobile pocket mode, audio & privacy',
    'pocket_card_title': 'Mobile & Pocket Companion (Chinese Ready)',
    'pocket_card_desc':
        'Optimize VoxBar for phones: SenseVoice Small (228 MB, Mandarin/Cantonese/English) + Qwen3 0.6B, low-power mode, one-handed quick recording, and Wi-Fi-only model downloads.',
    'pocket_preset_btn': 'One-Tap Chinese Mobile Preset',
    'pocket_preset_badge': 'Pocket Mode Active',
    'pocket_mode_toggle': 'Pocket Mode (One-Handed Mobile UX)',
    'pocket_mode_sub':
        'Show floating quick-record button, compact controls, and battery-friendly local inference',
    'wifi_only_toggle': 'Download AI Models on Wi-Fi Only',
    'wifi_only_sub': 'Prevent cellular data usage when downloading GGUF / ONNX weights',
    'keep_awake_toggle': 'Keep Screen Awake While Recording',
    'keep_awake_sub': 'Avoid OS sleep interrupts during long in-person recordings',
    'interface_language_label': 'Interface Language (16 Locales)',
    'language_and_region_title': 'Language & Localization',
    'transcription_language_label': 'Default Speech Recognition Language',
    'run_hardware_benchmark': 'Run Hardware Check',
    'apply_recommended_stack': 'Apply Recommended Stack',
    'compact_recording': 'Recording',
    'compact_paused': 'Paused',
    'compact_mark': 'Bookmark',
    'compact_stop': 'Stop',
    'compact_expand': 'Expand',
    'chat_ask_hint': 'Ask across your sessions, notes & knowledge...',
    'chat_empty_hint': 'Ask anything in English or Chinese — grounded in your local sessions.',
    'chat_send': 'Send',
    'chat_clear': 'Clear',
    'more_modules_title': 'All Workspace Tools',
    'crash_recovery_title': 'Interrupted Recording Found',
    'crash_recovery_subtitle': 'Recover saved local audio & transcript checkpoint',
    'recover_save': 'Recover & Save',
    'recover_resume': 'Resume Recording',
    'dismiss': 'Dismiss',
    'import_shared_inbox': 'Import Shared Inbox',
    'session_trash': 'Session Trash',
    'trash_label': 'Trash',
    'empty_trash': 'Empty Trash',
    'restore_label': 'Restore',
    'projects_label': 'Projects',
    'import_audio': 'Import Audio',
    'pick_audio_file': 'Browse File',
    'all_topics': 'All Topics',
    'new_topic': 'New Topic',
    'ask_ai': 'Ask AI',
    'enhance_transcript': 'Enhance Transcript',
    'run_skill': 'Run Skill',
    'knowledge_scan': 'Knowledge Scan',
    'export_label': 'Export',
    'os_share': 'Share',
    'branded_share': 'Branded Share',
    'carry_over': 'Carry Over',
    'continue_recording': 'Continue Recording',
    'export_wav': 'Export WAV',
    'delete_audio': 'Delete Audio',
    'publish_label': 'Publish',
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
    'sync_card_desc':
        'Sync end-to-end encrypted .voxvault snapshots between your phone and computer via self-hosted WebDAV (Nextcloud / Synology / Jianguoyun) or direct local Wi-Fi LAN.',
    'sync_webdav_title': 'WebDAV Encrypted Cloud Sync',
    'sync_lan_title': 'Direct LAN Wi-Fi Peer Sync',
    'sync_push': 'Push Encrypted',
    'sync_pull': 'Pull & Restore',
    'sync_save_config': 'Save Sync Config',
    'sync_start_lan_server': 'Start LAN Sync Host',
    'sync_stop_lan_server': 'Stop LAN Host',
    'ai_tools_card_title': 'Installed AI Tools & MCP Auto-Config',
    'ai_tools_card_desc':
        'Auto-detects local AI tools (Claude Desktop, Cursor, Windsurf, VS Code, Codex, Ollama, LM Studio) so you can copy the ready-to-use local MCP server config.',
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
    'live_bilingual': 'Bilingual Subtitles',
    'live_catch_up': '30s Catch-up',
    'live_coach': 'Live Coach',
    'live_coach_refresh': 'Refresh Cues',
    'live_catch_up_hint': 'Generate an instant 3-bullet recap of the latest discussion',
    'stop_generation': 'Stop',
    'streaming_reply': 'Streaming answer…',
    'smart_glossary_title': 'Smart Glossary & Auto-Correction',
    'smart_glossary_desc': 'Automatically correct domain acronyms, names, and misheard terms in live and post-hoc transcripts.',
    'apply_glossary': 'Apply Glossary',
    'add_glossary_rule': 'Add Rule',
    'bulk_glossary_import': 'Bulk Import',
    'waveform_clip_title': 'Audio Waveform & Highlight Clip',
    'export_highlight_clip': 'Export WAV Clip',
    'meeting_analytics_title': 'Meeting Analytics',
    'weekly_insights_title': '7-Day Voice Insights',
    'export_mermaid': 'Mermaid Mindmap',
    'export_csv': 'Export CSV',
    'save_to_file': 'Save File',
    'batch_import_audio': 'Batch Import',
    'batch_import_queue_title': 'Batch Audio Import Queue',
    'meeting_detector_title': 'Desktop Meeting Auto-Detector',
    'meeting_detector_desc': 'Automatically notice when Zoom, Teams, Tencent Meeting, Feishu, or DingTalk starts and offer 1-click recording.',
    'meeting_detected_action': 'Record Meeting',
    'new_chat': 'New Chat',
    'retry_last': 'Retry Last',
    'list_view': 'List View',
    'kanban_view': 'Kanban',
    'new_label': 'New Label',
    'new_item': 'New Item',
    'export_md': 'Export MD',
    'model_setup_title': 'Choose Your AI & Speech Model',
    'model_setup_subtitle':
        'On-device models run privately by default. Download a compact local model or connect a cloud model anytime.',
    'on_device_default': 'On-Device (Default)',
    'cloud_models': 'Cloud Models',
    'speech_model_label': 'Speech-to-Text (STT)',
    'ai_model_label': 'AI Summary & Chat (LLM)',
    'download_on_device': 'Download Built-in Model',
    'configure_model': 'Configure',
    'continue_without_model': 'Continue anyway',
    'model_ready': 'Ready',
    'model_needs_setup': 'Setup needed',
    'advanced_tools': 'Advanced',
    'more_tools': 'More Tools',
    'tap_to_record': 'Start Recording',
    'import_audio_short': 'Import Audio',
    'on_device_short': 'On-Device',
    'cloud_short': 'Cloud',
    'model_setup_needed': 'Setup Model',
    'g_coming_up': 'Coming up',
    'g_take_notes': 'Take notes',
    'g_prep': 'Prep',
    'g_all_notes': 'All notes',
    'g_new_note': 'New note',
    'g_new_folder': 'New folder',
    'g_ask_anything': 'Ask anything…',
    'g_ask_this_note': 'Ask this note…',
    'g_my_notes': 'My Notes',
    'g_enhanced': 'Enhanced',
    'g_enhance_notes': 'Enhance notes',
    'g_re_enhance': 'Re-enhance',
    'g_enhancing': 'Enhancing…',
    'g_transcript': 'Transcript',
    'g_share': 'Share',
    'g_copy_markdown': 'Copy Markdown',
    'g_copied': 'Copied to clipboard',
    'g_untitled_note': 'Untitled meeting',
    'g_my_notes_placeholder':
        'Jot rough bullets during the meeting…\nVoxBar weaves your notes and the live transcript into clean enhanced notes.',
    'g_enhanced_empty_title': 'Ready to enhance',
    'g_enhanced_empty_body':
        'Write a few rough notes or record audio, then tap Enhance notes to synthesize takeaways, decisions, and action items.',
    'g_listening': 'Listening',
    'g_paused': 'Paused',
    'g_stop_and_enhance': 'Stop & enhance',
    'g_resume_listening': 'Record',
    'g_today': 'TODAY',
    'g_yesterday': 'YESTERDAY',
    'g_this_week': 'THIS WEEK',
    'g_earlier': 'EARLIER',
    'g_search_notes_hint': 'Search notes & transcripts…',
    'g_no_notes_yet': 'No meeting notes yet',
    'g_no_notes_hint': 'Tap New note to start taking notes with live audio.',
    'g_folder': 'Folder',
    'g_template': 'Template',
    'g_meeting_prep': 'Meeting Prep',
    'g_import_audio_or_transcript': 'Import audio',
    'g_open_tasks': 'Action items',
    'g_action_items': 'Action items',
    'g_decisions': 'Decisions',
    'g_key_takeaways': 'Key takeaways',
    'g_scope_all_notes': 'All notes',
    'g_scope_this_note': 'This note',
    'g_scope_folder': 'Folder',
    'g_tap_to_return_live': 'Return to live note',
    'g_delete_note': 'Move to trash',
    'g_no_transcript_yet':
        'No transcript turns yet. Start recording to capture live speech in the background.',
    'g_private_note': 'On-device only',
  };

  static const Map<String, Map<String, String>> _tables = {
    'en': _en,
    'es': {
      'nav_home': 'Inicio',
      'nav_sessions': 'Sesiones',
      'nav_dictation': 'Dictado',
      'nav_tasks': 'Tareas',
      'nav_calendar': 'Calendario',
      'nav_knowledge': 'Conocimiento',
      'nav_chats': 'Chats',
      'nav_notes': 'Notas',
      'nav_workflows': 'Flujos',
      'nav_settings': 'Ajustes',
      'new_session': 'Nueva sesión',
      'search_hint': 'Buscar sesiones, transcripciones, notas, tareas...',
      'command_palette': 'Paleta de comandos',
      'private_ai_on': 'IA Privada Activa',
      'private_ai_hybrid': 'IA Híbrida',
      'assistant_drawer': 'Asistente',
      'workspaces': 'Espacios',
    },
    'fr': {
      'nav_home': 'Accueil',
      'nav_sessions': 'Sessions',
      'nav_dictation': 'Dictée',
      'nav_tasks': 'Tâches',
      'nav_calendar': 'Calendrier',
      'nav_knowledge': 'Connaissances',
      'nav_chats': 'Discussions',
      'nav_notes': 'Notes',
      'nav_workflows': 'Automatisations',
      'nav_settings': 'Paramètres',
      'new_session': 'Nouvelle session',
      'search_hint': 'Rechercher sessions, transcriptions, notes, tâches...',
      'command_palette': 'Palette de commandes',
      'private_ai_on': 'IA Privée Active',
      'private_ai_hybrid': 'IA Hybride',
      'assistant_drawer': 'Assistant',
      'workspaces': 'Espaces',
    },
    'de': {
      'nav_home': 'Start',
      'nav_sessions': 'Sitzungen',
      'nav_dictation': 'Diktat',
      'nav_tasks': 'Aufgaben',
      'nav_calendar': 'Kalender',
      'nav_knowledge': 'Wissen',
      'nav_chats': 'Chats',
      'nav_notes': 'Notizen',
      'nav_workflows': 'Workflows',
      'nav_settings': 'Einstellungen',
      'new_session': 'Neue Sitzung',
      'search_hint': 'Sitzungen, Transkripte, Notizen, Aufgaben suchen...',
      'command_palette': 'Befehlspalette',
      'private_ai_on': 'Private KI An',
      'private_ai_hybrid': 'Hybride KI',
      'assistant_drawer': 'Assistent',
      'workspaces': 'Arbeitsbereiche',
    },
    'ja': {
      'nav_home': 'ホーム',
      'nav_sessions': 'セッション',
      'nav_dictation': '音声入力',
      'nav_tasks': 'タスク',
      'nav_calendar': 'カレンダー',
      'nav_knowledge': 'ナレッジ',
      'nav_chats': 'チャット',
      'nav_notes': 'ノート',
      'nav_workflows': 'ワークフロー',
      'nav_settings': '設定',
      'new_session': '新規セッション',
      'search_hint': 'セッション・文字起こし・ノート・タスクを検索...',
      'command_palette': 'コマンドパレット',
      'private_ai_on': 'プライベートAI',
      'private_ai_hybrid': 'ハイブリッドAI',
      'assistant_drawer': 'アシスタント',
      'workspaces': 'ワークスペース',
    },
    'ko': {
      'nav_home': '홈',
      'nav_sessions': '세션',
      'nav_dictation': '받아쓰기',
      'nav_tasks': '작업',
      'nav_calendar': '캘린더',
      'nav_knowledge': '지식',
      'nav_chats': '채팅',
      'nav_notes': '노트',
      'nav_workflows': '워크플로',
      'nav_settings': '설정',
      'new_session': '새 세션',
      'search_hint': '세션, 녹취록, 노트, 작업 검색...',
      'command_palette': '명령 팔레트',
      'private_ai_on': '프라이빗 AI 켜짐',
      'private_ai_hybrid': '하이브리드 AI',
      'assistant_drawer': '어시스턴트',
      'workspaces': '워크스페이스',
    },
    'zh-CN': {
      'app_title': 'VoxBar — 本地优先随身对话智能助手',
      'nav_home': '主页',
      'nav_sessions': '会议记录',
      'nav_dictation': '语音听写',
      'nav_tasks': '待办任务',
      'nav_calendar': '日历',
      'nav_knowledge': '知识库',
      'nav_chats': 'AI 对话',
      'nav_notes': '随手笔记',
      'nav_workflows': '工作流',
      'nav_settings': '设置',
      'nav_more': '更多',
      'new_session': '新建录音',
      'search_hint': '搜索会议、中文转写、笔记、任务和记忆...',
      'search_hint_short': '搜索会议、笔记、中文关键词...',
      'command_palette': '命令面板',
      'private_ai_on': '隐私 AI 已开启',
      'private_ai_hybrid': '混合 AI',
      'assistant_drawer': '工作区助手',
      'workspaces': '工作区',
      'quick_record': '随手录',
      'pocket_quick_record_title': '随身快捷录音',
      'pocket_quick_record_sub': '单手即刻开录，支持离线中文/粤语/中英混说实时转写',
      'pocket_start_mic': '一键开始麦克风录音',
      'pocket_open_live': '进入实时转写界面',
      'pocket_resume': '继续录音',
      'pocket_pause': '暂停',
      'pocket_stop_save': '停止并生成中文摘要',
      'pocket_recording_now': '正在随身录音',
      'pocket_paused_now': '录音已暂停',
      'pocket_session_default_title': '随身语音记录',
      'quick_dictation': '快捷语音听写',
      'quick_note': '随手记一条',
      'lock_vault': '锁定隐私库',
      'unlock_vault': '解锁隐私库',
      'setup_tour': '新手引导',
      'toggle_theme': '切换深浅色主题',
      'no_matches': '未找到匹配内容。',
      'close': '关闭',
      'cancel': '取消',
      'create': '创建',
      'save': '保存',
      'home_greeting_sub': '本地优先的会议记录、实时中文转写与随身语音助手。',
      'home_local_first': '100% 本地离线可用',
      'home_start_session': '新建会议',
      'home_start_pocket_mic': '随手开录',
      'home_open_dictation': '语音听写',
      'home_upcoming': '即将开始的日程',
      'home_recent_sessions': '最近会议与录音',
      'home_open_tasks': '待办事项',
      'home_see_all': '查看全部',
      'home_no_upcoming': '暂无即将开始的日程。',
      'home_no_sessions': '还没有录音记录，点击「随手开录」即可开始。',
      'home_no_tasks': '暂无待办事项。',
      'new_session_title': '开始新录音 / 会议',
      'session_title_label': '记录标题',
      'session_title_hint': '例如：产品周会、客户沟通、随身灵感备忘',
      'meeting_template': '摘要模板',
      'capture_source': '录音来源',
      'source_mic_only': '仅麦克风（手机随身 / 面对面交谈）',
      'source_mic_system': '麦克风 + 系统音频（电脑线上会议）',
      'source_system_only': '仅系统音频',
      'asr_language': '语音识别语言',
      'summary_language': 'AI 摘要输出语言',
      'start_live_capture': '开始实时录音',
      'create_without_recording': '仅创建空白笔记',
      'private_session_only': '仅使用本地隐私 AI（绝不上传云端）',
      'settings_title': '设置',
      'settings_subtitle': '本地 AI 模型、手机随身模式、中文识别与隐私安全',
      'pocket_card_title': '手机随身模式与中文优化',
      'pocket_card_desc':
          '专为手机随身携带优化：自动切换为轻量中文引擎 SenseVoice Small (228 MB，支持普通话/粤语/中英混说) + Qwen3 0.6B，开启省电模式、单手快捷录音悬浮球与仅 Wi-Fi 下载模型。',
      'pocket_preset_btn': '一键开启中文手机随身预设',
      'pocket_preset_badge': '随身模式已开启',
      'pocket_mode_toggle': '手机随身模式（单手快捷交互）',
      'pocket_mode_sub': '显示单手「随手录」悬浮按钮、紧凑底栏与低功耗本地推理',
      'wifi_only_toggle': '仅在 Wi-Fi 下下载 AI 模型',
      'wifi_only_sub': '避免在移动数据网络下消耗流量下载 GGUF / ONNX 模型文件',
      'keep_awake_toggle': '录音时保持屏幕常亮',
      'keep_awake_sub': '防止手机熄屏导致长时间面对面录音被系统挂起',
      'interface_language_label': '界面显示语言（16 种语言）',
      'language_and_region_title': '语言与中文本地化',
      'transcription_language_label': '默认语音转写语言',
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
      'chat_clear': '清空',
      'more_modules_title': '全部工作区功能',
      'crash_recovery_title': '发现中断的录音记录',
      'crash_recovery_subtitle': '已自动保存本地音频与转写断点，可一键恢复或继续录制',
      'recover_save': '恢复并保存',
      'recover_resume': '继续录音',
      'dismiss': '忽略',
      'import_shared_inbox': '导入系统分享文件',
      'session_trash': '会议回收站',
      'trash_label': '回收站',
      'empty_trash': '清空回收站',
      'restore_label': '恢复',
      'projects_label': '项目',
      'import_audio': '导入音视频',
      'pick_audio_file': '选择本地文件',
      'all_topics': '全部主题',
      'new_topic': '新建主题',
      'ask_ai': '问 AI',
      'enhance_transcript': 'AI 润色逐字稿',
      'run_skill': '运行技能',
      'knowledge_scan': '提取记忆卡',
      'export_label': '导出',
      'os_share': '系统分享',
      'branded_share': '品牌分享',
      'carry_over': '流转待办',
      'continue_recording': '续录',
      'export_wav': '导出音频',
      'delete_audio': '删除音频',
      'publish_label': '发布推送',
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
      'sync_card_desc':
          '通过自建 WebDAV（坚果云 / Nextcloud / 群晖）或同一局域网 Wi-Fi 点对点直连，在手机与电脑之间安全同步加密的 .voxvault 数据包，服务端无法解密内容。',
      'sync_webdav_title': 'WebDAV 加密云同步',
      'sync_lan_title': '局域网 Wi-Fi 直连同步',
      'sync_push': '加密推送',
      'sync_pull': '拉取并恢复',
      'sync_save_config': '保存同步配置',
      'sync_start_lan_server': '启动局域网接收端',
      'sync_stop_lan_server': '停止局域网服务',
      'ai_tools_card_title': '本机 AI 工具检测与 MCP 一键配置',
      'ai_tools_card_desc':
          '自动检测电脑已安装的 AI 工具（Claude Desktop、Cursor、Windsurf、VS Code、Codex、Ollama、LM Studio），一键复制本地 MCP 配置接入你的会议记忆库。',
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
      'live_bilingual': '双语实时字幕',
      'live_catch_up': '快速回顾',
      'live_coach': '实时会议教练',
      'live_coach_refresh': '刷新建议',
      'live_catch_up_hint': '一键生成最近几分钟讨论的 3 条核心速览',
      'stop_generation': '停止生成',
      'streaming_reply': '正在流式生成回答…',
      'smart_glossary_title': '智能术语表与纠错词典',
      'smart_glossary_desc': '在实时转写与历史记录中自动纠正专有名词、缩略语与同音误听。',
      'apply_glossary': '应用术语纠错',
      'add_glossary_rule': '添加词条',
      'bulk_glossary_import': '批量导入',
      'waveform_clip_title': '音频波形与高光片段裁剪',
      'export_highlight_clip': '导出 WAV 片段',
      'meeting_analytics_title': '会议语音洞察分析',
      'weekly_insights_title': '近 7 天语音效率洞察',
      'export_mermaid': 'Mermaid 思维导图',
      'export_csv': '导出 CSV',
      'save_to_file': '保存到文件',
      'batch_import_audio': '批量导入音频',
      'batch_import_queue_title': '批量音频转写队列',
      'meeting_detector_title': '桌面会议软件自动检测',
      'meeting_detector_desc': '自动感知 Zoom、腾讯会议、飞书、钉钉、Teams 等会议启动，并提供一键开始录制。',
      'meeting_detected_action': '立即录制',
      'new_chat': '新建对话',
      'retry_last': '重试上一条',
      'list_view': '列表视图',
      'kanban_view': '看板视图',
      'new_label': '新建标签',
      'new_item': '新建事项',
      'export_md': '导出 MD',
      'model_setup_title': '配置语音与 AI 模型',
      'model_setup_subtitle': '默认优先使用端侧本地模型保护隐私。可一键下载内置轻量模型，或配置 OpenAI / Azure 等云端模型。',
      'on_device_default': '端侧默认模型',
      'cloud_models': '云端大模型',
      'speech_model_label': '语音转写 (STT)',
      'ai_model_label': 'AI 总结与对话 (LLM)',
      'download_on_device': '一键下载端侧模型',
      'configure_model': '去配置',
      'continue_without_model': '暂不配置，继续使用',
      'model_ready': '已就绪',
      'model_needs_setup': '待下载 / 配置',
      'advanced_tools': '高级设置',
      'more_tools': '更多工具',
      'tap_to_record': '开始录音',
      'import_audio_short': '导入音频',
      'on_device_short': '端侧模型',
      'cloud_short': '云端模型',
      'model_setup_needed': '配置模型',
      'g_coming_up': '即将开始',
      'g_take_notes': '开始记笔记',
      'g_prep': '会前简报',
      'g_all_notes': '全部笔记',
      'g_new_note': '新建笔记',
      'g_new_folder': '新建文件夹',
      'g_ask_anything': '问任何会议记录…',
      'g_ask_this_note': '向本场会议提问…',
      'g_my_notes': '我的笔记',
      'g_enhanced': 'AI 增强',
      'g_enhance_notes': 'AI 增强笔记',
      'g_re_enhance': '重新增强',
      'g_enhancing': '正在整理…',
      'g_transcript': '逐字稿',
      'g_share': '分享',
      'g_copy_markdown': '复制 Markdown',
      'g_copied': '已复制到剪贴板',
      'g_untitled_note': '未命名会议',
      'g_my_notes_placeholder':
          '随手记下关键要点…\n结束后点击「AI 增强笔记」，VoxBar 会将你的要点与实时转写自动融合成结构化纪要。',
      'g_enhanced_empty_title': '随时可生成增强笔记',
      'g_enhanced_empty_body':
          '记下几条要点或录制音频，点击「AI 增强笔记」即可自动提炼要点、结论与待办行动项。',
      'g_listening': '正在聆听',
      'g_paused': '已暂停',
      'g_stop_and_enhance': '结束并增强',
      'g_resume_listening': '录音',
      'g_today': '今天',
      'g_yesterday': '昨天',
      'g_this_week': '本周',
      'g_earlier': '更早',
      'g_search_notes_hint': '搜索会议笔记与逐字稿…',
      'g_no_notes_yet': '还没有会议笔记',
      'g_no_notes_hint': '点击「新建笔记」，边录边记，AI 自动为你整理。',
      'g_folder': '文件夹',
      'g_template': '模板',
      'g_meeting_prep': '会前准备',
      'g_import_audio_or_transcript': '导入音频',
      'g_open_tasks': '待办事项',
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
      'nav_home': '首頁',
      'nav_sessions': '會議記錄',
      'nav_dictation': '語音聽寫',
      'nav_tasks': '待辦任務',
      'nav_calendar': '行事曆',
      'nav_knowledge': '知識庫',
      'nav_chats': 'AI 對話',
      'nav_notes': '隨手筆記',
      'nav_workflows': '工作流程',
      'nav_settings': '設定',
      'nav_more': '更多',
      'new_session': '新增錄音',
      'search_hint': '搜尋會議、中文逐字稿、筆記、任務與記憶...',
      'search_hint_short': '搜尋會議、筆記、中文關鍵字...',
      'command_palette': '命令面板',
      'private_ai_on': '隱私 AI 已開啟',
      'private_ai_hybrid': '混合 AI',
      'assistant_drawer': '工作區助手',
      'workspaces': '工作區',
      'quick_record': '隨手錄',
      'pocket_quick_record_title': '隨身快捷錄音',
      'pocket_quick_record_sub': '單手即刻開錄，支援離線中文/粵語/中英混說即時轉寫',
      'pocket_start_mic': '一鍵開始麥克風錄音',
      'pocket_open_live': '進入即時轉寫畫面',
      'pocket_resume': '繼續錄音',
      'pocket_pause': '暫停',
      'pocket_stop_save': '停止並產生中文摘要',
      'pocket_recording_now': '正在隨身錄音',
      'pocket_paused_now': '錄音已暫停',
      'pocket_session_default_title': '隨身語音記錄',
      'quick_dictation': '快捷語音聽寫',
      'quick_note': '隨手記一筆',
      'lock_vault': '鎖定隱私庫',
      'unlock_vault': '解鎖隱私庫',
      'setup_tour': '新手導覽',
      'toggle_theme': '切換深淺色主題',
      'no_matches': '找不到符合的內容。',
      'close': '關閉',
      'cancel': '取消',
      'create': '建立',
      'save': '儲存',
      'home_greeting_sub': '本地優先的會議記錄、即時中文轉寫與隨身語音助手。',
      'home_local_first': '100% 本地離線可用',
      'home_start_session': '新增會議',
      'home_start_pocket_mic': '隨手開錄',
      'home_open_dictation': '語音聽寫',
      'home_upcoming': '即將開始的行程',
      'home_recent_sessions': '最近會議與錄音',
      'home_open_tasks': '待辦事項',
      'home_see_all': '查看全部',
      'home_no_upcoming': '目前沒有即將開始的行程。',
      'home_no_sessions': '尚無錄音記錄，點擊「隨手開錄」即可開始。',
      'home_no_tasks': '目前沒有待辦事項。',
      'new_session_title': '開始新錄音 / 會議',
      'session_title_label': '記錄標題',
      'session_title_hint': '例如：產品週會、客戶訪談、隨身靈感備忘',
      'meeting_template': '摘要範本',
      'capture_source': '錄音來源',
      'source_mic_only': '僅麥克風（手機隨身 / 面對面交談）',
      'source_mic_system': '麥克風 + 系統音訊（電腦線上會議）',
      'source_system_only': '僅系統音訊',
      'asr_language': '語音辨識語言',
      'summary_language': 'AI 摘要輸出語言',
      'start_live_capture': '開始即時錄音',
      'create_without_recording': '僅建立空白筆記',
      'private_session_only': '僅使用本地隱私 AI（絕不上傳雲端）',
      'settings_title': '設定',
      'settings_subtitle': '本地 AI 模型、手機隨身模式、中文辨識與隱私安全',
      'pocket_card_title': '手機隨身模式與中文優化',
      'pocket_card_desc':
          '專為手機隨身攜帶優化：自動切換為輕量中文引擎 SenseVoice Small (228 MB，支援國語/粵語/中英混說) + Qwen3 0.6B，開啟省電模式、單手快捷錄音與僅 Wi-Fi 下載模型。',
      'pocket_preset_btn': '一鍵開啟中文手機隨身預設',
      'pocket_preset_badge': '隨身模式已開啟',
      'pocket_mode_toggle': '手機隨身模式（單手快捷互動）',
      'pocket_mode_sub': '顯示單手「隨手錄」懸浮按鈕、精簡底欄與低功耗本地推論',
      'wifi_only_toggle': '僅在 Wi-Fi 下下載 AI 模型',
      'wifi_only_sub': '避免在行動數據網路下消耗流量下載 GGUF / ONNX 模型檔',
      'keep_awake_toggle': '錄音時保持螢幕恆亮',
      'keep_awake_sub': '防止手機休眠導致長時間面對面錄音中斷',
      'interface_language_label': '介面顯示語言（16 種語言）',
      'language_and_region_title': '語言與中文本地化',
      'transcription_language_label': '預設語音轉寫語言',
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
      'chat_clear': '清空',
      'more_modules_title': '全部工作區功能',
      'crash_recovery_title': '發現中斷的錄音記錄',
      'crash_recovery_subtitle': '已自動儲存本地音訊與逐字稿斷點，可一鍵復原或繼續錄製',
      'recover_save': '復原並儲存',
      'recover_resume': '繼續錄音',
      'dismiss': '忽略',
      'import_shared_inbox': '匯入系統分享檔案',
      'session_trash': '會議回收桶',
      'trash_label': '回收桶',
      'empty_trash': '清空回收桶',
      'restore_label': '復原',
      'projects_label': '專案',
      'import_audio': '匯入音視訊',
      'pick_audio_file': '選擇本機檔案',
      'all_topics': '全部主題',
      'new_topic': '新增主題',
      'ask_ai': '問 AI',
      'enhance_transcript': 'AI 潤飾逐字稿',
      'run_skill': '執行技能',
      'knowledge_scan': '擷取記憶卡',
      'export_label': '匯出',
      'os_share': '系統分享',
      'branded_share': '品牌分享',
      'carry_over': '流轉待辦',
      'continue_recording': '續錄',
      'export_wav': '匯出音訊',
      'delete_audio': '刪除音訊',
      'publish_label': '發佈推送',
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
      'sync_card_desc':
          '透過自建 WebDAV（Nextcloud / Synology）或同一區域網路 Wi-Fi 點對點直連，在手機與電腦之間安全同步加密的 .voxvault 資料包。',
      'sync_webdav_title': 'WebDAV 加密雲端同步',
      'sync_lan_title': '區域網路 Wi-Fi 直連同步',
      'sync_push': '加密推送',
      'sync_pull': '拉取並復原',
      'sync_save_config': '儲存同步設定',
      'sync_start_lan_server': '啟動區域網路接收端',
      'sync_stop_lan_server': '停止區域網路服務',
      'ai_tools_card_title': '本機 AI 工具偵測與 MCP 一鍵設定',
      'ai_tools_card_desc':
          '自動偵測電腦已安裝的 AI 工具（Claude Desktop、Cursor、Windsurf、VS Code、Codex、Ollama、LM Studio），一鍵複製本地 MCP 設定。',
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
      'live_bilingual': '雙語即時字幕',
      'live_catch_up': '快速回顧',
      'live_coach': '即時會議教練',
      'live_coach_refresh': '重新整理建議',
      'live_catch_up_hint': '一鍵產生最近討論的 3 條重點速覽',
      'stop_generation': '停止產生',
      'streaming_reply': '正在串流產生回答…',
      'smart_glossary_title': '智慧術語表與糾錯詞典',
      'smart_glossary_desc': '在即時轉寫與歷史記錄中自動修正專有名詞、縮寫與誤聽。',
      'apply_glossary': '套用術語糾錯',
      'add_glossary_rule': '新增詞條',
      'bulk_glossary_import': '批次匯入',
      'waveform_clip_title': '音訊波形與精選片段裁剪',
      'export_highlight_clip': '匯出 WAV 片段',
      'meeting_analytics_title': '會議語音洞察分析',
      'weekly_insights_title': '近 7 天語音效率洞察',
      'export_mermaid': 'Mermaid 心智圖',
      'export_csv': '匯出 CSV',
      'save_to_file': '儲存至檔案',
      'batch_import_audio': '批次匯入音訊',
      'batch_import_queue_title': '批次音訊轉寫佇列',
      'meeting_detector_title': '桌面會議軟體自動偵測',
      'meeting_detector_desc': '自動感知 Zoom、騰訊會議、飛書、釘釘、Teams 等會議啟動，並提供一鍵開始錄製。',
      'meeting_detected_action': '立即錄製',
      'new_chat': '新增對話',
      'retry_last': '重試上一則',
      'list_view': '清單檢視',
      'kanban_view': '看板檢視',
      'new_label': '新增標籤',
      'new_item': '新增事項',
      'export_md': '匯出 MD',
      'g_coming_up': '即將開始',
      'g_take_notes': '開始記筆記',
      'g_prep': '會前簡報',
      'g_all_notes': '全部筆記',
      'g_new_note': '新增筆記',
      'g_new_folder': '新增資料夾',
      'g_ask_anything': '詢問任何會議記錄…',
      'g_ask_this_note': '針對這場會議提問…',
      'g_my_notes': '我的筆記',
      'g_enhanced': 'AI 增強',
      'g_enhance_notes': 'AI 增強筆記',
      'g_re_enhance': '重新增強',
      'g_enhancing': '正在整理…',
      'g_transcript': '逐字稿',
      'g_share': '分享',
      'g_copy_markdown': '複製 Markdown',
      'g_copied': '已複製到剪貼簿',
      'g_untitled_note': '未命名會議',
      'g_my_notes_placeholder':
          '隨手記下關鍵要點…\n結束後點擊「AI 增強筆記」，VoxBar 會將你的要點與即時轉寫自動融合成結構化紀要。',
      'g_enhanced_empty_title': '隨時可產生增強筆記',
      'g_enhanced_empty_body':
          '記下幾條要點或錄製音訊，點擊「AI 增強筆記」即可自動提煉要點、結論與待辦事項。',
      'g_listening': '正在聆聽',
      'g_paused': '已暫停',
      'g_stop_and_enhance': '結束並增強',
      'g_resume_listening': '錄音',
      'g_today': '今天',
      'g_yesterday': '昨天',
      'g_this_week': '本週',
      'g_earlier': '更早',
      'g_search_notes_hint': '搜尋會議筆記與逐字稿…',
      'g_no_notes_yet': '還沒有會議筆記',
      'g_no_notes_hint': '點擊「新增筆記」，邊錄邊記，AI 自動為你整理。',
      'g_folder': '資料夾',
      'g_template': '範本',
      'g_meeting_prep': '會前準備',
      'g_import_audio_or_transcript': '匯入音訊',
      'g_open_tasks': '待辦事項',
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
    'pt-BR': {
      'nav_home': 'Início',
      'nav_sessions': 'Sessões',
      'nav_dictation': 'Ditado',
      'nav_tasks': 'Tarefas',
      'nav_calendar': 'Calendário',
      'nav_knowledge': 'Conhecimento',
      'nav_chats': 'Conversas',
      'nav_notes': 'Notas',
      'nav_workflows': 'Fluxos',
      'nav_settings': 'Configurações',
      'new_session': 'Nova sessão',
      'search_hint': 'Pesquisar sessões, transcrições, notas, tarefas...',
      'command_palette': 'Paleta de comandos',
      'private_ai_on': 'IA Privada Ativa',
      'private_ai_hybrid': 'IA Híbrida',
      'assistant_drawer': 'Assistente',
      'workspaces': 'Espaços',
    },
    'pt-PT': {
      'nav_home': 'Início',
      'nav_sessions': 'Sessões',
      'nav_dictation': 'Ditado',
      'nav_tasks': 'Tarefas',
      'nav_calendar': 'Calendário',
      'nav_knowledge': 'Conhecimento',
      'nav_chats': 'Conversas',
      'nav_notes': 'Notas',
      'nav_workflows': 'Fluxos',
      'nav_settings': 'Definições',
      'new_session': 'Nova sessão',
      'search_hint': 'Pesquisar sessões, transcrições, notas, tarefas...',
      'command_palette': 'Paleta de comandos',
      'private_ai_on': 'IA Privada Ativa',
      'private_ai_hybrid': 'IA Híbrida',
      'assistant_drawer': 'Assistente',
      'workspaces': 'Espaços',
    },
    'it': {
      'nav_home': 'Home',
      'nav_sessions': 'Sessioni',
      'nav_dictation': 'Dettatura',
      'nav_tasks': 'Attività',
      'nav_calendar': 'Calendario',
      'nav_knowledge': 'Conoscenza',
      'nav_chats': 'Chat',
      'nav_notes': 'Note',
      'nav_workflows': 'Flussi',
      'nav_settings': 'Impostazioni',
      'new_session': 'Nuova sessione',
      'search_hint': 'Cerca sessioni, trascrizioni, note, attività...',
      'command_palette': 'Palette comandi',
      'private_ai_on': 'IA Privata Attiva',
      'private_ai_hybrid': 'IA Ibrida',
      'assistant_drawer': 'Assistente',
      'workspaces': 'Spazi di lavoro',
    },
    'nl': {
      'nav_home': 'Start',
      'nav_sessions': 'Sessies',
      'nav_dictation': 'Dicteren',
      'nav_tasks': 'Taken',
      'nav_calendar': 'Agenda',
      'nav_knowledge': 'Kennis',
      'nav_chats': 'Chats',
      'nav_notes': 'Notities',
      'nav_workflows': 'Workflows',
      'nav_settings': 'Instellingen',
      'new_session': 'Nieuwe sessie',
      'search_hint': 'Zoek sessies, transcripties, notities, taken...',
      'command_palette': 'Opdrachtpalet',
      'private_ai_on': 'Privé-AI Aan',
      'private_ai_hybrid': 'Hybride AI',
      'assistant_drawer': 'Assistent',
      'workspaces': 'Werkruimtes',
    },
    'pl': {
      'nav_home': 'Start',
      'nav_sessions': 'Sesje',
      'nav_dictation': 'Dyktowanie',
      'nav_tasks': 'Zadania',
      'nav_calendar': 'Kalendarz',
      'nav_knowledge': 'Wiedza',
      'nav_chats': 'Czaty',
      'nav_notes': 'Notatki',
      'nav_workflows': 'Przepływy',
      'nav_settings': 'Ustawienia',
      'new_session': 'Nowa sesja',
      'search_hint': 'Szukaj sesji, transkrypcji, notatek, zadań...',
      'command_palette': 'Paleta poleceń',
      'private_ai_on': 'Prywatne AI Wł.',
      'private_ai_hybrid': 'Hybrydowe AI',
      'assistant_drawer': 'Asystent',
      'workspaces': 'Przestrzenie',
    },
    'ru': {
      'nav_home': 'Главная',
      'nav_sessions': 'Сессии',
      'nav_dictation': 'Диктовка',
      'nav_tasks': 'Задачи',
      'nav_calendar': 'Календарь',
      'nav_knowledge': 'Знания',
      'nav_chats': 'Чаты',
      'nav_notes': 'Заметки',
      'nav_workflows': 'Сценарии',
      'nav_settings': 'Настройки',
      'new_session': 'Новая сессия',
      'search_hint': 'Поиск сессий, расшифровок, заметок, задач...',
      'command_palette': 'Палитра команд',
      'private_ai_on': 'Приватный ИИ',
      'private_ai_hybrid': 'Гибридный ИИ',
      'assistant_drawer': 'Ассистент',
      'workspaces': 'Пространства',
    },
    'tr': {
      'nav_home': 'Ana Sayfa',
      'nav_sessions': 'Oturumlar',
      'nav_dictation': 'Dikte',
      'nav_tasks': 'Görevler',
      'nav_calendar': 'Takvim',
      'nav_knowledge': 'Bilgi',
      'nav_chats': 'Sohbetler',
      'nav_notes': 'Notlar',
      'nav_workflows': 'İş Akışları',
      'nav_settings': 'Ayarlar',
      'new_session': 'Yeni Oturum',
      'search_hint': 'Oturum, döküm, not ve görev ara...',
      'command_palette': 'Komut Paleti',
      'private_ai_on': 'Özel Yapay Zeka',
      'private_ai_hybrid': 'Hibrit Yapay Zeka',
      'assistant_drawer': 'Asistan',
      'workspaces': 'Çalışma Alanları',
    },
    'uk': {
      'nav_home': 'Головна',
      'nav_sessions': 'Сесії',
      'nav_dictation': 'Диктування',
      'nav_tasks': 'Завдання',
      'nav_calendar': 'Календар',
      'nav_knowledge': 'Знання',
      'nav_chats': 'Чати',
      'nav_notes': 'Нотатки',
      'nav_workflows': 'Сценарії',
      'nav_settings': 'Налаштування',
      'new_session': 'Нова сесія',
      'search_hint': 'Пошук сесій, розшифровок, нотаток, завдань...',
      'command_palette': 'Палітра команд',
      'private_ai_on': 'Приватний ШІ',
      'private_ai_hybrid': 'Гібридний ШІ',
      'assistant_drawer': 'Асистент',
      'workspaces': 'Простори',
    },
  };
}

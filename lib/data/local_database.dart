import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/domain_models.dart';
import 'app_catalogs.dart';

/// Local-first SQLite + FTS5 persistence store mirroring TalkBar's local
/// workspace architecture across iOS, Android, Windows, and Linux.
class LocalDatabase {
  LocalDatabase._(this._db, this.dbPath);

  final Database _db;
  final String dbPath;

  static bool _ffiInitialized = false;

  static void ensureInitialized() {
    if (_ffiInitialized) return;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    _ffiInitialized = true;
  }

  static Future<LocalDatabase> open({
    String? customPath,
    bool seedIfEmpty = true,
  }) async {
    ensureInitialized();
    final String path;
    if (customPath != null) {
      path = customPath;
    } else {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      path = p.join(dir.path, 'voxbar_workspace.db');
    }

    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 8,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
          await db.execute('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA busy_timeout = 5000');
          await db.execute('PRAGMA synchronous = NORMAL');
          await db.execute('PRAGMA temp_store = MEMORY');
        },
        onCreate: (db, version) async {
          await _createSchema(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await _upgradeToV2(db);
          }
          if (oldVersion < 3) {
            await _upgradeToV3(db);
          }
          if (oldVersion < 4) {
            await _upgradeToV4(db);
          }
          if (oldVersion < 5) {
            await _upgradeToV5(db);
          }
          if (oldVersion < 6) {
            await _upgradeToV6(db);
          }
          if (oldVersion < 7) {
            await _upgradeToV7(db);
          }
          if (oldVersion < 8) {
            await _upgradeToV8(db);
          }
        },
      ),
    );

    final instance = LocalDatabase._(db, path);
    if (seedIfEmpty) {
      await instance._seedDefaultWorkspaceIfNeeded();
      await instance._ensureBuiltInDefaults();
    }
    return instance;
  }

  static Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    final exists = cols.any((c) => c['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  static Future<void> _upgradeToV2(Database db) async {
    // sessions v2 columns
    await _addColumnIfMissing(db, 'sessions', 'agenda_json', "TEXT NOT NULL DEFAULT '[]'");
    await _addColumnIfMissing(db, 'sessions', 'markers_json', "TEXT NOT NULL DEFAULT '[]'");
    await _addColumnIfMissing(db, 'sessions', 'calendar_event_id', 'TEXT');
    await _addColumnIfMissing(db, 'sessions', 'series_id', 'TEXT');
    await _addColumnIfMissing(db, 'sessions', 'language', "TEXT NOT NULL DEFAULT 'auto'");
    await _addColumnIfMissing(db, 'sessions', 'translation_target', "TEXT NOT NULL DEFAULT ''");
    await _addColumnIfMissing(db, 'sessions', 'enhancement_json', 'TEXT');

    // transcript_turns v2 columns
    await _addColumnIfMissing(db, 'transcript_turns', 'channel', "TEXT NOT NULL DEFAULT 'mic'");
    await _addColumnIfMissing(db, 'transcript_turns', 'translated_text', "TEXT NOT NULL DEFAULT ''");
    await _addColumnIfMissing(db, 'transcript_turns', 'is_edited', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'transcript_turns', 'is_excluded', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'transcript_turns', 'confidence', 'REAL NOT NULL DEFAULT 1.0');

    // action_items v2 columns
    await _addColumnIfMissing(db, 'action_items', 'priority', "TEXT NOT NULL DEFAULT 'medium'");
    await _addColumnIfMissing(db, 'action_items', 'board_column', "TEXT NOT NULL DEFAULT 'todo'");
    await _addColumnIfMissing(db, 'action_items', 'label_ids_json', "TEXT NOT NULL DEFAULT '[]'");
    await _addColumnIfMissing(db, 'action_items', 'assignee_contact_id', 'TEXT');
    await _addColumnIfMissing(db, 'action_items', 'carried_over_from_session_id', 'TEXT');

    // notes v2 columns
    await _addColumnIfMissing(db, 'notes', 'is_trashed', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'notes', 'voice_memo_path', 'TEXT');
    await _addColumnIfMissing(db, 'notes', 'voice_memo_duration', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'notes', 'tags_json', "TEXT NOT NULL DEFAULT '[]'");

    // chat_threads & chat_messages v2 columns
    await _addColumnIfMissing(db, 'chat_threads', 'model_override_provider_id', 'TEXT');
    await _addColumnIfMissing(db, 'chat_threads', 'skill_id', 'TEXT');
    await _addColumnIfMissing(db, 'chat_messages', 'proposals_json', "TEXT NOT NULL DEFAULT '[]'");

    await _createV2Tables(db);
  }

  static Future<void> _createV2Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS task_labels (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color_hex TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS dictation_entries (
        id TEXT PRIMARY KEY,
        raw_text TEXT NOT NULL,
        polished_text TEXT NOT NULL,
        style TEXT NOT NULL DEFAULT 'clean',
        language TEXT NOT NULL DEFAULT 'auto',
        duration_ms INTEGER NOT NULL DEFAULT 0,
        audio_path TEXT,
        note_id TEXT,
        session_id TEXT,
        is_starred INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS calendar_series (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        cadence TEXT NOT NULL DEFAULT 'weekly',
        default_template_id TEXT NOT NULL DEFAULT 'tpl-general',
        default_project_id TEXT,
        participants_json TEXT NOT NULL DEFAULT '[]',
        color_hex TEXT NOT NULL DEFAULT '#D97706',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS calendar_events (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        starts_at INTEGER NOT NULL,
        ends_at INTEGER NOT NULL,
        location TEXT NOT NULL DEFAULT '',
        meeting_url TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        attendees_json TEXT NOT NULL DEFAULT '[]',
        series_id TEXT,
        project_id TEXT,
        linked_session_id TEXT,
        prep_brief TEXT NOT NULL DEFAULT '',
        reminder_minutes INTEGER NOT NULL DEFAULT 5,
        source TEXT NOT NULL DEFAULT 'local',
        occurrence_status TEXT NOT NULL DEFAULT 'scheduled',
        snoozed_until INTEGER,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS skills (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'General',
        prompt_template TEXT NOT NULL DEFAULT '',
        is_built_in INTEGER NOT NULL DEFAULT 0,
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS workflows (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        trigger_kind TEXT NOT NULL DEFAULT 'session_stopped',
        action_kind TEXT NOT NULL DEFAULT 'generate_summary',
        skill_id TEXT,
        enabled INTEGER NOT NULL DEFAULT 1,
        last_run_at INTEGER,
        last_run_summary TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _upgradeToV3(Database db) async {
    // projects v3 columns
    await _addColumnIfMissing(db, 'projects', 'workspace_id', "TEXT NOT NULL DEFAULT 'ws_default'");
    await _addColumnIfMissing(db, 'projects', 'is_pinned', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'projects', 'is_trashed', 'INTEGER NOT NULL DEFAULT 0');

    // sessions v3 columns
    await _addColumnIfMissing(db, 'sessions', 'workspace_id', "TEXT NOT NULL DEFAULT 'ws_default'");
    await _addColumnIfMissing(db, 'sessions', 'is_trashed', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'sessions', 'summary_length', "TEXT NOT NULL DEFAULT 'balanced'");
    await _addColumnIfMissing(db, 'sessions', 'summary_language', "TEXT NOT NULL DEFAULT 'auto'");
    await _addColumnIfMissing(db, 'sessions', 'attached_note_ids_json', "TEXT NOT NULL DEFAULT '[]'");
    await _addColumnIfMissing(db, 'sessions', 'attached_memory_ids_json', "TEXT NOT NULL DEFAULT '[]'");

    // knowledge_cards v3 columns
    await _addColumnIfMissing(db, 'knowledge_cards', 'lifecycle_status', "TEXT NOT NULL DEFAULT 'active'");
    await _addColumnIfMissing(db, 'knowledge_cards', 'confidence', 'REAL NOT NULL DEFAULT 0.85');
    await _addColumnIfMissing(db, 'knowledge_cards', 'scope', "TEXT NOT NULL DEFAULT 'workspace'");
    await _addColumnIfMissing(db, 'knowledge_cards', 'custom_category_id', 'TEXT');
    await _addColumnIfMissing(db, 'knowledge_cards', 'superseded_by_id', 'TEXT');

    // chat_threads v3 columns
    await _addColumnIfMissing(db, 'chat_threads', 'attached_notes_json', "TEXT NOT NULL DEFAULT '[]'");
    await _addColumnIfMissing(db, 'chat_threads', 'is_trashed', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'chat_threads', 'workspace_id', "TEXT NOT NULL DEFAULT 'ws_default'");

    // calendar_events v3 columns
    await _addColumnIfMissing(db, 'calendar_events', 'occurrence_status', "TEXT NOT NULL DEFAULT 'scheduled'");
    await _addColumnIfMissing(db, 'calendar_events', 'snoozed_until', 'INTEGER');

    await _createV3Tables(db);
  }

  static Future<void> _upgradeToV4(Database db) async {
    await _addColumnIfMissing(
      db,
      'chat_threads',
      'grounding_mode',
      "TEXT NOT NULL DEFAULT 'workspace'",
    );
    await _createV4Tables(db);
  }

  static Future<void> _createV4Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS session_summary_variants (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        template_id TEXT NOT NULL,
        summary_length TEXT NOT NULL DEFAULT 'balanced',
        summary_language TEXT NOT NULL DEFAULT 'auto',
        summary_json TEXT NOT NULL DEFAULT '{}',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_summary_variants_session
      ON session_summary_variants(session_id)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS session_keywords (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        keyword TEXT NOT NULL,
        score REAL NOT NULL DEFAULT 1.0,
        dismissed INTEGER NOT NULL DEFAULT 0,
        topic_id TEXT,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_session_keywords_session
      ON session_keywords(session_id)
    ''');
  }

  static Future<void> _upgradeToV5(Database db) async {
    await _addColumnIfMissing(
      db,
      'contacts',
      'speaker_aliases_json',
      "TEXT NOT NULL DEFAULT '[]'",
    );
    await _addColumnIfMissing(
      db,
      'contacts',
      'tags_json',
      "TEXT NOT NULL DEFAULT '[]'",
    );
    await _addColumnIfMissing(
      db,
      'contacts',
      'is_archived',
      'INTEGER NOT NULL DEFAULT 0',
    );
    await _createV5Tables(db);
  }

  static Future<void> _upgradeToV6(Database db) async {
    await _addColumnIfMissing(
      db,
      'notes',
      'attachments_json',
      "TEXT NOT NULL DEFAULT '[]'",
    );
    await _createV6Tables(db);
  }

  static Future<void> _createV6Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recoverable_sessions (
        session_id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        audio_path TEXT,
        duration_seconds INTEGER NOT NULL DEFAULT 0,
        turn_count INTEGER NOT NULL DEFAULT 0,
        audio_mode TEXT NOT NULL DEFAULT 'micAndSystem',
        saved_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _createV5Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS meeting_preps (
        id TEXT PRIMARY KEY,
        calendar_event_id TEXT NOT NULL DEFAULT '',
        series_id TEXT,
        workspace_id TEXT NOT NULL DEFAULT 'ws_default',
        title TEXT NOT NULL,
        summary_markdown TEXT NOT NULL DEFAULT '',
        talking_points_json TEXT NOT NULL DEFAULT '[]',
        open_tasks_json TEXT NOT NULL DEFAULT '[]',
        participant_contact_ids_json TEXT NOT NULL DEFAULT '[]',
        source_session_ids_json TEXT NOT NULL DEFAULT '[]',
        relevant_memory_ids_json TEXT NOT NULL DEFAULT '[]',
        edited_by_user INTEGER NOT NULL DEFAULT 0,
        generated_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_meeting_preps_event
      ON meeting_preps(calendar_event_id, updated_at DESC)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS document_chunks (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL,
        workspace_id TEXT NOT NULL DEFAULT 'ws_default',
        chunk_index INTEGER NOT NULL,
        content TEXT NOT NULL,
        heading TEXT NOT NULL DEFAULT '',
        token_estimate INTEGER NOT NULL DEFAULT 0,
        embedding_json TEXT NOT NULL DEFAULT '[]',
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_document_chunks_doc
      ON document_chunks(document_id, chunk_index)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS calendar_accounts (
        id TEXT PRIMARY KEY,
        provider TEXT NOT NULL,
        display_name TEXT NOT NULL,
        email TEXT NOT NULL DEFAULT '',
        server_url TEXT NOT NULL DEFAULT '',
        calendar_path TEXT NOT NULL DEFAULT 'primary',
        access_token TEXT NOT NULL DEFAULT '',
        refresh_token TEXT NOT NULL DEFAULT '',
        client_id TEXT NOT NULL DEFAULT '',
        username TEXT NOT NULL DEFAULT '',
        app_password TEXT NOT NULL DEFAULT '',
        sync_enabled INTEGER NOT NULL DEFAULT 1,
        reminder_minutes_before INTEGER NOT NULL DEFAULT 15,
        auto_generate_prep INTEGER NOT NULL DEFAULT 1,
        last_synced_at INTEGER,
        last_sync_status TEXT NOT NULL DEFAULT 'Not synced yet',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS external_connectors (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        name TEXT NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        endpoint_or_path TEXT NOT NULL DEFAULT '',
        api_token TEXT NOT NULL DEFAULT '',
        database_or_parent_id TEXT NOT NULL DEFAULT '',
        channel_or_folder TEXT NOT NULL DEFAULT '',
        auto_export_on_stop INTEGER NOT NULL DEFAULT 0,
        last_export_at INTEGER,
        last_status TEXT NOT NULL DEFAULT 'Ready',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS vault_security (
        id TEXT PRIMARY KEY,
        config_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _createV3Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspaces (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        profile TEXT NOT NULL DEFAULT 'general',
        icon TEXT NOT NULL DEFAULT 'workspace',
        default_template_id TEXT NOT NULL DEFAULT 'meeting',
        default_language TEXT NOT NULL DEFAULT 'auto',
        is_default INTEGER NOT NULL DEFAULT 0,
        is_trashed INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS topics (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        workspace_id TEXT NOT NULL DEFAULT 'ws_default',
        description TEXT NOT NULL DEFAULT '',
        color_hex TEXT NOT NULL DEFAULT '#D97706',
        session_ids_json TEXT NOT NULL DEFAULT '[]',
        note_ids_json TEXT NOT NULL DEFAULT '[]',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS identity_profiles (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        organization TEXT NOT NULL DEFAULT '',
        bio TEXT NOT NULL DEFAULT '',
        is_default INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS custom_templates (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL DEFAULT 'session',
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        sections_json TEXT NOT NULL DEFAULT '[]',
        body_template TEXT NOT NULL DEFAULT '',
        prompt_hint TEXT NOT NULL DEFAULT '',
        is_pinned INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_ai_commands (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        instruction TEXT NOT NULL DEFAULT '',
        is_pinned INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS memory_categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color_hex TEXT NOT NULL DEFAULT '#6366F1',
        description TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS knowledge_relations (
        id TEXT PRIMARY KEY,
        source_type TEXT NOT NULL,
        source_id TEXT NOT NULL,
        source_label TEXT NOT NULL DEFAULT '',
        relation_type TEXT NOT NULL DEFAULT 'relates_to',
        target_type TEXT NOT NULL,
        target_id TEXT NOT NULL,
        target_label TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS transcript_revisions (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        label TEXT NOT NULL DEFAULT 'Snapshot',
        turns_json TEXT NOT NULL DEFAULT '[]',
        turn_count INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS saved_briefs (
        id TEXT PRIMARY KEY,
        preset_id TEXT NOT NULL DEFAULT 'daily-brief',
        title TEXT NOT NULL,
        scope TEXT NOT NULL DEFAULT 'daily',
        content TEXT NOT NULL DEFAULT '',
        workspace_id TEXT NOT NULL DEFAULT 'ws_default',
        project_id TEXT,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS custom_brief_presets (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        scope TEXT NOT NULL DEFAULT 'daily',
        prompt_template TEXT NOT NULL DEFAULT '',
        sections_json TEXT NOT NULL DEFAULT '[]',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_layouts (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        show_transcript INTEGER NOT NULL DEFAULT 1,
        show_timeline INTEGER NOT NULL DEFAULT 1,
        show_notes INTEGER NOT NULL DEFAULT 1,
        show_knowledge_cues INTEGER NOT NULL DEFAULT 1,
        compact_header INTEGER NOT NULL DEFAULT 0,
        is_built_in INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS export_destinations (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'localFolder',
        target_path_or_url TEXT NOT NULL DEFAULT '',
        auth_header TEXT NOT NULL DEFAULT '',
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS export_rules (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        destination_id TEXT NOT NULL,
        format TEXT NOT NULL DEFAULT 'markdown',
        anonymize INTEGER NOT NULL DEFAULT 0,
        auto_on_session_end INTEGER NOT NULL DEFAULT 1,
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS export_history (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL DEFAULT '',
        session_title TEXT NOT NULL DEFAULT '',
        destination_id TEXT NOT NULL,
        destination_name TEXT NOT NULL,
        format TEXT NOT NULL DEFAULT 'markdown',
        status TEXT NOT NULL DEFAULT 'succeeded',
        output_location TEXT NOT NULL DEFAULT '',
        detail TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS share_links (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL DEFAULT 'session',
        entity_id TEXT NOT NULL,
        title TEXT NOT NULL,
        format TEXT NOT NULL DEFAULT 'html',
        anonymized INTEGER NOT NULL DEFAULT 0,
        file_path TEXT NOT NULL DEFAULT '',
        revoked INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS notification_channels (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'desktop',
        endpoint_or_chat_id TEXT NOT NULL DEFAULT '',
        secret_token TEXT NOT NULL DEFAULT '',
        enabled INTEGER NOT NULL DEFAULT 1,
        notify_on_summary INTEGER NOT NULL DEFAULT 1,
        notify_on_brief INTEGER NOT NULL DEFAULT 1,
        notify_on_reminder INTEGER NOT NULL DEFAULT 1,
        last_status TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE kv_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE projects (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color_hex TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        workspace_id TEXT NOT NULL DEFAULT 'ws_default',
        is_pinned INTEGER NOT NULL DEFAULT 0,
        is_trashed INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE sessions (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        template_id TEXT NOT NULL,
        status TEXT NOT NULL,
        audio_mode TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        scheduled_for INTEGER,
        duration_seconds INTEGER NOT NULL DEFAULT 0,
        project_id TEXT,
        workspace_id TEXT NOT NULL DEFAULT 'ws_default',
        series_name TEXT NOT NULL DEFAULT '',
        is_pinned INTEGER NOT NULL DEFAULT 0,
        is_trashed INTEGER NOT NULL DEFAULT 0,
        private_ai_only INTEGER NOT NULL DEFAULT 1,
        memory_mode TEXT NOT NULL DEFAULT 'normal',
        topics_json TEXT NOT NULL DEFAULT '[]',
        speakers_json TEXT NOT NULL DEFAULT '[]',
        prep_notes TEXT NOT NULL DEFAULT '',
        live_notes TEXT NOT NULL DEFAULT '',
        summary_json TEXT,
        summary_length TEXT NOT NULL DEFAULT 'balanced',
        summary_language TEXT NOT NULL DEFAULT 'auto',
        attached_note_ids_json TEXT NOT NULL DEFAULT '[]',
        attached_memory_ids_json TEXT NOT NULL DEFAULT '[]',
        timeline_json TEXT NOT NULL DEFAULT '[]',
        audio_file_path TEXT,
        waveform_json TEXT NOT NULL DEFAULT '[]',
        agenda_json TEXT NOT NULL DEFAULT '[]',
        markers_json TEXT NOT NULL DEFAULT '[]',
        calendar_event_id TEXT,
        series_id TEXT,
        language TEXT NOT NULL DEFAULT 'auto',
        translation_target TEXT NOT NULL DEFAULT '',
        enhancement_json TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE transcript_turns (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        speaker_id TEXT NOT NULL,
        speaker_name TEXT NOT NULL,
        start_seconds INTEGER NOT NULL,
        end_seconds INTEGER NOT NULL,
        text TEXT NOT NULL,
        is_bookmarked INTEGER NOT NULL DEFAULT 0,
        channel TEXT NOT NULL DEFAULT 'mic',
        translated_text TEXT NOT NULL DEFAULT '',
        is_edited INTEGER NOT NULL DEFAULT 0,
        is_excluded INTEGER NOT NULL DEFAULT 0,
        confidence REAL NOT NULL DEFAULT 1.0,
        FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_turns_session ON transcript_turns(session_id, start_seconds)',
    );

    await db.execute('''
      CREATE TABLE action_items (
        id TEXT PRIMARY KEY,
        session_id TEXT,
        project_id TEXT,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT '',
        answer TEXT NOT NULL DEFAULT '',
        owner TEXT NOT NULL DEFAULT '',
        due_date INTEGER,
        source_quote TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL,
        from_summary INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        priority TEXT NOT NULL DEFAULT 'medium',
        board_column TEXT NOT NULL DEFAULT 'todo',
        label_ids_json TEXT NOT NULL DEFAULT '[]',
        assignee_contact_id TEXT,
        carried_over_from_session_id TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE notes (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        content TEXT NOT NULL DEFAULT '',
        project_id TEXT,
        template_name TEXT NOT NULL DEFAULT 'Note',
        is_pinned INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        is_trashed INTEGER NOT NULL DEFAULT 0,
        voice_memo_path TEXT,
        voice_memo_duration INTEGER NOT NULL DEFAULT 0,
        tags_json TEXT NOT NULL DEFAULT '[]',
        attachments_json TEXT NOT NULL DEFAULT '[]'
      )
    ''');

    await db.execute('''
      CREATE TABLE documents (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        file_type TEXT NOT NULL DEFAULT 'md',
        content TEXT NOT NULL DEFAULT '',
        project_id TEXT,
        session_id TEXT,
        file_path TEXT,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE knowledge_cards (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        body TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL,
        keywords_json TEXT NOT NULL DEFAULT '[]',
        project_id TEXT,
        source_session_id TEXT,
        source_quote TEXT NOT NULL DEFAULT '',
        is_pinned INTEGER NOT NULL DEFAULT 0,
        lifecycle_status TEXT NOT NULL DEFAULT 'active',
        confidence REAL NOT NULL DEFAULT 0.85,
        scope TEXT NOT NULL DEFAULT 'workspace',
        custom_category_id TEXT,
        superseded_by_id TEXT,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE contacts (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT '',
        company TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        speaker_aliases_json TEXT NOT NULL DEFAULT '[]',
        tags_json TEXT NOT NULL DEFAULT '[]',
        is_archived INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE organizations (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        industry TEXT NOT NULL DEFAULT '',
        website TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE knowledge_suggestions (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        category TEXT NOT NULL,
        title TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT '',
        rationale TEXT NOT NULL DEFAULT '',
        source_title TEXT NOT NULL DEFAULT '',
        source_session_id TEXT,
        source_quote TEXT NOT NULL DEFAULT '',
        project_id TEXT,
        status TEXT NOT NULL,
        snoozed_until INTEGER,
        dedupe_key TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE chat_threads (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        attached_sessions_json TEXT NOT NULL DEFAULT '[]',
        attached_documents_json TEXT NOT NULL DEFAULT '[]',
        attached_notes_json TEXT NOT NULL DEFAULT '[]',
        include_all_knowledge INTEGER NOT NULL DEFAULT 1,
        grounding_mode TEXT NOT NULL DEFAULT 'workspace',
        is_pinned INTEGER NOT NULL DEFAULT 0,
        is_trashed INTEGER NOT NULL DEFAULT 0,
        workspace_id TEXT NOT NULL DEFAULT 'ws_default',
        model_override_provider_id TEXT,
        skill_id TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE chat_messages (
        id TEXT PRIMARY KEY,
        thread_id TEXT NOT NULL,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        citations_json TEXT NOT NULL DEFAULT '[]',
        proposals_json TEXT NOT NULL DEFAULT '[]',
        model_label TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        FOREIGN KEY (thread_id) REFERENCES chat_threads(id) ON DELETE CASCADE
      )
    ''');

    await _createV2Tables(db);
    await _createV3Tables(db);
    await _createV4Tables(db);
    await _createV5Tables(db);
    await _createV6Tables(db);
    await _addColumnIfMissing(db, 'calendar_events', 'occurrence_status', "TEXT NOT NULL DEFAULT 'scheduled'");
    await _addColumnIfMissing(db, 'calendar_events', 'snoozed_until', 'INTEGER');

    // FTS5 full-text search virtual table across sessions, notes, docs, cards, dictations, events.
    await db.execute('''
      CREATE VIRTUAL TABLE search_index USING fts5(
        entity_type UNINDEXED,
        entity_id UNINDEXED,
        title,
        body
      )
    ''');

    await _createPerformanceIndexes(db);
  }

  static Future<void> _upgradeToV7(Database db) async {
    await _createPerformanceIndexes(db);
  }

  static Future<void> _upgradeToV8(Database db) async {
    await _addColumnIfMissing(
      db,
      'sessions',
      'memory_mode',
      "TEXT NOT NULL DEFAULT 'normal'",
    );
  }

  static Future<void> _createPerformanceIndexes(Database db) async {
    const statements = <String>[
      'CREATE INDEX IF NOT EXISTS idx_sessions_ws_trashed_created ON sessions(workspace_id, is_trashed, created_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_sessions_project ON sessions(project_id)',
      'CREATE INDEX IF NOT EXISTS idx_turns_session_start ON transcript_turns(session_id, start_seconds ASC)',
      'CREATE INDEX IF NOT EXISTS idx_action_items_session ON action_items(session_id, status)',
      'CREATE INDEX IF NOT EXISTS idx_action_items_board ON action_items(board_column, created_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_notes_trashed_updated ON notes(is_trashed, updated_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_notes_project ON notes(project_id)',
      'CREATE INDEX IF NOT EXISTS idx_knowledge_lifecycle_project ON knowledge_cards(lifecycle_status, project_id)',
      'CREATE INDEX IF NOT EXISTS idx_chat_messages_thread_created ON chat_messages(thread_id, created_at ASC)',
      'CREATE INDEX IF NOT EXISTS idx_calendar_events_starts ON calendar_events(starts_at ASC)',
      'CREATE INDEX IF NOT EXISTS idx_document_chunks_doc_idx ON document_chunks(document_id, chunk_index ASC)',
      'CREATE INDEX IF NOT EXISTS idx_transcript_revisions_session ON transcript_revisions(session_id, created_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_summary_variants_session_upd ON session_summary_variants(session_id, updated_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_session_keywords_session_score ON session_keywords(session_id, score DESC)',
      'CREATE INDEX IF NOT EXISTS idx_meeting_preps_event ON meeting_preps(calendar_event_id, updated_at DESC)',
    ];
    for (final sql in statements) {
      await db.execute(sql);
    }
  }

  Future<void> close() async {
    try {
      await _db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {
      // Best-effort WAL checkpoint before closing so Windows releases -wal/-shm handles cleanly.
    }
    await _db.close();
  }

  /// Runs SQLite `PRAGMA quick_check` to verify structural database integrity.
  Future<bool> runIntegrityCheck() async {
    try {
      final rows = await _db.rawQuery('PRAGMA quick_check');
      return rows.isNotEmpty &&
          rows.every((r) => (r.values.first?.toString().toLowerCase() ?? '') == 'ok');
    } catch (_) {
      return false;
    }
  }

  /// Runs WAL checkpoint and query-planner optimization for long-lived databases.
  Future<void> optimizeDatabase() async {
    try {
      await _db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {}
    try {
      await _db.execute('PRAGMA optimize');
    } catch (_) {}
  }

  /// Rebuilds the entire FTS5 `search_index` from authoritative domain tables.
  Future<int> rebuildSearchIndex() async {
    final sessions = await listSessions();
    final turnsBySession = await listAllTurnsGrouped();
    final actionItems = await listActionItems();
    final notes = await listNotes();
    final documents = await listDocuments();
    final cards = await listKnowledgeCards();
    final contacts = await listContacts();
    final orgs = await listOrganizations();
    final topics = await listTopics();
    final dictations = await listDictations();
    final preps = await listMeetingPreps();

    var indexed = 0;
    await _db.transaction((txn) async {
      await txn.delete('search_index');
      final batch = txn.batch();
      void addEntry(String type, String id, String title, String body) {
        batch.insert('search_index', {
          'entity_type': type,
          'entity_id': id,
          'title': title,
          'body': body,
        });
        indexed++;
      }

      for (final s in sessions) {
        final turns = turnsBySession[s.id] ?? const <TranscriptTurn>[];
        final bodyParts = [
          s.topics.join(' '),
          s.prepNotes,
          s.liveNotes,
          s.summary?.overview ?? '',
          ...?s.summary?.takeaways,
          ...turns.map((t) => '${t.speakerName}: ${t.text}'),
        ];
        addEntry(
          'session',
          s.id,
          s.title,
          bodyParts.where((p) => p.isNotEmpty).join('\n'),
        );
      }
      for (final item in actionItems) {
        addEntry(
          'action_item',
          item.id,
          item.title,
          '${item.detail} ${item.answer} ${item.owner} ${item.sourceQuote}',
        );
      }
      for (final n in notes) {
        addEntry('note', n.id, n.title, n.content);
      }
      for (final d in documents) {
        addEntry('document', d.id, d.title, d.content);
      }
      for (final c in cards) {
        addEntry(
          'knowledge_card',
          c.id,
          c.title,
          '${c.body}\n${c.keywords.join(" ")}\n${c.sourceQuote}',
        );
      }
      for (final ct in contacts) {
        addEntry(
          'contact',
          ct.id,
          ct.name,
          '${ct.role} ${ct.company} ${ct.email} ${ct.notes}',
        );
      }
      for (final org in orgs) {
        addEntry(
          'organization',
          org.id,
          org.name,
          '${org.industry} ${org.website} ${org.notes}',
        );
      }
      for (final t in topics) {
        addEntry('topic', t.id, t.name, t.description);
      }
      for (final d in dictations) {
        addEntry('dictation', d.id, d.targetApp, d.displayText);
      }
      for (final prep in preps) {
        addEntry(
          'meeting_prep',
          prep.id,
          prep.title,
          '${prep.summaryMarkdown} ${prep.talkingPoints.join(' ')}',
        );
      }
      await batch.commit(noResult: true);
    });
    return indexed;
  }

  // ---- Settings & Providers ----

  Future<WorkspaceSettings> loadSettings() async {
    final rows = await _db.query(
      'kv_settings',
      where: 'key = ?',
      whereArgs: ['workspace_settings'],
    );
    if (rows.isEmpty) return const WorkspaceSettings();
    try {
      final raw = rows.first['value'] as String?;
      if (raw == null || raw.isEmpty) return const WorkspaceSettings();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return WorkspaceSettings.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const WorkspaceSettings();
  }

  Future<void> saveSettings(WorkspaceSettings settings) async {
    await _db.insert(
      'kv_settings',
      {
        'key': 'workspace_settings',
        'value': jsonEncode(settings.toJson()),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<AiProviderProfile>> loadProviders() async {
    final rows = await _db.query(
      'kv_settings',
      where: 'key = ?',
      whereArgs: ['ai_providers'],
    );
    if (rows.isEmpty) return List<AiProviderProfile>.from(AppCatalogs.defaultProviders);
    try {
      final raw = rows.first['value'] as String?;
      if (raw == null || raw.isEmpty) {
        return List<AiProviderProfile>.from(AppCatalogs.defaultProviders);
      }
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final parsed = decoded
            .whereType<Map>()
            .map((e) => AiProviderProfile.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        if (parsed.isNotEmpty) return parsed;
      }
    } catch (_) {}
    return List<AiProviderProfile>.from(AppCatalogs.defaultProviders);
  }

  Future<void> saveProviders(List<AiProviderProfile> providers) async {
    await _db.insert(
      'kv_settings',
      {
        'key': 'ai_providers',
        'value': jsonEncode(providers.map((p) => p.toJson()).toList()),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---- Search Index ----

  Future<void> upsertSearchEntry({
    required String entityType,
    required String entityId,
    required String title,
    required String body,
  }) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'search_index',
        where: 'entity_type = ? AND entity_id = ?',
        whereArgs: [entityType, entityId],
      );
      await txn.insert('search_index', {
        'entity_type': entityType,
        'entity_id': entityId,
        'title': title,
        'body': body,
      });
    });
  }

  Future<void> deleteSearchEntry(String entityType, String entityId) async {
    await _db.delete(
      'search_index',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [entityType, entityId],
    );
  }

  Future<List<SearchHit>> searchWorkspace(
    String rawQuery, {
    int limit = 25,
    Set<String>? entityTypes,
  }) async {
    final cleaned = rawQuery.trim();
    if (cleaned.isEmpty) return const [];
    final safeLimit = limit.clamp(1, 200);
    final allowedTypes = (entityTypes == null || entityTypes.isEmpty)
        ? null
        : entityTypes;

    final hasNonAscii = RegExp(r'[^\x00-\x7F]').hasMatch(cleaned);
    final hits = <SearchHit>[];
    final seen = <String>{};

    // 1. ASCII / Latin FTS5 BM25 path for fast prefix search.
    if (!hasNonAscii) {
      final tokens = cleaned
          .split(RegExp(r'\s+'))
          .map((t) => t.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), ''))
          .where((t) => t.isNotEmpty)
          .map((t) => '"$t"*')
          .toList();
      if (tokens.isNotEmpty) {
        final ftsQuery = tokens.join(' AND ');
        final typeClause = allowedTypes != null
            ? ' AND entity_type IN (${List.filled(allowedTypes.length, '?').join(',')})'
            : '';
        try {
          final rows = await _db.rawQuery(
            '''
            SELECT entity_type, entity_id, title,
                   snippet(search_index, 3, '[', ']', '...', 18) AS snippet
            FROM search_index
            WHERE search_index MATCH ?$typeClause
            ORDER BY bm25(search_index)
            LIMIT ?
            ''',
            [ftsQuery, ...?allowedTypes, safeLimit],
          );
          for (final r in rows) {
            final entityType = (r['entity_type'] as String?) ?? '';
            final entityId = (r['entity_id'] as String?) ?? '';
            final key = '$entityType::$entityId';
            if (seen.add(key)) {
              hits.add(
                SearchHit(
                  entityType: entityType,
                  entityId: entityId,
                  title: (r['title'] as String?) ?? '',
                  snippet: (r['snippet'] as String?) ?? '',
                ),
              );
            }
          }
          if (hits.isNotEmpty) return hits;
        } catch (_) {
          // Fall through to escaped LIKE substring search on FTS syntax errors.
        }
      }
    }

    // 2. CJK / Unicode / fallback substring search (FTS5 unicode61 does not
    // segment Chinese characters without spaces or match mid-token substrings).
    final terms = cleaned
        .split(RegExp(r'\s+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (terms.isEmpty) return const [];

    String escapeLike(String s) => s
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');

    final whereClauses = <String>[];
    final args = <Object?>[];
    if (allowedTypes != null) {
      whereClauses.add(
        'entity_type IN (${List.filled(allowedTypes.length, '?').join(',')})',
      );
      args.addAll(allowedTypes);
    }
    for (final term in terms) {
      final escaped = '%${escapeLike(term)}%';
      whereClauses.add("(title LIKE ? ESCAPE '\\' OR body LIKE ? ESCAPE '\\')");
      args.add(escaped);
      args.add(escaped);
    }
    args.add(safeLimit);

    final rows = await _db.rawQuery(
      '''
      SELECT entity_type, entity_id, title, body
      FROM search_index
      WHERE ${whereClauses.join(' AND ')}
      LIMIT ?
      ''',
      args,
    );
    for (final r in rows) {
      final entityType = (r['entity_type'] as String?) ?? '';
      final entityId = (r['entity_id'] as String?) ?? '';
      final title = (r['title'] as String?) ?? '';
      final body = (r['body'] as String?) ?? '';
      final key = '$entityType::$entityId';
      if (seen.add(key)) {
        hits.add(
          SearchHit(
            entityType: entityType,
            entityId: entityId,
            title: title,
            snippet: _buildUnicodeSnippet(
              body.isNotEmpty ? body : title,
              terms.first,
            ),
          ),
        );
      }
    }
    return hits;
  }

  String _buildUnicodeSnippet(String source, String term) {
    final compact = source.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.isEmpty) return '';
    final idx = compact.toLowerCase().indexOf(term.toLowerCase());
    if (idx < 0) {
      return compact.length <= 90 ? compact : '${compact.substring(0, 90)}...';
    }
    final start = idx - 24 < 0 ? 0 : idx - 24;
    final end = idx + term.length + 36 > compact.length
        ? compact.length
        : idx + term.length + 36;
    final prefix = start > 0 ? '...' : '';
    final suffix = end < compact.length ? '...' : '';
    final matched = compact.substring(idx, idx + term.length);
    final before = compact.substring(start, idx);
    final after = compact.substring(idx + term.length, end);
    return '$prefix$before[$matched]$after$suffix';
  }

  // ---- Projects ----

  Future<List<Project>> listProjects() async {
    final rows = await _db.query('projects', orderBy: 'created_at ASC');
    return rows.map(Project.fromMap).toList();
  }

  Future<void> upsertProject(Project project) async {
    await _db.insert(
      'projects',
      project.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteProject(String id) async {
    await _db.delete('projects', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Sessions & Turns ----

  Future<List<SessionRecord>> listSessions() async {
    final rows = await _db.query('sessions', orderBy: 'created_at DESC');
    return rows.map(SessionRecord.fromMap).toList();
  }

  /// Updates an existing row in place instead of `INSERT OR REPLACE`, so parent
  /// tables with `ON DELETE CASCADE` children (sessions -> transcript_turns,
  /// chat_threads -> chat_messages) never wipe child rows on update.
  Future<void> _upsertById(String table, Map<String, Object?> values) async {
    final id = values['id'];
    final updated = await _db.update(
      table,
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) {
      await _db.insert(table, values);
    }
  }

  Future<void> upsertSession(SessionRecord session) async {
    await _upsertById('sessions', session.toMap());
    final turns = await listTurns(session.id);
    final bodyParts = [
      session.topics.join(' '),
      session.prepNotes,
      session.liveNotes,
      session.summary?.overview ?? '',
      ...?session.summary?.takeaways,
      ...turns.map((t) => '${t.speakerName}: ${t.text}'),
    ];
    await upsertSearchEntry(
      entityType: 'session',
      entityId: session.id,
      title: session.title,
      body: bodyParts.where((s) => s.isNotEmpty).join('\n'),
    );
  }

  Future<void> deleteSession(String sessionId) async {
    await _db.transaction((txn) async {
      await txn.delete('sessions', where: 'id = ?', whereArgs: [sessionId]);
      await txn.delete(
        'session_summary_variants',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'session_keywords',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'transcript_revisions',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'recoverable_sessions',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'search_index',
        where: 'entity_type = ? AND entity_id = ?',
        whereArgs: ['session', sessionId],
      );
    });
  }

  Future<List<TranscriptTurn>> listTurns(String sessionId) async {
    final rows = await _db.query(
      'transcript_turns',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'start_seconds ASC, rowid ASC',
    );
    return rows.map(TranscriptTurn.fromMap).toList();
  }

  Future<Map<String, List<TranscriptTurn>>> listAllTurnsGrouped() async {
    final rows = await _db.query(
      'transcript_turns',
      orderBy: 'start_seconds ASC, rowid ASC',
    );
    final grouped = <String, List<TranscriptTurn>>{};
    for (final row in rows) {
      final turn = TranscriptTurn.fromMap(row);
      grouped.putIfAbsent(turn.sessionId, () => []).add(turn);
    }
    return grouped;
  }

  Future<void> upsertTurn(TranscriptTurn turn) async {
    await _db.insert(
      'transcript_turns',
      turn.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> batchUpsertTurns(List<TranscriptTurn> turns) async {
    if (turns.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final turn in turns) {
        batch.insert(
          'transcript_turns',
          turn.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> deleteTurn(String turnId) async {
    await _db.delete('transcript_turns', where: 'id = ?', whereArgs: [turnId]);
  }

  Future<void> replaceSessionTurns(
    String sessionId,
    List<TranscriptTurn> turns,
  ) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'transcript_turns',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      final batch = txn.batch();
      for (final turn in turns) {
        batch.insert(
          'transcript_turns',
          turn.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  // ---- Action Items ----

  Future<List<ActionItem>> listActionItems() async {
    final rows = await _db.query('action_items', orderBy: 'created_at DESC');
    return rows.map(ActionItem.fromMap).toList();
  }

  Future<void> upsertActionItem(ActionItem item) async {
    await _db.insert(
      'action_items',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'action_item',
      entityId: item.id,
      title: item.title,
      body: '${item.detail} ${item.answer} ${item.owner} ${item.sourceQuote}',
    );
  }

  Future<void> deleteActionItem(String id) async {
    await _db.delete('action_items', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('action_item', id);
  }

  // ---- Notes ----

  Future<List<NoteRecord>> listNotes() async {
    final rows = await _db.query('notes', orderBy: 'updated_at DESC');
    return rows.map(NoteRecord.fromMap).toList();
  }

  Future<void> upsertNote(NoteRecord note) async {
    await _db.insert(
      'notes',
      note.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'note',
      entityId: note.id,
      title: note.title,
      body: note.content,
    );
  }

  Future<void> deleteNote(String id) async {
    await _db.delete('notes', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('note', id);
  }

  // ---- Documents ----

  Future<List<DocumentRecord>> listDocuments() async {
    final rows = await _db.query('documents', orderBy: 'created_at DESC');
    return rows.map(DocumentRecord.fromMap).toList();
  }

  Future<void> upsertDocument(DocumentRecord doc) async {
    await _db.insert(
      'documents',
      doc.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'document',
      entityId: doc.id,
      title: doc.title,
      body: doc.content,
    );
  }

  Future<void> deleteDocument(String id) async {
    await _db.transaction((txn) async {
      await txn.delete('documents', where: 'id = ?', whereArgs: [id]);
      await txn.delete(
        'document_chunks',
        where: 'document_id = ?',
        whereArgs: [id],
      );
      await txn.delete(
        'search_index',
        where: 'entity_type = ? AND entity_id = ?',
        whereArgs: ['document', id],
      );
    });
  }

  // ---- Knowledge Cards, Contacts, Organizations, Suggestions ----

  Future<List<KnowledgeCard>> listKnowledgeCards() async {
    final rows = await _db.query('knowledge_cards', orderBy: 'created_at DESC');
    return rows.map(KnowledgeCard.fromMap).toList();
  }

  Future<void> upsertKnowledgeCard(KnowledgeCard card) async {
    await _db.insert(
      'knowledge_cards',
      card.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'knowledge_card',
      entityId: card.id,
      title: card.title,
      body: '${card.body}\n${card.keywords.join(" ")}\n${card.sourceQuote}',
    );
  }

  Future<void> deleteKnowledgeCard(String id) async {
    await _db.delete('knowledge_cards', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('knowledge_card', id);
  }

  Future<List<ContactRecord>> listContacts() async {
    final rows = await _db.query('contacts', orderBy: 'name ASC');
    return rows.map(ContactRecord.fromMap).toList();
  }

  Future<void> upsertContact(ContactRecord contact) async {
    await _db.insert(
      'contacts',
      contact.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'contact',
      entityId: contact.id,
      title: contact.name,
      body: '${contact.role} ${contact.company} ${contact.email} ${contact.notes}',
    );
  }

  Future<void> deleteContact(String id) async {
    await _db.delete('contacts', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('contact', id);
  }

  Future<List<OrganizationRecord>> listOrganizations() async {
    final rows = await _db.query('organizations', orderBy: 'name ASC');
    return rows.map(OrganizationRecord.fromMap).toList();
  }

  Future<void> upsertOrganization(OrganizationRecord org) async {
    await _db.insert(
      'organizations',
      org.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'organization',
      entityId: org.id,
      title: org.name,
      body: '${org.industry} ${org.website} ${org.notes}',
    );
  }

  Future<void> deleteOrganization(String id) async {
    await _db.delete('organizations', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('organization', id);
  }

  Future<List<KnowledgeSuggestion>> listSuggestions() async {
    final rows = await _db.query(
      'knowledge_suggestions',
      orderBy: 'created_at DESC',
    );
    return rows.map(KnowledgeSuggestion.fromMap).toList();
  }

  Future<void> upsertSuggestion(KnowledgeSuggestion suggestion) async {
    await _db.insert(
      'knowledge_suggestions',
      suggestion.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---- Chat Threads & Messages ----

  Future<List<ChatThread>> listChatThreads() async {
    final rows = await _db.query('chat_threads', orderBy: 'updated_at DESC');
    return rows.map(ChatThread.fromMap).toList();
  }

  Future<void> upsertChatThread(ChatThread thread) async {
    await _upsertById('chat_threads', thread.toMap());
  }

  Future<void> deleteChatThread(String id) async {
    await _db.delete('chat_threads', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ChatMessage>> listChatMessages(String threadId) async {
    final rows = await _db.query(
      'chat_messages',
      where: 'thread_id = ?',
      whereArgs: [threadId],
      orderBy: 'created_at ASC, rowid ASC',
    );
    return rows.map(ChatMessage.fromMap).toList();
  }

  Future<List<ChatMessage>> listAllChatMessages() async {
    final rows = await _db.query(
      'chat_messages',
      orderBy: 'created_at ASC, rowid ASC',
    );
    return rows.map(ChatMessage.fromMap).toList();
  }

  Future<void> upsertChatMessage(ChatMessage msg) async {
    await _db.insert(
      'chat_messages',
      msg.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---- Task Labels ----

  Future<List<TaskLabel>> listTaskLabels() async {
    final rows = await _db.query('task_labels', orderBy: 'created_at ASC');
    return rows.map(TaskLabel.fromMap).toList();
  }

  Future<void> upsertTaskLabel(TaskLabel label) async {
    await _db.insert(
      'task_labels',
      label.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTaskLabel(String id) async {
    await _db.delete('task_labels', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Dictation Entries ----

  Future<List<DictationEntry>> listDictations() async {
    final rows = await _db.query('dictation_entries', orderBy: 'created_at DESC');
    return rows.map(DictationEntry.fromMap).toList();
  }

  Future<void> upsertDictation(DictationEntry entry) async {
    await _db.insert(
      'dictation_entries',
      entry.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final preview = entry.polishedText.isNotEmpty
        ? entry.polishedText
        : entry.rawText;
    final title = preview.length > 64 ? '${preview.substring(0, 64)}…' : preview;
    await upsertSearchEntry(
      entityType: 'dictation',
      entityId: entry.id,
      title: title.isEmpty ? 'Dictation' : title,
      body: '${entry.rawText}\n${entry.polishedText}',
    );
  }

  Future<void> deleteDictation(String id) async {
    await _db.delete('dictation_entries', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('dictation', id);
  }

  // ---- Calendar Series & Events ----

  Future<List<CalendarSeries>> listCalendarSeries() async {
    final rows = await _db.query('calendar_series', orderBy: 'name ASC');
    return rows.map(CalendarSeries.fromMap).toList();
  }

  Future<void> upsertCalendarSeries(CalendarSeries series) async {
    await _db.insert(
      'calendar_series',
      series.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCalendarSeries(String id) async {
    await _db.delete('calendar_series', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<CalendarEventRecord>> listCalendarEvents() async {
    final rows = await _db.query('calendar_events', orderBy: 'starts_at ASC');
    return rows.map(CalendarEventRecord.fromMap).toList();
  }

  Future<void> upsertCalendarEvent(CalendarEventRecord event) async {
    await _db.insert(
      'calendar_events',
      event.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'calendar_event',
      entityId: event.id,
      title: event.title,
      body: '${event.location} ${event.notes} ${event.prepBrief} ${event.attendees.join(" ")}',
    );
  }

  Future<void> deleteCalendarEvent(String id) async {
    await _db.delete('calendar_events', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('calendar_event', id);
  }

  // ---- Skills & Workflows ----

  Future<List<SkillDefinition>> listSkills() async {
    final rows = await _db.query('skills', orderBy: 'is_built_in DESC, name ASC');
    return rows.map(SkillDefinition.fromMap).toList();
  }

  Future<void> upsertSkill(SkillDefinition skill) async {
    await _db.insert(
      'skills',
      skill.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSkill(String id) async {
    await _db.delete('skills', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<WorkflowRule>> listWorkflows() async {
    final rows = await _db.query('workflows', orderBy: 'created_at ASC');
    return rows.map(WorkflowRule.fromMap).toList();
  }

  Future<void> upsertWorkflow(WorkflowRule rule) async {
    await _db.insert(
      'workflows',
      rule.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteWorkflow(String id) async {
    await _db.delete('workflows', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Workspaces ----

  Future<List<WorkspaceRecord>> listWorkspaces() async {
    final rows = await _db.query('workspaces', orderBy: 'created_at ASC');
    return rows.map(WorkspaceRecord.fromMap).toList();
  }

  Future<void> upsertWorkspace(WorkspaceRecord ws) async {
    await _db.insert(
      'workspaces',
      ws.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteWorkspace(String id) async {
    await _db.delete('workspaces', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Topics ----

  Future<List<TopicRecord>> listTopics() async {
    final rows = await _db.query('topics', orderBy: 'name ASC');
    return rows.map(TopicRecord.fromMap).toList();
  }

  Future<void> upsertTopic(TopicRecord topic) async {
    await _db.insert(
      'topics',
      topic.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'topic',
      entityId: topic.id,
      title: topic.name,
      body: topic.description,
    );
  }

  Future<void> deleteTopic(String id) async {
    await _db.delete('topics', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('topic', id);
  }

  // ---- Identity Profiles ----

  Future<List<IdentityProfile>> listIdentityProfiles() async {
    final rows = await _db.query('identity_profiles', orderBy: 'is_default DESC, created_at ASC');
    return rows.map(IdentityProfile.fromMap).toList();
  }

  Future<void> upsertIdentityProfile(IdentityProfile profile) async {
    await _db.insert(
      'identity_profiles',
      profile.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteIdentityProfile(String id) async {
    await _db.delete('identity_profiles', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Custom Templates ----

  Future<List<CustomTemplate>> listCustomTemplates() async {
    final rows = await _db.query('custom_templates', orderBy: 'is_pinned DESC, created_at DESC');
    return rows.map(CustomTemplate.fromMap).toList();
  }

  Future<void> upsertCustomTemplate(CustomTemplate template) async {
    await _db.insert(
      'custom_templates',
      template.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCustomTemplate(String id) async {
    await _db.delete('custom_templates', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Note AI Commands ----

  Future<List<NoteAiCommand>> listNoteAiCommands() async {
    final rows = await _db.query('note_ai_commands', orderBy: 'is_pinned DESC, name ASC');
    return rows.map(NoteAiCommand.fromMap).toList();
  }

  Future<void> upsertNoteAiCommand(NoteAiCommand cmd) async {
    await _db.insert(
      'note_ai_commands',
      cmd.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteNoteAiCommand(String id) async {
    await _db.delete('note_ai_commands', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Memory Categories ----

  Future<List<MemoryCategoryRecord>> listMemoryCategories() async {
    final rows = await _db.query('memory_categories', orderBy: 'name ASC');
    return rows.map(MemoryCategoryRecord.fromMap).toList();
  }

  Future<void> upsertMemoryCategory(MemoryCategoryRecord category) async {
    await _db.insert(
      'memory_categories',
      category.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteMemoryCategory(String id) async {
    await _db.delete('memory_categories', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Knowledge Relations ----

  Future<List<KnowledgeRelation>> listKnowledgeRelations() async {
    final rows = await _db.query('knowledge_relations', orderBy: 'created_at DESC');
    return rows.map(KnowledgeRelation.fromMap).toList();
  }

  Future<void> upsertKnowledgeRelation(KnowledgeRelation relation) async {
    await _db.insert(
      'knowledge_relations',
      relation.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteKnowledgeRelation(String id) async {
    await _db.delete('knowledge_relations', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Transcript Revisions ----

  Future<List<TranscriptRevision>> listTranscriptRevisions([String? sessionId]) async {
    final rows = sessionId == null
        ? await _db.query('transcript_revisions', orderBy: 'created_at DESC')
        : await _db.query(
            'transcript_revisions',
            where: 'session_id = ?',
            whereArgs: [sessionId],
            orderBy: 'created_at DESC',
          );
    return rows.map(TranscriptRevision.fromMap).toList();
  }

  Future<void> upsertTranscriptRevision(TranscriptRevision revision) async {
    await _db.insert(
      'transcript_revisions',
      revision.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTranscriptRevision(String id) async {
    await _db.delete('transcript_revisions', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Saved Briefs & Brief Presets ----

  Future<List<SavedBrief>> listSavedBriefs() async {
    final rows = await _db.query('saved_briefs', orderBy: 'created_at DESC');
    return rows.map(SavedBrief.fromMap).toList();
  }

  Future<void> upsertSavedBrief(SavedBrief brief) async {
    await _db.insert(
      'saved_briefs',
      brief.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSavedBrief(String id) async {
    await _db.delete('saved_briefs', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<CustomBriefPreset>> listCustomBriefPresets() async {
    final rows = await _db.query('custom_brief_presets', orderBy: 'name ASC');
    return rows.map(CustomBriefPreset.fromMap).toList();
  }

  Future<void> upsertCustomBriefPreset(CustomBriefPreset preset) async {
    await _db.insert(
      'custom_brief_presets',
      preset.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCustomBriefPreset(String id) async {
    await _db.delete('custom_brief_presets', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Live Layouts ----

  Future<List<LiveLayoutPreset>> listLiveLayouts() async {
    final rows = await _db.query('live_layouts', orderBy: 'is_built_in DESC, name ASC');
    return rows.map(LiveLayoutPreset.fromMap).toList();
  }

  Future<void> upsertLiveLayout(LiveLayoutPreset layout) async {
    await _db.insert(
      'live_layouts',
      layout.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteLiveLayout(String id) async {
    await _db.delete('live_layouts', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Export Destinations, Rules, History & Share Links ----

  Future<List<ExportDestination>> listExportDestinations() async {
    final rows = await _db.query('export_destinations', orderBy: 'created_at ASC');
    return rows.map(ExportDestination.fromMap).toList();
  }

  Future<void> upsertExportDestination(ExportDestination destination) async {
    await _db.insert(
      'export_destinations',
      destination.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteExportDestination(String id) async {
    await _db.delete('export_destinations', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ExportRule>> listExportRules() async {
    final rows = await _db.query('export_rules', orderBy: 'created_at ASC');
    return rows.map(ExportRule.fromMap).toList();
  }

  Future<void> upsertExportRule(ExportRule rule) async {
    await _db.insert(
      'export_rules',
      rule.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteExportRule(String id) async {
    await _db.delete('export_rules', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ExportHistoryEntry>> listExportHistory() async {
    final rows = await _db.query('export_history', orderBy: 'created_at DESC');
    return rows.map(ExportHistoryEntry.fromMap).toList();
  }

  Future<void> upsertExportHistory(ExportHistoryEntry entry) async {
    await _db.insert(
      'export_history',
      entry.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> clearExportHistory() async {
    await _db.delete('export_history');
  }

  Future<List<ShareLinkRecord>> listShareLinks() async {
    final rows = await _db.query('share_links', orderBy: 'created_at DESC');
    return rows.map(ShareLinkRecord.fromMap).toList();
  }

  Future<void> upsertShareLink(ShareLinkRecord link) async {
    await _db.insert(
      'share_links',
      link.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteShareLink(String id) async {
    await _db.delete('share_links', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Notification Channels ----

  Future<List<NotificationChannel>> listNotificationChannels() async {
    final rows = await _db.query('notification_channels', orderBy: 'created_at ASC');
    return rows.map(NotificationChannel.fromMap).toList();
  }

  Future<void> upsertNotificationChannel(NotificationChannel channel) async {
    await _db.insert(
      'notification_channels',
      channel.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteNotificationChannel(String id) async {
    await _db.delete('notification_channels', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Workspace Backup & Restore ----

  Future<Map<String, dynamic>> exportWorkspaceJson() async {
    final settings = await loadSettings();
    final providers = await loadProviders();
    final workspaces = await listWorkspaces();
    final topics = await listTopics();
    final identityProfiles = await listIdentityProfiles();
    final customTemplates = await listCustomTemplates();
    final noteAiCommands = await listNoteAiCommands();
    final memoryCategories = await listMemoryCategories();
    final knowledgeRelations = await listKnowledgeRelations();
    final transcriptRevisions = await listTranscriptRevisions();
    final savedBriefs = await listSavedBriefs();
    final customBriefPresets = await listCustomBriefPresets();
    final liveLayouts = await listLiveLayouts();
    final exportDestinations = await listExportDestinations();
    final exportRules = await listExportRules();
    final exportHistory = await listExportHistory();
    final shareLinks = await listShareLinks();
    final notificationChannels = await listNotificationChannels();
    final projects = await listProjects();
    final sessions = await listSessions();
    final turnsBySession = await listAllTurnsGrouped();
    final allTurns = turnsBySession.values.expand((e) => e).toList();
    final actionItems = await listActionItems();
    final notes = await listNotes();
    final documents = await listDocuments();
    final knowledgeCards = await listKnowledgeCards();
    final contacts = await listContacts();
    final organizations = await listOrganizations();
    final suggestions = await listSuggestions();
    final threads = await listChatThreads();
    final messages = await listAllChatMessages();
    final labels = await listTaskLabels();
    final dictations = await listDictations();
    final calendarSeries = await listCalendarSeries();
    final events = await listCalendarEvents();
    final skills = await listSkills();
    final workflows = await listWorkflows();
    final summaryVariants = await listSessionSummaryVariants();
    final sessionKeywords = await listSessionKeywords();
    final meetingPreps = await listMeetingPreps();
    final documentChunks = await listDocumentChunks();
    final calendarAccounts = await listCalendarAccounts();
    final externalConnectors = await listExternalConnectors();
    final vaultSecurity = await loadVaultSecurity();
    final syncPeerConfig = await loadSyncPeerConfig();

    return {
      'schema_version': 7,
      'exported_at': DateTime.now().toIso8601String(),
      'app': 'VoxBar',
      'settings': settings.toJson(),
      'providers': providers.map((e) => e.toJson()).toList(),
      'workspaces': workspaces.map((e) => e.toMap()).toList(),
      'topics': topics.map((e) => e.toMap()).toList(),
      'identity_profiles': identityProfiles.map((e) => e.toMap()).toList(),
      'custom_templates': customTemplates.map((e) => e.toMap()).toList(),
      'note_ai_commands': noteAiCommands.map((e) => e.toMap()).toList(),
      'memory_categories': memoryCategories.map((e) => e.toMap()).toList(),
      'knowledge_relations': knowledgeRelations.map((e) => e.toMap()).toList(),
      'transcript_revisions': transcriptRevisions.map((e) => e.toMap()).toList(),
      'saved_briefs': savedBriefs.map((e) => e.toMap()).toList(),
      'custom_brief_presets': customBriefPresets.map((e) => e.toMap()).toList(),
      'live_layouts': liveLayouts.map((e) => e.toMap()).toList(),
      'export_destinations': exportDestinations.map((e) => e.toMap()).toList(),
      'export_rules': exportRules.map((e) => e.toMap()).toList(),
      'export_history': exportHistory.map((e) => e.toMap()).toList(),
      'share_links': shareLinks.map((e) => e.toMap()).toList(),
      'notification_channels': notificationChannels.map((e) => e.toMap()).toList(),
      'projects': projects.map((e) => e.toMap()).toList(),
      'sessions': sessions.map((e) => e.toMap()).toList(),
      'transcript_turns': allTurns.map((e) => e.toMap()).toList(),
      'action_items': actionItems.map((e) => e.toMap()).toList(),
      'notes': notes.map((e) => e.toMap()).toList(),
      'documents': documents.map((e) => e.toMap()).toList(),
      'knowledge_cards': knowledgeCards.map((e) => e.toMap()).toList(),
      'contacts': contacts.map((e) => e.toMap()).toList(),
      'organizations': organizations.map((e) => e.toMap()).toList(),
      'knowledge_suggestions': suggestions.map((e) => e.toMap()).toList(),
      'chat_threads': threads.map((e) => e.toMap()).toList(),
      'chat_messages': messages.map((e) => e.toMap()).toList(),
      'task_labels': labels.map((e) => e.toMap()).toList(),
      'dictation_entries': dictations.map((e) => e.toMap()).toList(),
      'calendar_series': calendarSeries.map((e) => e.toMap()).toList(),
      'calendar_events': events.map((e) => e.toMap()).toList(),
      'skills': skills.map((e) => e.toMap()).toList(),
      'workflows': workflows.map((e) => e.toMap()).toList(),
      'session_summary_variants':
          summaryVariants.map((e) => e.toMap()).toList(),
      'session_keywords': sessionKeywords.map((e) => e.toMap()).toList(),
      'meeting_preps': meetingPreps.map((e) => e.toMap()).toList(),
      'document_chunks': documentChunks.map((e) => e.toMap()).toList(),
      'calendar_accounts': calendarAccounts.map((e) => e.toMap()).toList(),
      'external_connectors': externalConnectors.map((e) => e.toMap()).toList(),
      'vault_security': vaultSecurity.toJson(),
      'sync_peer_config': syncPeerConfig.toJson(),
    };
  }

  // ---- v5 Meeting Preps, Document Chunks, Calendar Accounts, Connectors, Vault ----

  Future<List<MeetingPrepRecord>> listMeetingPreps({String? eventId}) async {
    final rows = await _db.query(
      'meeting_preps',
      where: eventId != null ? 'calendar_event_id = ?' : null,
      whereArgs: eventId != null ? [eventId] : null,
      orderBy: 'updated_at DESC',
    );
    return rows.map(MeetingPrepRecord.fromMap).toList();
  }

  Future<void> upsertMeetingPrep(MeetingPrepRecord prep) async {
    await _db.insert(
      'meeting_preps',
      prep.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await upsertSearchEntry(
      entityType: 'meeting_prep',
      entityId: prep.id,
      title: prep.title,
      body: '${prep.summaryMarkdown} ${prep.talkingPoints.join(' ')}',
    );
  }

  Future<void> deleteMeetingPrep(String id) async {
    await _db.delete('meeting_preps', where: 'id = ?', whereArgs: [id]);
    await deleteSearchEntry('meeting_prep', id);
  }

  Future<List<DocumentChunkRecord>> listDocumentChunks({
    String? documentId,
  }) async {
    final rows = await _db.query(
      'document_chunks',
      where: documentId != null ? 'document_id = ?' : null,
      whereArgs: documentId != null ? [documentId] : null,
      orderBy: 'document_id ASC, chunk_index ASC',
    );
    return rows.map(DocumentChunkRecord.fromMap).toList();
  }

  Future<void> replaceDocumentChunks(
    String documentId,
    List<DocumentChunkRecord> chunks,
  ) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'document_chunks',
        where: 'document_id = ?',
        whereArgs: [documentId],
      );
      final batch = txn.batch();
      for (final chunk in chunks) {
        batch.insert(
          'document_chunks',
          chunk.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> upsertDocumentChunk(DocumentChunkRecord chunk) async {
    await _db.insert(
      'document_chunks',
      chunk.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<CalendarAccountRecord>> listCalendarAccounts() async {
    final rows = await _db.query(
      'calendar_accounts',
      orderBy: 'created_at ASC',
    );
    return rows.map(CalendarAccountRecord.fromMap).toList();
  }

  Future<void> upsertCalendarAccount(CalendarAccountRecord account) async {
    await _db.insert(
      'calendar_accounts',
      account.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCalendarAccount(String id) async {
    await _db.delete('calendar_accounts', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ExternalConnectorRecord>> listExternalConnectors() async {
    final rows = await _db.query(
      'external_connectors',
      orderBy: 'created_at ASC',
    );
    return rows.map(ExternalConnectorRecord.fromMap).toList();
  }

  Future<void> upsertExternalConnector(
    ExternalConnectorRecord connector,
  ) async {
    await _db.insert(
      'external_connectors',
      connector.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteExternalConnector(String id) async {
    await _db.delete('external_connectors', where: 'id = ?', whereArgs: [id]);
  }

  Future<VaultSecurityConfig> loadVaultSecurity() async {
    final rows = await _db.query(
      'vault_security',
      where: 'id = ?',
      whereArgs: ['default'],
    );
    if (rows.isEmpty) {
      return const VaultSecurityConfig();
    }
    try {
      final raw = rows.first['config_json'] as String? ?? '{}';
      return VaultSecurityConfig.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const VaultSecurityConfig();
    }
  }

  Future<void> saveVaultSecurity(VaultSecurityConfig config) async {
    await _db.insert(
      'vault_security',
      {
        'id': 'default',
        'config_json': jsonEncode(config.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---- v6 Crash Recovery Checkpoints & Sync Peer Config ----

  Future<List<RecoverableSessionCheckpoint>> listRecoverableSessions() async {
    final rows = await _db.query(
      'recoverable_sessions',
      orderBy: 'saved_at DESC',
    );
    return rows.map(RecoverableSessionCheckpoint.fromMap).toList();
  }

  Future<void> upsertRecoverableSession(
    RecoverableSessionCheckpoint checkpoint,
  ) async {
    await _db.insert(
      'recoverable_sessions',
      checkpoint.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteRecoverableSession(String sessionId) async {
    await _db.delete(
      'recoverable_sessions',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> clearRecoverableSessions() async {
    await _db.delete('recoverable_sessions');
  }

  Future<SyncPeerConfig> loadSyncPeerConfig() async {
    final rows = await _db.query(
      'kv_settings',
      where: 'key = ?',
      whereArgs: ['sync_peer_config'],
    );
    if (rows.isEmpty) {
      return const SyncPeerConfig();
    }
    try {
      final raw = rows.first['value'] as String? ?? '{}';
      return SyncPeerConfig.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const SyncPeerConfig();
    }
  }

  Future<void> saveSyncPeerConfig(SyncPeerConfig config) async {
    await _db.insert(
      'kv_settings',
      {
        'key': 'sync_peer_config',
        'value': jsonEncode(config.toJson()),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---- v4 Session Summary Variants & Session Keywords ----

  Future<List<SessionSummaryVariant>> listSessionSummaryVariants({
    String? sessionId,
  }) async {
    final rows = await _db.query(
      'session_summary_variants',
      where: sessionId != null ? 'session_id = ?' : null,
      whereArgs: sessionId != null ? [sessionId] : null,
      orderBy: 'updated_at DESC',
    );
    return rows.map(SessionSummaryVariant.fromMap).toList();
  }

  Future<void> upsertSessionSummaryVariant(
    SessionSummaryVariant variant,
  ) async {
    await _db.insert(
      'session_summary_variants',
      variant.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSessionSummaryVariant(String id) async {
    await _db.delete(
      'session_summary_variants',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<SessionKeyword>> listSessionKeywords({String? sessionId}) async {
    final rows = await _db.query(
      'session_keywords',
      where: sessionId != null ? 'session_id = ?' : null,
      whereArgs: sessionId != null ? [sessionId] : null,
      orderBy: 'score DESC, created_at ASC',
    );
    return rows.map(SessionKeyword.fromMap).toList();
  }

  Future<void> upsertSessionKeyword(SessionKeyword keyword) async {
    await _db.insert(
      'session_keywords',
      keyword.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSessionKeywordsForSession(String sessionId) async {
    await _db.delete(
      'session_keywords',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> importWorkspaceJson(Map<String, dynamic> backup) async {
    await _db.transaction((txn) async {
      Future<void> upsertByIdTxn(String table, Map<String, Object?> values) async {
        final id = values['id'];
        final updated = await txn.update(
          table,
          values,
          where: 'id = ?',
          whereArgs: [id],
        );
        if (updated == 0) {
          await txn.insert(table, values);
        }
      }

      Future<void> replaceRows(
        String table,
        List<dynamic>? rawList,
        Map<String, Object?> Function(Map<String, Object?>) mapper,
      ) async {
        if (rawList == null || rawList.isEmpty) return;
        final batch = txn.batch();
        for (final item in rawList) {
          if (item is! Map) continue;
          batch.insert(
            table,
            mapper(Map<String, Object?>.from(item)),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }

      if (backup['settings'] is Map) {
        final settings = WorkspaceSettings.fromJson(
          Map<String, dynamic>.from(backup['settings'] as Map),
        );
        await txn.insert(
          'kv_settings',
          {'key': 'workspace_settings', 'value': jsonEncode(settings.toJson())},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      if (backup['providers'] is List) {
        final providers = (backup['providers'] as List)
            .whereType<Map>()
            .map((e) => AiProviderProfile.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        if (providers.isNotEmpty) {
          await txn.insert(
            'kv_settings',
            {
              'key': 'ai_providers',
              'value': jsonEncode(providers.map((p) => p.toJson()).toList()),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      await replaceRows('workspaces', backup['workspaces'] as List?, (m) => WorkspaceRecord.fromMap(m).toMap());
      await replaceRows('topics', backup['topics'] as List?, (m) => TopicRecord.fromMap(m).toMap());
      await replaceRows('identity_profiles', backup['identity_profiles'] as List?, (m) => IdentityProfile.fromMap(m).toMap());
      await replaceRows('custom_templates', backup['custom_templates'] as List?, (m) => CustomTemplate.fromMap(m).toMap());
      await replaceRows('note_ai_commands', backup['note_ai_commands'] as List?, (m) => NoteAiCommand.fromMap(m).toMap());
      await replaceRows('memory_categories', backup['memory_categories'] as List?, (m) => MemoryCategoryRecord.fromMap(m).toMap());
      await replaceRows('knowledge_relations', backup['knowledge_relations'] as List?, (m) => KnowledgeRelation.fromMap(m).toMap());
      await replaceRows('transcript_revisions', backup['transcript_revisions'] as List?, (m) => TranscriptRevision.fromMap(m).toMap());
      await replaceRows('saved_briefs', backup['saved_briefs'] as List?, (m) => SavedBrief.fromMap(m).toMap());
      await replaceRows('custom_brief_presets', backup['custom_brief_presets'] as List?, (m) => CustomBriefPreset.fromMap(m).toMap());
      await replaceRows('live_layouts', backup['live_layouts'] as List?, (m) => LiveLayoutPreset.fromMap(m).toMap());
      await replaceRows('export_destinations', backup['export_destinations'] as List?, (m) => ExportDestination.fromMap(m).toMap());
      await replaceRows('export_rules', backup['export_rules'] as List?, (m) => ExportRule.fromMap(m).toMap());
      await replaceRows('export_history', backup['export_history'] as List?, (m) => ExportHistoryEntry.fromMap(m).toMap());
      await replaceRows('share_links', backup['share_links'] as List?, (m) => ShareLinkRecord.fromMap(m).toMap());
      await replaceRows('notification_channels', backup['notification_channels'] as List?, (m) => NotificationChannel.fromMap(m).toMap());
      await replaceRows('projects', backup['projects'] as List?, (m) => Project.fromMap(m).toMap());

      for (final item in (backup['sessions'] as List? ?? const [])) {
        if (item is! Map) continue;
        await upsertByIdTxn(
          'sessions',
          SessionRecord.fromMap(Map<String, Object?>.from(item)).toMap(),
        );
      }
      await replaceRows('transcript_turns', backup['transcript_turns'] as List?, (m) => TranscriptTurn.fromMap(m).toMap());
      await replaceRows('action_items', backup['action_items'] as List?, (m) => ActionItem.fromMap(m).toMap());
      await replaceRows('notes', backup['notes'] as List?, (m) => NoteRecord.fromMap(m).toMap());
      await replaceRows('documents', backup['documents'] as List?, (m) => DocumentRecord.fromMap(m).toMap());
      await replaceRows('knowledge_cards', backup['knowledge_cards'] as List?, (m) => KnowledgeCard.fromMap(m).toMap());
      await replaceRows('contacts', backup['contacts'] as List?, (m) => ContactRecord.fromMap(m).toMap());
      await replaceRows('organizations', backup['organizations'] as List?, (m) => OrganizationRecord.fromMap(m).toMap());
      await replaceRows('knowledge_suggestions', backup['knowledge_suggestions'] as List?, (m) => KnowledgeSuggestion.fromMap(m).toMap());

      for (final item in (backup['chat_threads'] as List? ?? const [])) {
        if (item is! Map) continue;
        await upsertByIdTxn(
          'chat_threads',
          ChatThread.fromMap(Map<String, Object?>.from(item)).toMap(),
        );
      }
      await replaceRows('chat_messages', backup['chat_messages'] as List?, (m) => ChatMessage.fromMap(m).toMap());
      await replaceRows('task_labels', backup['task_labels'] as List?, (m) => TaskLabel.fromMap(m).toMap());
      await replaceRows('dictation_entries', backup['dictation_entries'] as List?, (m) => DictationEntry.fromMap(m).toMap());
      await replaceRows('calendar_series', backup['calendar_series'] as List?, (m) => CalendarSeries.fromMap(m).toMap());
      await replaceRows('calendar_events', backup['calendar_events'] as List?, (m) => CalendarEventRecord.fromMap(m).toMap());
      await replaceRows('skills', backup['skills'] as List?, (m) => SkillDefinition.fromMap(m).toMap());
      await replaceRows('workflows', backup['workflows'] as List?, (m) => WorkflowRule.fromMap(m).toMap());
      await replaceRows('session_summary_variants', backup['session_summary_variants'] as List?, (m) => SessionSummaryVariant.fromMap(m).toMap());
      await replaceRows('session_keywords', backup['session_keywords'] as List?, (m) => SessionKeyword.fromMap(m).toMap());
      await replaceRows('meeting_preps', backup['meeting_preps'] as List?, (m) => MeetingPrepRecord.fromMap(m).toMap());
      await replaceRows('document_chunks', backup['document_chunks'] as List?, (m) => DocumentChunkRecord.fromMap(m).toMap());
      await replaceRows('calendar_accounts', backup['calendar_accounts'] as List?, (m) => CalendarAccountRecord.fromMap(m).toMap());
      await replaceRows('external_connectors', backup['external_connectors'] as List?, (m) => ExternalConnectorRecord.fromMap(m).toMap());

      if (backup['vault_security'] is Map) {
        final config = VaultSecurityConfig.fromJson(
          Map<String, dynamic>.from(backup['vault_security'] as Map),
        );
        await txn.insert(
          'vault_security',
          {
            'id': 'default',
            'config_json': jsonEncode(config.toJson()),
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      if (backup['sync_peer_config'] is Map) {
        final syncConfig = SyncPeerConfig.fromJson(
          Map<String, dynamic>.from(backup['sync_peer_config'] as Map),
        );
        await txn.insert(
          'kv_settings',
          {
            'key': 'sync_peer_config',
            'value': jsonEncode(syncConfig.toJson()),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });

    // Rebuild the FTS5 index once at the end instead of per-row during import.
    await rebuildSearchIndex();
  }

  /// Ensures built-in defaults exist even after upgrading an existing v1/v2 database.
  Future<void> _ensureBuiltInDefaults() async {
    final now = DateTime.now();
    if ((await listWorkspaces()).isEmpty) {
      for (final ws in AppCatalogs.defaultWorkspaces(now)) {
        await upsertWorkspace(ws);
      }
    }
    if ((await listIdentityProfiles()).isEmpty) {
      for (final profile in AppCatalogs.defaultIdentityProfiles(now)) {
        await upsertIdentityProfile(profile);
      }
    }
    if ((await listTopics()).isEmpty) {
      for (final topic in AppCatalogs.defaultTopics(now)) {
        await upsertTopic(topic);
      }
    }
    if ((await listMemoryCategories()).isEmpty) {
      for (final cat in AppCatalogs.defaultMemoryCategories(now)) {
        await upsertMemoryCategory(cat);
      }
    }
    if ((await listLiveLayouts()).isEmpty) {
      for (final layout in AppCatalogs.defaultLiveLayouts(now)) {
        await upsertLiveLayout(layout);
      }
    }
    if ((await listNoteAiCommands()).isEmpty) {
      for (final cmd in AppCatalogs.defaultNoteAiCommands(now)) {
        await upsertNoteAiCommand(cmd);
      }
    }
    if ((await listCustomBriefPresets()).isEmpty) {
      for (final preset in AppCatalogs.defaultCustomBriefPresets(now)) {
        await upsertCustomBriefPreset(preset);
      }
    }
    final labels = await listTaskLabels();
    if (labels.isEmpty) {
      for (final label in AppCatalogs.defaultTaskLabels(now)) {
        await upsertTaskLabel(label);
      }
    }
    final skills = await listSkills();
    if (skills.isEmpty) {
      for (final skill in AppCatalogs.defaultSkills(now)) {
        await upsertSkill(skill);
      }
    }
    final workflows = await listWorkflows();
    if (workflows.isEmpty) {
      for (final wf in AppCatalogs.defaultWorkflows(now)) {
        await upsertWorkflow(wf);
      }
    }
  }

  // ---- Seed Demo Workspace ----

  Future<void> _seedDefaultWorkspaceIfNeeded() async {
    final existing = await _db.query('sessions', limit: 1);
    if (existing.isNotEmpty) return;

    final now = DateTime.now();

    final projMobile = Project(
      id: 'proj_mobile',
      name: 'Cross-Platform Launch',
      colorHex: '#D98A1C',
      description: 'iOS, Android, and Windows local-first release milestones.',
      createdAt: now.subtract(const Duration(days: 14)),
    );
    final projEnterprise = Project(
      id: 'proj_enterprise',
      name: 'Enterprise Privacy',
      colorHex: '#2E7D4F',
      description: 'On-device AI, SOC2 compliance, and air-gapped workflows.',
      createdAt: now.subtract(const Duration(days: 10)),
    );
    await upsertProject(projMobile);
    await upsertProject(projEnterprise);

    await upsertContact(ContactRecord(
      id: 'ct_maya',
      name: 'Maya Chen',
      role: 'VP of Engineering',
      company: 'Northstar Systems',
      email: 'maya@northstar.example',
      notes: 'Owns Windows WASAPI capture & local model inference budget.',
      createdAt: now.subtract(const Duration(days: 9)),
    ));
    await upsertContact(ContactRecord(
      id: 'ct_daniel',
      name: 'Daniel Brooks',
      role: 'Security Architect',
      company: 'Helios Cloud',
      email: 'daniel@helios.example',
      notes: 'Evaluating Private AI Mode for air-gapped design reviews.',
      createdAt: now.subtract(const Duration(days: 7)),
    ));
    await upsertContact(ContactRecord(
      id: 'ct_sofia',
      name: 'Sofia Ruiz',
      role: 'Product Lead',
      company: 'Northstar Systems',
      email: 'sofia@northstar.example',
      notes: 'Drives mobile iOS/Android UX and knowledge card cues.',
      createdAt: now.subtract(const Duration(days: 6)),
    ));

    await upsertOrganization(OrganizationRecord(
      id: 'org_northstar',
      name: 'Northstar Systems',
      industry: 'Developer Tools',
      website: 'https://northstar.example',
      notes: 'Primary product engineering team.',
      createdAt: now.subtract(const Duration(days: 12)),
    ));
    await upsertOrganization(OrganizationRecord(
      id: 'org_helios',
      name: 'Helios Cloud',
      industry: 'Enterprise Security',
      website: 'https://helios.example',
      notes: 'Design partner requiring zero cloud egress for recordings.',
      createdAt: now.subtract(const Duration(days: 8)),
    ));

    final waveformSample = List<double>.generate(
      64,
      (i) => 0.18 + ((i * 37 + 13) % 78) / 100.0,
    );

    final completedSession = SessionRecord(
      id: 'sess_q4_arch',
      title: 'Local AI & Cross-Platform Audio Architecture',
      templateId: 'meeting',
      status: SessionStatus.completed,
      audioMode: AudioSourceMode.micAndSystem,
      createdAt: now.subtract(const Duration(hours: 3)),
      durationSeconds: 1548,
      projectId: projMobile.id,
      seriesName: 'Weekly Architecture Sync',
      isPinned: true,
      privateAiOnly: true,
      topics: const ['Local LLM', 'WASAPI', 'Private Mode', 'Knowledge Cards'],
      speakers: const [
        SessionSpeaker(
          id: 'sp_alex',
          name: 'Alex',
          colorHex: '#D98A1C',
          role: 'Host',
          talkSeconds: 512,
        ),
        SessionSpeaker(
          id: 'sp_maya',
          name: 'Maya Chen',
          colorHex: '#2563EB',
          role: 'VP Engineering',
          talkSeconds: 618,
          contactId: 'ct_maya',
        ),
        SessionSpeaker(
          id: 'sp_sofia',
          name: 'Sofia Ruiz',
          colorHex: '#7C3AED',
          role: 'Product Lead',
          talkSeconds: 418,
          contactId: 'ct_sofia',
        ),
      ],
      prepNotes:
          'Confirm Qwen3.5 4B memory footprint on 8GB Windows laptops and finalize iOS microphone-only UX disclosure.',
      liveNotes:
          '• Windows uses WASAPI loopback for full system+mic capture.\n• Android 10+ uses AudioPlaybackCapture where apps allow it.\n• iOS focuses on high-clarity microphone capture and audio file import.\n• Private AI Mode must hard-block cloud endpoints.',
      summary: SessionSummary(
        overview:
            'The team finalized the cross-platform capture and local inference blueprint across Windows, Android, and iOS. Windows will combine microphone and WASAPI system loopback, Android 10+ will support AudioPlaybackCapture alongside mic input, and iOS will prioritize reliable microphone capture plus audio import. Private AI Mode will enforce strict local-only routing to Qwen3.5 4B or local Ollama.',
        takeaways: const [
          'Ship Qwen3.5 4B (Q4_K_M) as the recommended desktop local model and Qwen3.5 2B for mobile devices.',
          'Private AI Mode acts as a hard router firewall, rejecting cloud API providers even if API keys exist.',
          'Surface pinned Knowledge Cards automatically during live calls whenever trigger keywords appear in transcript turns.',
          'Store all recordings, transcripts, notes, and FTS5 indexes inside one portable local SQLite database.',
        ],
        decisions: const [
          'Default every new workspace to Private AI Mode enabled.',
          'Use staged Review Inbox approval so AI never mutates long-term memory silently.',
        ],
        topics: const ['Local LLM', 'WASAPI', 'Private Mode', 'Mobile UX'],
        templateName: 'Meeting',
        generatedBy: 'Built-in Local AI · Qwen3.5 4B',
        updatedAt: now.subtract(const Duration(hours: 2, minutes: 30)),
      ),
      timeline: const [
        TimelineBeat(
          id: 'tb_1',
          offsetSeconds: 95,
          text:
              'Maya confirmed WASAPI loopback + mic mixing runs under 3% CPU on Windows 11.',
        ),
        TimelineBeat(
          id: 'tb_2',
          offsetSeconds: 480,
          text:
              'Sofia outlined mobile platform UX differences for Android MediaProjection and iOS AVAudioSession.',
        ),
        TimelineBeat(
          id: 'tb_3',
          offsetSeconds: 1020,
          text:
              'Team agreed Private AI Mode must hard-block external providers at the router layer.',
        ),
      ],
      waveform: waveformSample,
    );

    final upcomingSession = SessionRecord(
      id: 'sess_helios_review',
      title: 'Helios Security & Air-Gapped Pilot Review',
      templateId: 'call',
      status: SessionStatus.scheduled,
      audioMode: AudioSourceMode.micAndSystem,
      createdAt: now.subtract(const Duration(days: 1)),
      scheduledFor: now.add(const Duration(hours: 4)),
      projectId: projEnterprise.id,
      seriesName: 'Enterprise Design Partners',
      isPinned: true,
      privateAiOnly: true,
      topics: const ['Air-Gapped AI', 'SQLite Storage', 'Audit Export'],
      speakers: const [
        SessionSpeaker(id: 'sp_alex', name: 'Alex', colorHex: '#D98A1C'),
        SessionSpeaker(
          id: 'sp_daniel',
          name: 'Daniel Brooks',
          colorHex: '#0D9488',
          role: 'Security Architect',
          contactId: 'ct_daniel',
        ),
      ],
      prepNotes:
          'Walk Daniel through Private AI Mode enforcement, local SQLite storage location, and offline GGUF model verification.',
    );

    final secondUpcoming = SessionRecord(
      id: 'sess_design_crit',
      title: 'Knowledge Card Cue Timing Critique',
      templateId: 'one_on_one',
      status: SessionStatus.scheduled,
      audioMode: AudioSourceMode.micAndSystem,
      createdAt: now.subtract(const Duration(days: 2)),
      scheduledFor: now.add(const Duration(days: 1, hours: 2)),
      projectId: projMobile.id,
      topics: const ['Knowledge Cards', 'Live UX'],
      speakers: const [
        SessionSpeaker(id: 'sp_alex', name: 'Alex', colorHex: '#D98A1C'),
        SessionSpeaker(
          id: 'sp_sofia',
          name: 'Sofia Ruiz',
          colorHex: '#7C3AED',
          contactId: 'ct_sofia',
        ),
      ],
      prepNotes:
          'Review how many live cue cards should highlight per minute without distracting the speaker.',
    );

    await upsertSession(completedSession);
    await upsertSession(upcomingSession);
    await upsertSession(secondUpcoming);

    final turns = [
      const TranscriptTurn(
        id: 'turn_1',
        sessionId: 'sess_q4_arch',
        speakerId: 'sp_alex',
        speakerName: 'Alex',
        startSeconds: 12,
        endSeconds: 45,
        text:
            'Let us lock down the audio capture and local LLM plan for Windows, Android, and iOS so every platform feels native and honest about OS limits.',
      ),
      const TranscriptTurn(
        id: 'turn_2',
        sessionId: 'sess_q4_arch',
        speakerId: 'sp_maya',
        speakerName: 'Maya Chen',
        startSeconds: 48,
        endSeconds: 132,
        text:
            'On Windows, WASAPI loopback combined with the microphone channel gives clean two-sided audio without needing any meeting bot. CPU overhead stays under three percent.',
      ),
      const TranscriptTurn(
        id: 'turn_3',
        sessionId: 'sess_q4_arch',
        speakerId: 'sp_sofia',
        speakerName: 'Sofia Ruiz',
        startSeconds: 136,
        endSeconds: 224,
        text:
            'On Android 10 and newer we can offer AudioPlaybackCapture via MediaProjection for apps that opt in, plus microphone capture everywhere. On iOS, Apple blocks third-party call audio capture, so we make microphone recording and audio file import first-class.',
      ),
      const TranscriptTurn(
        id: 'turn_4',
        sessionId: 'sess_q4_arch',
        speakerId: 'sp_maya',
        speakerName: 'Maya Chen',
        startSeconds: 230,
        endSeconds: 318,
        text:
            'For local inference, Qwen3.5 4B quantized to Q4_K_M fits comfortably in 8GB laptops and handles summaries, grounded citations, and knowledge scans offline. Mobile devices can default to Qwen3.5 2B or connect to local Ollama.',
      ),
      const TranscriptTurn(
        id: 'turn_5',
        sessionId: 'sess_q4_arch',
        speakerId: 'sp_alex',
        speakerName: 'Alex',
        startSeconds: 325,
        endSeconds: 410,
        text:
            'And Private AI Mode should be a strict router gate: when turned on, any cloud provider like OpenAI or Anthropic is blocked immediately even if an API key was saved earlier.',
        isBookmarked: true,
      ),
    ];
    for (final t in turns) {
      await upsertTurn(t);
    }
    // Re-index session now that turns exist.
    await upsertSession(completedSession);

    final actionItems = [
      ActionItem(
        id: 'ai_1',
        sessionId: 'sess_q4_arch',
        projectId: projMobile.id,
        kind: ActionItemKind.task,
        title: 'Benchmark Qwen3.5 4B Q4_K_M token throughput on 8GB Windows laptop',
        owner: 'Maya Chen',
        dueDate: now.add(const Duration(days: 2)),
        sourceQuote: 'Qwen3.5 4B quantized to Q4_K_M fits comfortably in 8GB laptops',
        fromSummary: true,
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      ActionItem(
        id: 'ai_2',
        sessionId: 'sess_q4_arch',
        projectId: projMobile.id,
        kind: ActionItemKind.followUp,
        title: 'Verify Android 15 foreground service notification for MediaProjection',
        owner: 'Sofia Ruiz',
        dueDate: now.add(const Duration(days: 3)),
        sourceQuote: 'Android 10 and newer we can offer AudioPlaybackCapture',
        fromSummary: true,
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      ActionItem(
        id: 'ai_3',
        sessionId: 'sess_helios_review',
        projectId: projEnterprise.id,
        kind: ActionItemKind.question,
        title: 'Does Helios require signed SHA-256 verification before loading local GGUF models?',
        owner: 'Daniel Brooks',
        dueDate: now.add(const Duration(hours: 4)),
        createdAt: now.subtract(const Duration(days: 1)),
      ),
      ActionItem(
        id: 'ai_4',
        sessionId: 'sess_q4_arch',
        projectId: projMobile.id,
        kind: ActionItemKind.decision,
        title: 'Default all new workspaces to Private AI Mode with local-only routing',
        owner: 'Alex',
        status: ActionItemStatus.done,
        sourceQuote: 'Private AI Mode should be a strict router gate',
        fromSummary: true,
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
    ];
    for (final item in actionItems) {
      await upsertActionItem(item);
    }

    await upsertNote(NoteRecord(
      id: 'note_priv_spec',
      title: 'Private AI Mode Security Guarantees',
      templateName: 'Decision record',
      projectId: projEnterprise.id,
      isPinned: true,
      content:
          '# Private AI Mode\n\n- Zero external network calls when Private AI Mode is enabled.\n- Only Built-in Local AI (llama.cpp) and localhost Ollama endpoints pass the router check.\n- Every workspace item is stored inside a single local SQLite database with FTS5 indexing.\n- Users can export full transcripts and summaries to Markdown, HTML, JSON, or SRT at any time.',
      createdAt: now.subtract(const Duration(days: 2)),
      updatedAt: now.subtract(const Duration(hours: 5)),
    ));

    await upsertDocument(DocumentRecord(
      id: 'doc_platform_matrix',
      title: 'Cross-Platform Audio Capture Matrix.md',
      fileType: 'md',
      projectId: projMobile.id,
      sessionId: 'sess_q4_arch',
      content:
          'Windows: Native WASAPI loopback captures system playback plus microphone with zero meeting bots.\nAndroid 10+: AudioPlaybackCapture API captures eligible app audio alongside AudioRecord microphone input.\niOS: AVAudioSession captures microphone input cleanly and supports importing existing recordings for local transcription.',
      createdAt: now.subtract(const Duration(days: 3)),
    ));

    final cards = [
      KnowledgeCard(
        id: 'kc_private_mode',
        title: 'Private AI Mode hard-blocks cloud APIs',
        body:
            'When Private AI Mode is active, the AI router refuses OpenAI, Anthropic, or remote URLs even if credentials are configured—allowing only local llama.cpp or loopback Ollama.',
        category: KnowledgeCategory.decision,
        keywords: const ['private', 'cloud', 'openai', 'anthropic', 'router', 'offline'],
        projectId: projEnterprise.id,
        sourceSessionId: 'sess_q4_arch',
        sourceQuote:
            'Private AI Mode should be a strict router gate: when turned on, any cloud provider is blocked immediately.',
        isPinned: true,
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      KnowledgeCard(
        id: 'kc_wasapi',
        title: 'Windows WASAPI loopback overhead < 3% CPU',
        body:
            'Dual-channel microphone + WASAPI system loopback capture runs locally without bots and uses under 3% CPU on Windows 11.',
        category: KnowledgeCategory.fact,
        keywords: const ['wasapi', 'windows', 'loopback', 'audio', 'bot'],
        projectId: projMobile.id,
        sourceSessionId: 'sess_q4_arch',
        sourceQuote:
            'On Windows, WASAPI loopback combined with the microphone channel gives clean two-sided audio.',
        isPinned: true,
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      KnowledgeCard(
        id: 'kc_qwen_sizing',
        title: 'Default local LLM sizing: Qwen3.5 4B desktop / 2B mobile',
        body:
            'Use Qwen3.5 4B Q4_K_M for 8GB+ desktop machines and Qwen3.5 2B for mobile iOS/Android devices.',
        category: KnowledgeCategory.preference,
        keywords: const ['qwen', 'model', 'gguf', 'mobile', 'desktop', 'llm'],
        projectId: projMobile.id,
        sourceSessionId: 'sess_q4_arch',
        isPinned: true,
        createdAt: now.subtract(const Duration(hours: 1)),
      ),
    ];
    for (final c in cards) {
      await upsertKnowledgeCard(c);
    }

    final suggestions = [
      KnowledgeSuggestion(
        id: 'sug_ios_audio',
        entityType: SuggestionEntityType.memory,
        category: KnowledgeCategory.fact,
        title: 'iOS enforces microphone-only capture; audio import fills call gap',
        detail:
            'Because iOS sandboxes third-party app and phone call audio, the iOS experience prioritizes high-clarity microphone capture plus local audio file import.',
        rationale:
            'Important cross-platform product constraint mentioned during architecture review.',
        sourceTitle: 'Local AI & Cross-Platform Audio Architecture',
        sourceSessionId: 'sess_q4_arch',
        sourceQuote:
            'On iOS, Apple blocks third-party call audio capture, so we make microphone recording and audio file import first-class.',
        projectId: projMobile.id,
        dedupeKey: 'mem:ios-microphone-only-capture',
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      KnowledgeSuggestion(
        id: 'sug_helios_partner',
        entityType: SuggestionEntityType.company,
        category: KnowledgeCategory.keyMoment,
        title: 'Helios Cloud evaluating air-gapped Private AI pilot',
        detail:
            'Security Architect Daniel Brooks is reviewing zero-egress local storage and GGUF checksum verification for Helios Cloud.',
        rationale:
            'Useful context ahead of the upcoming Helios Security pilot call.',
        sourceTitle: 'Helios Security & Air-Gapped Pilot Review',
        sourceSessionId: 'sess_helios_review',
        sourceQuote:
            'Walk Daniel through Private AI Mode enforcement and offline GGUF model verification.',
        projectId: projEnterprise.id,
        dedupeKey: 'org:helios-airgapped-pilot',
        createdAt: now.subtract(const Duration(hours: 1)),
      ),
    ];
    for (final s in suggestions) {
      await upsertSuggestion(s);
    }

    final thread = ChatThread(
      id: 'chat_welcome',
      title: 'Cross-platform audio & privacy recap',
      attachedSessionIds: const ['sess_q4_arch'],
      attachedDocumentIds: const ['doc_platform_matrix'],
      includeAllKnowledge: true,
      isPinned: true,
      createdAt: now.subtract(const Duration(hours: 1)),
      updatedAt: now.subtract(const Duration(minutes: 45)),
    );
    await upsertChatThread(thread);

    await upsertChatMessage(ChatMessage(
      id: 'msg_1',
      threadId: thread.id,
      role: 'user',
      content: 'How does audio capture work across Windows, Android, and iOS?',
      createdAt: now.subtract(const Duration(minutes: 46)),
    ));
    await upsertChatMessage(ChatMessage(
      id: 'msg_2',
      threadId: thread.id,
      role: 'assistant',
      content:
          'Audio capture adapts cleanly to each operating system\'s capabilities:\n\n'
          '• **Windows:** Uses native WASAPI loopback combined with microphone capture so both sides of a call are recorded locally with under 3% CPU overhead [#1].\n'
          '• **Android (10+):** Uses `AudioPlaybackCapture` (via MediaProjection) for supported apps alongside microphone capture [#2].\n'
          '• **iOS:** Prioritizes reliable `AVAudioSession` microphone capture plus audio file import, since iOS restricts third-party call audio capture [#2].\n\n'
          'All transcripts and summaries remain in your local SQLite store, and Private AI Mode blocks cloud calls at the router layer [#3].',
      citations: const [
        Citation(
          index: 1,
          sourceType: 'session',
          sourceId: 'sess_q4_arch',
          sourceTitle: 'Local AI & Cross-Platform Audio Architecture',
          speaker: 'Maya Chen',
          excerpt:
              'On Windows, WASAPI loopback combined with the microphone channel gives clean two-sided audio without needing any meeting bot.',
        ),
        Citation(
          index: 2,
          sourceType: 'session',
          sourceId: 'sess_q4_arch',
          sourceTitle: 'Local AI & Cross-Platform Audio Architecture',
          speaker: 'Sofia Ruiz',
          excerpt:
              'On Android 10 and newer we can offer AudioPlaybackCapture via MediaProjection... On iOS, we make microphone recording and audio file import first-class.',
        ),
        Citation(
          index: 3,
          sourceType: 'knowledge_card',
          sourceId: 'kc_private_mode',
          sourceTitle: 'Private AI Mode hard-blocks cloud APIs',
          excerpt:
              'When Private AI Mode is active, the AI router refuses OpenAI, Anthropic, or remote URLs even if credentials are configured.',
        ),
      ],
      modelLabel: 'Built-in Local AI · Qwen3.5 4B',
      proposals: const [
        ChatActionProposal(
          id: 'prop_demo_1',
          kind: 'create_task',
          title: 'Add iOS WAV import onboarding tooltip',
          detail: 'Guide iOS users to import voice memos or call recordings directly into VoxBar.',
        ),
      ],
      createdAt: now.subtract(const Duration(minutes: 45)),
    ));

    // Seed Calendar Series & Events
    final seriesWeekly = CalendarSeries(
      id: 'ser_weekly_arch',
      name: 'Weekly Architecture Sync',
      description: 'Core Windows/Android/iOS capture & local AI engineering sync.',
      cadence: 'weekly',
      defaultTemplateId: 'meeting',
      defaultProjectId: projMobile.id,
      participants: const ['Alex', 'Maya Chen', 'Sofia Ruiz'],
      colorHex: '#D97706',
      createdAt: now.subtract(const Duration(days: 14)),
    );
    final seriesPartners = CalendarSeries(
      id: 'ser_enterprise_partners',
      name: 'Enterprise Design Partners',
      description: 'Air-gapped Private AI Mode and security compliance reviews.',
      cadence: 'biweekly',
      defaultTemplateId: 'call',
      defaultProjectId: projEnterprise.id,
      participants: const ['Alex', 'Daniel Brooks'],
      colorHex: '#059669',
      createdAt: now.subtract(const Duration(days: 10)),
    );
    await upsertCalendarSeries(seriesWeekly);
    await upsertCalendarSeries(seriesPartners);

    await upsertCalendarEvent(CalendarEventRecord(
      id: 'cal_helios_pilot',
      title: 'Helios Security & Air-Gapped Pilot Review',
      startsAt: now.add(const Duration(hours: 4)),
      endsAt: now.add(const Duration(hours: 5)),
      location: 'Zoom / Local Capture',
      meetingUrl: 'https://meet.example/helios-pilot',
      notes: 'Review Private AI Mode firewall, Trusted Local Hosts, and local GGUF SHA-256 verification.',
      attendees: const ['Alex', 'Daniel Brooks'],
      seriesId: seriesPartners.id,
      projectId: projEnterprise.id,
      linkedSessionId: 'sess_helios_review',
      prepBrief:
          'Focus on zero cloud egress guarantees, Trusted Local Hosts allowlist, and offline SQLite export.',
      reminderMinutes: 10,
      source: 'local',
      createdAt: now.subtract(const Duration(days: 1)),
    ));
    await upsertCalendarEvent(CalendarEventRecord(
      id: 'cal_design_crit',
      title: 'Knowledge Card Cue Timing Critique',
      startsAt: now.add(const Duration(days: 1, hours: 2)),
      endsAt: now.add(const Duration(days: 1, hours: 3)),
      location: 'Design Room B',
      notes: 'Tune live cue surfacing density and compact floating session bar ergonomics.',
      attendees: const ['Alex', 'Sofia Ruiz'],
      seriesId: seriesWeekly.id,
      projectId: projMobile.id,
      linkedSessionId: 'sess_design_crit',
      reminderMinutes: 5,
      source: 'local',
      createdAt: now.subtract(const Duration(days: 2)),
    ));

    // Seed Dictation Entries
    await upsertDictation(DictationEntry(
      id: 'dict_demo_1',
      rawText:
          'uh hey team just a quick update on the dual channel wasapi pipeline we got mic and system loopback streaming at 16 kilohertz pcm into the vad engine with zero cloud calls',
      polishedText:
          'Quick update on the dual-channel WASAPI pipeline: microphone and system loopback are now streaming at 16 kHz PCM into the VAD engine with zero cloud calls.',
      style: DictationStyle.clean,
      language: 'en',
      durationMs: 9400,
      isStarred: true,
      createdAt: now.subtract(const Duration(hours: 2)),
    ));
    await upsertDictation(DictationEntry(
      id: 'dict_demo_2',
      rawText:
          'remind daniel before the helios review that private ai mode supports trusted local lan hosts for on prem ollama servers',
      polishedText:
          'Hi Daniel,\n\nAhead of our Helios review, a quick note that Private AI Mode supports Trusted Local Hosts so your team can safely route to on-prem Ollama servers while keeping all public cloud providers blocked.\n\nBest,\nAlex',
      style: DictationStyle.email,
      language: 'en',
      durationMs: 7200,
      createdAt: now.subtract(const Duration(hours: 5)),
    ));
  }
}

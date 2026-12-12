import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';

class DocsController extends WorkspaceDomain {
  DocsController(super.app);

  @override
  Future<void> load() async {
    noteAiCommands = await db.listNoteAiCommands();
    notes = await db.listNotes();
    final active = activeNotes;
    selectedNoteId = active.isNotEmpty ? active.first.id : null;
  }

  String? selectedNoteId;

  List<NoteAiCommand> noteAiCommands = [];

  List<NoteRecord> notes = [];

  List<NoteRecord> get activeNotes => notes.where((n) => !n.isDeleted).toList();

  List<NoteRecord> get trashedNotes => notes.where((n) => n.isDeleted).toList();

  void selectNote(String noteId) {
    selectedNoteId = noteId;
    notifyListeners();
  }

  Future<NoteRecord> createNote({
    String title = 'Untitled Note',
    String templateName = 'Blank note',
    String content = '',
    String? projectId,
  }) async {
    final now = DateTime.now();
    final initialBody = content.isNotEmpty
        ? content
        : _noteTemplateStarter(templateName);
    final note = NoteRecord(
      id: 'note_${uuid.v4().substring(0, 8)}',
      title: title,
      content: initialBody,
      projectId: projectId,
      templateName: templateName,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertNote(note);
    notes = [note, ...notes];
    selectedNoteId = note.id;
    app.currentSection = AppSection.notes;
    notifyListeners();
    return note;
  }

  Future<void> saveNote(NoteRecord updated) async {
    final stamped = updated.copyWith(updatedAt: DateTime.now());
    await db.upsertNote(stamped);
    notes = [stamped, ...notes.where((n) => n.id != stamped.id)];
    notifyListeners();
  }

  Future<void> deleteNote(String id, {bool permanent = false}) async {
    final idx = notes.indexWhere((n) => n.id == id);
    if (idx < 0) return;
    if (permanent || notes[idx].isDeleted) {
      await db.deleteNote(id);
      notes = notes.where((n) => n.id != id).toList();
    } else {
      final trashed = notes[idx].copyWith(
        isDeleted: true,
        deletedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await db.upsertNote(trashed);
      notes = [for (final n in notes) n.id == trashed.id ? trashed : n];
    }
    if (selectedNoteId == id) {
      final active = activeNotes;
      selectedNoteId = active.isNotEmpty ? active.first.id : null;
    }
    notifyListeners();
  }

  Future<void> restoreNote(String id) async {
    final idx = notes.indexWhere((n) => n.id == id);
    if (idx < 0) return;
    final restored = notes[idx].copyWith(
      isDeleted: false,
      clearDeletedAt: true,
      updatedAt: DateTime.now(),
    );
    await db.upsertNote(restored);
    notes = [for (final n in notes) n.id == restored.id ? restored : n];
    selectedNoteId = restored.id;
    message(txf('Restored "{0}" from Trash.', [restored.title]));
  }

  Future<void> emptyNotesTrash() async {
    for (final n in trashedNotes) {
      await db.deleteNote(n.id);
    }
    notes = notes.where((n) => !n.isDeleted).toList();
    message(tx('Emptied Notes trash.'));
  }

  Future<void> toggleNotePin(String id) async {
    final idx = notes.indexWhere((n) => n.id == id);
    if (idx < 0) return;
    final updated = notes[idx].copyWith(
      isPinned: !notes[idx].isPinned,
      updatedAt: DateTime.now(),
    );
    await db.upsertNote(updated);
    notes = [for (final n in notes) n.id == updated.id ? updated : n];
    notifyListeners();
  }

  Future<NoteRecord> addVoiceMemoNote({
    required String title,
    required String transcript,
    int durationSeconds = 15,
    String audioPath = '',
  }) async {
    final now = DateTime.now();
    final note = NoteRecord(
      id: 'note_${uuid.v4().substring(0, 8)}',
      title: title.trim().isEmpty ? 'Voice Memo' : title.trim(),
      content: transcript.trim(),
      templateName: 'Voice memo',
      isVoiceMemo: true,
      audioPath: audioPath,
      audioDurationSeconds: durationSeconds,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertNote(note);
    notes = [note, ...notes];
    selectedNoteId = note.id;
    app.currentSection = AppSection.notes;
    notifyListeners();
    return note;
  }

  Future<String?> runNotesAi(
    String noteId,
    NotesAiAction action, {
    String targetLanguage = 'Spanish',
    bool replaceContent = true,
  }) async {
    final idx = notes.indexWhere((n) => n.id == noteId);
    if (idx < 0) return null;
    final note = notes[idx];
    isBusy = true;
    notifyListeners();
    try {
      final result = await aiRouter.runNotesAiAction(
        action: action,
        noteTitle: note.title,
        noteContent: note.content,
        settings: settings,
        providers: providers,
        targetLanguage: targetLanguage,
      );
      if (replaceContent) {
        final updated = note.copyWith(
          content: result,
          updatedAt: DateTime.now(),
        );
        await db.upsertNote(updated);
        notes = [for (final n in notes) n.id == updated.id ? updated : n];
      }
      message(txf('Notes AI ({0}) completed.', [action.label]));
      return result;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  String _noteTemplateStarter(String template) => switch (template) {
    'Discovery call' =>
      '## Context\n-\n\n## Pain Points\n-\n\n## Next Steps\n- [ ] ',
    'Decision record' =>
      '## Decision\n\n## Options Considered\n1.\n2.\n\n## Trade-offs\n-',
    'Retrospective' =>
      '## What went well\n-\n\n## What to improve\n-\n\n## Commitments\n- [ ] ',
    'Weekly review' => '## Wins\n-\n\n## Priorities next week\n- [ ] ',
    'Architecture brief' =>
      '## Goals\n-\n\n## Constraints\n-\n\n## Components\n-',
    _ => '',
  };

  Future<NoteAttachment?> attachFileToNote({
    required String noteId,
    required String filePath,
  }) async {
    const maxAttachmentBytes = 100 * 1024 * 1024;
    final idx = notes.indexWhere((n) => n.id == noteId);
    if (idx < 0) return null;
    try {
      final type = await FileSystemEntity.type(filePath, followLinks: true);
      if (type != FileSystemEntityType.file) {
        message(
          txf('Attachment must be an existing regular file: {0}', [filePath]),
        );
        return null;
      }
      final file = File(filePath);
      final size = await file.length();
      if (size > maxAttachmentBytes) {
        message(
          txf('Attachment exceeds 100 MB limit: {0}', [p.basename(filePath)]),
        );
        return null;
      }
      final name = p.basename(filePath);
      final ext = p.extension(filePath).toLowerCase();
      final mime = switch (ext) {
        '.png' => 'image/png',
        '.jpg' || '.jpeg' => 'image/jpeg',
        '.webp' => 'image/webp',
        '.gif' => 'image/gif',
        '.pdf' => 'application/pdf',
        '.wav' => 'audio/wav',
        '.mp3' => 'audio/mpeg',
        '.m4a' => 'audio/mp4',
        '.md' => 'text/markdown',
        '.txt' => 'text/plain',
        '.json' => 'application/json',
        _ => 'application/octet-stream',
      };

      final att = NoteAttachment(
        id: 'att_${DateTime.now().microsecondsSinceEpoch}',
        fileName: name,
        filePath: filePath,
        mimeType: mime,
        sizeBytes: size,
        createdAt: DateTime.now(),
      );
      final note = notes[idx];
      final updated = note.copyWith(
        attachments: [...note.attachments, att],
        updatedAt: DateTime.now(),
      );
      await db.upsertNote(updated);
      notes = [for (final n in notes) n.id == updated.id ? updated : n];
      message(txf('Attached "{0}" to "{1}".', [name, note.title]));
      return att;
    } catch (e) {
      message(txf('Failed to attach file: {0}', [e]));
      return null;
    }
  }

  Future<NoteAttachment?> pickAndAttachFileToNote(String noteId) async {
    final picked = await nativePlatform.pickLocalFile(
      title: 'Attach file or image to note',
      allowedExtensions: const [
        'png',
        'jpg',
        'jpeg',
        'webp',
        'pdf',
        'md',
        'txt',
        'docx',
        'wav',
        'mp3',
        'm4a',
      ],
    );
    if (picked == null || picked.isEmpty) return null;
    return attachFileToNote(noteId: noteId, filePath: picked);
  }

  Future<void> removeAttachmentFromNote({
    required String noteId,
    required String attachmentId,
  }) async {
    final idx = notes.indexWhere((n) => n.id == noteId);
    if (idx < 0) return;
    final note = notes[idx];
    final updated = note.copyWith(
      attachments: note.attachments.where((a) => a.id != attachmentId).toList(),
      updatedAt: DateTime.now(),
    );
    await db.upsertNote(updated);
    notes = [for (final n in notes) n.id == updated.id ? updated : n];
    notifyListeners();
  }

  Future<NoteAiCommand> saveNoteAiCommand({
    String? id,
    required String name,
    required String instruction,
    bool isPinned = true,
  }) async {
    final cmd = NoteAiCommand(
      id: id ?? 'ncmd_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Custom AI Command' : name.trim(),
      instruction: instruction.trim(),
      isPinned: isPinned,
      createdAt: DateTime.now(),
    );
    await db.upsertNoteAiCommand(cmd);
    final exists = noteAiCommands.any((c) => c.id == cmd.id);
    noteAiCommands = exists
        ? [for (final c in noteAiCommands) c.id == cmd.id ? cmd : c]
        : [cmd, ...noteAiCommands];
    message(txf('Saved Note AI command "{0}".', [cmd.name]));
    return cmd;
  }

  Future<void> deleteNoteAiCommand(String commandId) async {
    await db.deleteNoteAiCommand(commandId);
    noteAiCommands = noteAiCommands.where((c) => c.id != commandId).toList();
    message(tx('Deleted Note AI command.'));
  }

  Future<void> runCustomNoteAiCommand({
    required String noteId,
    required NoteAiCommand command,
  }) async {
    final note = notes.where((n) => n.id == noteId).firstOrNull;
    if (note == null) return;
    isBusy = true;
    notifyListeners();
    try {
      final result = await aiRouter.answerGroundedQuestion(
        question:
            'Apply this editing instruction to the note below and return only the updated markdown:\n'
            'Instruction: ${command.instruction}\n\n'
            'Note title: ${note.title}\n'
            'Note content:\n${note.content}',
        sessions: const [],
        turnsBySession: const {},
        documents: const [],
        notes: [note],
        cards: knowledge.knowledgeCards,
        settings: settings,
        providers: providers,
      );
      final updated = note.copyWith(
        content: result.content.trim(),
        updatedAt: DateTime.now(),
      );
      await db.upsertNote(updated);
      notes = [for (final n in notes) n.id == noteId ? updated : n];
      message(txf('Applied "{0}" ({1}).', [command.name, result.modelLabel]));
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
    } catch (e) {
      message(txf('Failed to apply "{0}": {1}', [command.name, e]));
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }
}

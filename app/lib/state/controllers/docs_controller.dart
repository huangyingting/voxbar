import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/domain_models.dart';
import '../../services/docx_writer.dart';
import '../../services/export_service.dart';
import '../../services/flashcards.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';

class DocsController extends WorkspaceDomain {
  DocsController(super.app);

  @override
  Future<void> load() async {
    notes = await db.listNotes();
    final active = activeNotes;
    selectedNoteId = active.isNotEmpty ? active.first.id : null;
  }

  String? selectedNoteId;

  List<NoteRecord> notes = [];

  List<NoteRecord> get activeNotes => notes.where((n) => !n.isDeleted).toList();

  List<NoteRecord> get trashedNotes => notes.where((n) => n.isDeleted).toList();

  Future<NoteRecord> createNote({
    String title = 'Untitled Note',
    String templateName = 'Blank note',
    String content = '',
    String? projectId,
  }) async {
    final now = DateTime.now();
    final initialBody = content.isNotEmpty
        ? content
        : templateStarter(templateName);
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
    notifyListeners();
    return note;
  }

  /// The flashcards in a document (a "Flashcards" output), for Anki.
  List<(String, String)> flashcardsIn(String noteId) => Flashcards.parse(
    notes.where((n) => n.id == noteId).firstOrNull?.content ?? '',
  );

  /// Saves a document as a Word file, or its flashcards as an Anki CSV
  /// ([anki]), in the exports folder. Returns the file's path.
  Future<String?> exportNote(String noteId, {bool anki = false}) async {
    final note = notes.where((n) => n.id == noteId).firstOrNull;
    if (note == null) return null;
    final title = note.title.trim().isEmpty
        ? tx('Untitled document')
        : note.title.trim();
    try {
      final String path;
      if (anki) {
        final cards = Flashcards.parse(note.content);
        if (cards.isEmpty) {
          message(tx('No "Q:" / "A:" cards in this document.'));
          return null;
        }
        path = await ExportService.saveExportToFile(
          content: Flashcards.toAnkiCsv(
            cards,
            tags: ['VoxBar', title.split(' · ').last],
          ),
          baseFileName: '$title anki',
          extension: 'csv',
        );
      } else {
        path = await ExportService.saveExportToFile(
          bytes: DocxWriter.fromMarkdown(title, note.content),
          baseFileName: title,
          extension: 'docx',
        );
      }
      message(txf('Saved {0}', [p.basename(path)]));
      return path;
    } catch (e) {
      diagnostics.warn('docs', 'Export failed: $e');
      message(txf('Could not save the file: {0}', [e]));
      return null;
    }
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

  /// Rewrites a document with a text skill and saves the result.
  Future<String?> runTextSkill(String noteId, String skillId) async {
    final note = notes.where((n) => n.id == noteId).firstOrNull;
    if (note == null) return null;
    final result = await automation.runSkillOnText(
      skillId,
      note.content,
      title: note.title,
    );
    if (result == null) return null;
    await saveNote(note.copyWith(content: result));
    return result;
  }

  /// The starting Markdown of a document template (built-in or yours).
  String templateStarter(String template) {
    final custom = meetings.customNoteTemplates
        .where((t) => t.name == template)
        .firstOrNull;
    if (custom != null) return custom.bodyTemplate;
    return _builtInStarter(template);
  }

  String _builtInStarter(String template) => switch (template) {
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
}

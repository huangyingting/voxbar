import 'dart:async';
import 'dart:convert';

import '../../models/domain_models.dart';
import '../../services/meeting_prep_service.dart';
import '../app_state.dart';
import 'workspace_domain.dart';
import '../../l10n/ui_text.dart';

class KnowledgeController extends WorkspaceDomain {
  KnowledgeController(super.app);

  @override
  Future<void> load() async {
    memoryCategories = await db.listMemoryCategories();
    knowledgeRelations = await db.listKnowledgeRelations();
    documents = await db.listDocuments();
    documentChunks = await db.listDocumentChunks();
    knowledgeCards = await db.listKnowledgeCards();
    contacts = await db.listContacts();
    organizations = await db.listOrganizations();
    suggestions = await db.listSuggestions();
  }

  List<DocumentChunkRecord> documentChunks = [];

  List<MemoryCategoryRecord> memoryCategories = [];

  List<KnowledgeRelation> knowledgeRelations = [];

  List<DocumentRecord> documents = [];

  List<KnowledgeCard> knowledgeCards = [];

  List<ContactRecord> contacts = [];

  List<OrganizationRecord> organizations = [];

  List<KnowledgeSuggestion> suggestions = [];

  List<DocumentRecord> documentsForSession(String sessionId) =>
      documents.where((d) => d.sessionId == sessionId).toList();

  List<KnowledgeSuggestion> get pendingSuggestions {
    final now = DateTime.now();
    return suggestions.where((s) {
      if (s.status == SuggestionStatus.pending) return true;
      if (s.status == SuggestionStatus.snoozed &&
          s.snoozedUntil != null &&
          s.snoozedUntil!.isBefore(now)) {
        return true;
      }
      return false;
    }).toList();
  }

  Future<int> runKnowledgeScan(String sessionId) async {
    final session = meetings.getSessionById(sessionId);
    if (session == null) return 0;

    final unicodeSlugRe = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
    String normalizeKey(String value) => value
        .trim()
        .toLowerCase()
        .replaceAll(unicodeSlugRe, '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');

    final existingKeys = <String>{
      ...suggestions.map((s) => s.dedupeKey),
      ...knowledgeCards.map((c) => 'memory:${normalizeKey(c.title)}'),
      ...contacts.map((c) => 'person:${normalizeKey(c.name)}'),
    };

    final candidates = aiRouter.scanForKnowledge(
      session: session,
      turns: meetings.turnsForSession(sessionId),
      existingDedupeKeys: existingKeys,
    );

    final now = DateTime.now();
    for (final c in candidates) {
      final suggestion = KnowledgeSuggestion(
        id: 'sug_${uuid.v4().substring(0, 8)}',
        entityType: c.entityType,
        category: c.category,
        title: c.title,
        detail: c.detail,
        rationale: c.rationale,
        sourceTitle: c.sourceTitle,
        sourceSessionId: c.sourceSessionId,
        sourceQuote: c.sourceQuote,
        projectId: session.projectId,
        dedupeKey: c.dedupeKey,
        createdAt: now,
      );
      await db.upsertSuggestion(suggestion);
      suggestions = [suggestion, ...suggestions];
    }

    if (candidates.isNotEmpty) {
      message(
        txf('Knowledge Scan staged {0} suggestion(s) in Review Inbox.', [
          candidates.length,
        ]),
      );
    } else {
      message(
        tx('Knowledge Scan complete — no new duplicate-free items found.'),
      );
    }
    return candidates.length;
  }

  Future<void> approveSuggestion(
    KnowledgeSuggestion suggestion, {
    String? editedTitle,
    String? editedDetail,
  }) async {
    final title = (editedTitle ?? suggestion.title).trim();
    final detail = (editedDetail ?? suggestion.detail).trim();
    final now = DateTime.now();

    if (suggestion.entityType == SuggestionEntityType.person) {
      final contact = ContactRecord(
        id: 'ct_${uuid.v4().substring(0, 8)}',
        name: title,
        notes: detail,
        createdAt: now,
      );
      await db.upsertContact(contact);
      contacts = [...contacts, contact]
        ..sort((a, b) => a.name.compareTo(b.name));
    } else if (suggestion.entityType == SuggestionEntityType.company) {
      final org = OrganizationRecord(
        id: 'org_${uuid.v4().substring(0, 8)}',
        name: title,
        notes: detail,
        createdAt: now,
      );
      await db.upsertOrganization(org);
      organizations = [...organizations, org]
        ..sort((a, b) => a.name.compareTo(b.name));
    } else {
      final cjkRe = RegExp(r'[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]');
      final keywords = title
          .toLowerCase()
          .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
          .where((w) => cjkRe.hasMatch(w) ? w.length >= 2 : w.length >= 4)
          .take(5)
          .toList();
      final card = KnowledgeCard(
        id: 'kc_${uuid.v4().substring(0, 8)}',
        title: title,
        body: detail,
        category: suggestion.category,
        keywords: keywords,
        projectId: suggestion.projectId,
        sourceSessionId: suggestion.sourceSessionId,
        sourceQuote: suggestion.sourceQuote,
        createdAt: now,
      );
      await db.upsertKnowledgeCard(card);
      knowledgeCards = [card, ...knowledgeCards];
    }

    final updated = suggestion.copyWith(
      title: title,
      detail: detail,
      status: SuggestionStatus.approved,
    );
    await db.upsertSuggestion(updated);
    suggestions = [
      for (final s in suggestions) s.id == updated.id ? updated : s,
    ];
    message(txf('Approved "{0}" into your local Knowledge base.', [title]));
  }

  Future<void> dismissSuggestion(KnowledgeSuggestion suggestion) async {
    final updated = suggestion.copyWith(status: SuggestionStatus.dismissed);
    await db.upsertSuggestion(updated);
    suggestions = [
      for (final s in suggestions) s.id == updated.id ? updated : s,
    ];
    notifyListeners();
  }

  Future<void> snoozeSuggestion(
    KnowledgeSuggestion suggestion, {
    Duration duration = const Duration(hours: 24),
  }) async {
    final updated = suggestion.copyWith(
      status: SuggestionStatus.snoozed,
      snoozedUntil: DateTime.now().add(duration),
    );
    await db.upsertSuggestion(updated);
    suggestions = [
      for (final s in suggestions) s.id == updated.id ? updated : s,
    ];
    notifyListeners();
  }

  Future<void> addKnowledgeCard({
    required String title,
    required String body,
    required KnowledgeCategory category,
    List<String> keywords = const [],
    String? projectId,
  }) async {
    final card = KnowledgeCard(
      id: 'kc_${uuid.v4().substring(0, 8)}',
      title: title.trim(),
      body: body.trim(),
      category: category,
      keywords: keywords,
      projectId: projectId,
      createdAt: DateTime.now(),
    );
    await db.upsertKnowledgeCard(card);
    knowledgeCards = [card, ...knowledgeCards];
    notifyListeners();
  }

  Future<void> addDocument({
    required String title,
    required String content,
    String fileType = 'md',
    String? projectId,
    String? sessionId,
  }) async {
    final doc = DocumentRecord(
      id: 'doc_${uuid.v4().substring(0, 8)}',
      title: title.trim(),
      fileType: fileType,
      content: content.trim(),
      projectId: projectId,
      sessionId: sessionId,
      createdAt: DateTime.now(),
    );
    await db.upsertDocument(doc);
    documents = [doc, ...documents];
    notifyListeners();
  }

  Future<void> addContact({
    required String name,
    String role = '',
    String company = '',
    String email = '',
    String notes = '',
  }) async {
    final contact = ContactRecord(
      id: 'ct_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      role: role.trim(),
      company: company.trim(),
      email: email.trim(),
      notes: notes.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertContact(contact);
    contacts = [...contacts, contact]..sort((a, b) => a.name.compareTo(b.name));
    notifyListeners();
  }

  Future<void> addOrganization({
    required String name,
    String industry = '',
    String website = '',
    String notes = '',
  }) async {
    final org = OrganizationRecord(
      id: 'org_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      industry: industry.trim(),
      website: website.trim(),
      notes: notes.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertOrganization(org);
    organizations = [...organizations, org]
      ..sort((a, b) => a.name.compareTo(b.name));
    notifyListeners();
  }

  ContactTimelineSummary timelineForContact(ContactRecord contact) {
    final turnsMap = {
      for (final s in meetings.activeSessions)
        s.id: meetings.turnsForSession(s.id),
    };
    return meetingPrep.buildContactTimeline(
      contact: contact,
      sessions: meetings.activeSessions,
      turnsBySession: turnsMap,
      actionItems: tasks.actionItems,
      knowledgeCards: knowledgeCards,
      calendarEvents: calendar.calendarEvents,
    );
  }

  Future<int> discoverContactsFromHistory() async {
    final allTurns = <TranscriptTurn>[
      for (final s in meetings.activeSessions)
        ...meetings.turnsForSession(s.id),
    ];
    final discovered = meetingPrep.discoverNewContacts(
      existingContacts: contacts,
      turns: allTurns,
      calendarEvents: calendar.calendarEvents,
    );
    for (final c in discovered) {
      await db.upsertContact(c);
    }
    if (discovered.isNotEmpty) {
      contacts = [...contacts, ...discovered];
      message(
        txf('Discovered {0} contact(s) from meetings & calendar.', [
          discovered.length,
        ]),
      );
    } else {
      message(
        tx('All meeting speakers and attendees are already in Contacts.'),
      );
    }
    return discovered.length;
  }

  Future<void> updateContact(ContactRecord updated) async {
    await db.upsertContact(updated);
    contacts = [for (final c in contacts) c.id == updated.id ? updated : c];
    notifyListeners();
  }

  Future<DocumentRecord?> ingestDocumentFromPath({
    required String filePath,
    String? sessionId,
    String? projectId,
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      final result = await documentIngest.ingestFile(
        filePath: filePath,
        projectId: projectId,
      );
      final doc = result.document;
      await db.upsertDocument(doc);
      await db.replaceDocumentChunks(doc.id, result.chunks);
      documents = [doc, ...documents.where((d) => d.id != doc.id)];
      documentChunks = [
        ...documentChunks.where((c) => c.documentId != doc.id),
        ...result.chunks,
      ];
      message(
        txf('Ingested "{0}" ({1} RAG chunk(s), {2} chars).', [
          doc.title,
          result.chunks.length,
          result.extractedCharCount,
        ]),
      );
      return doc;
    } catch (e) {
      message(txf('Document ingestion failed: {0}', [e]));
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<DocumentRecord> ingestDocumentText({
    required String fileName,
    required String text,
    String fileType = 'md',
    String? sessionId,
    String? projectId,
  }) async {
    final result = await documentIngest.ingestBytes(
      bytes: utf8.encode(text),
      fileName: fileName,
      title: fileName,
      fileType: fileType,
      projectId: projectId,
    );
    final doc = result.document;
    await db.upsertDocument(doc);
    await db.replaceDocumentChunks(doc.id, result.chunks);
    documents = [doc, ...documents.where((d) => d.id != doc.id)];
    documentChunks = [
      ...documentChunks.where((c) => c.documentId != doc.id),
      ...result.chunks,
    ];
    message(
      txf('Indexed "{0}" into {1} searchable chunk(s).', [
        fileName,
        result.chunks.length,
      ]),
    );
    return doc;
  }

  List<DocumentChunkRecord> searchDocumentChunks(
    String query, {
    int limit = 6,
  }) {
    return documentIngest.searchChunks(
      query: query,
      chunks: documentChunks,
      limit: limit,
    );
  }

  int chunkCountForDocument(String documentId) =>
      documentChunks.where((c) => c.documentId == documentId).length;

  Future<KnowledgeRelation> createKnowledgeRelation({
    required String sourceType,
    required String sourceId,
    required String sourceLabel,
    required String relationType,
    required String targetType,
    required String targetId,
    required String targetLabel,
    String note = '',
  }) async {
    final rel = KnowledgeRelation(
      id: 'rel_${uuid.v4().substring(0, 8)}',
      sourceType: sourceType,
      sourceId: sourceId,
      sourceLabel: sourceLabel,
      relationType: relationType,
      targetType: targetType,
      targetId: targetId,
      targetLabel: targetLabel,
      note: note.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertKnowledgeRelation(rel);
    knowledgeRelations = [rel, ...knowledgeRelations];
    message(
      txf('Linked "{0}" —[{1}]→ "{2}".', [
        sourceLabel,
        relationType,
        targetLabel,
      ]),
    );
    return rel;
  }

  Future<void> deleteKnowledgeRelation(String relationId) async {
    await db.deleteKnowledgeRelation(relationId);
    knowledgeRelations = knowledgeRelations
        .where((r) => r.id != relationId)
        .toList();
    message(tx('Removed knowledge relation.'));
  }

  Future<void> updateKnowledgeCardLifecycle({
    required String cardId,
    MemoryLifecycleStatus? lifecycleStatus,
    MemoryScope? scope,
    String? customCategoryId,
    double? confidence,
    bool? isPinned,
  }) async {
    final target = knowledgeCards.where((c) => c.id == cardId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(
      lifecycleStatus: lifecycleStatus ?? target.lifecycleStatus,
      scope: scope ?? target.scope,
      customCategoryId: customCategoryId ?? target.customCategoryId,
      confidence: confidence ?? target.confidence,
      isPinned: isPinned ?? target.isPinned,
    );
    await db.upsertKnowledgeCard(updated);
    knowledgeCards = [
      for (final c in knowledgeCards) c.id == cardId ? updated : c,
    ];
    message(txf('Updated memory "{0}".', [target.title]));
  }

  Future<MemoryCategoryRecord> createMemoryCategory({
    required String name,
    String colorHex = '#7C3AED',
    String description = '',
  }) async {
    final cat = MemoryCategoryRecord(
      id: 'mcat_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Category' : name.trim(),
      colorHex: colorHex,
      description: description.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertMemoryCategory(cat);
    memoryCategories = [cat, ...memoryCategories];
    message(txf('Created memory category "{0}".', [cat.name]));
    return cat;
  }

  Future<void> deleteMemoryCategory(String categoryId) async {
    await db.deleteMemoryCategory(categoryId);
    memoryCategories = memoryCategories
        .where((c) => c.id != categoryId)
        .toList();
    message(tx('Deleted memory category.'));
  }
}

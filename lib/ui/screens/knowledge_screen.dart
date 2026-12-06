import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class KnowledgeScreen extends StatelessWidget {
  const KnowledgeScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final pending = state.pendingSuggestions;

    return DefaultTabController(
      length: 8,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            decoration: BoxDecoration(
              color: c.surface,
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(strings.knowledgeTitle,
                        style: Theme.of(context).textTheme.headlineMedium),
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: () => _showAddCategoryDialog(context),
                      icon: const Icon(Icons.category_outlined, size: 17),
                      label: const Text('New Category'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => _showAddCardDialog(context),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('New Memory Card'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [
                    Tab(text: 'Review Inbox (${pending.length})'),
                    Tab(text: 'Memory Cards (${state.knowledgeCards.length})'),
                    Tab(text: 'Relations (${state.knowledgeRelations.length})'),
                    Tab(text: 'Briefs (${state.savedBriefs.length})'),
                    Tab(text: 'Documents (${state.documents.length})'),
                    Tab(text: 'People (${state.contacts.length})'),
                    Tab(text: 'Companies (${state.organizations.length})'),
                    Tab(text: 'Action Items (${state.actionItems.length})'),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                _buildReviewInbox(context, pending),
                _buildMemoryCards(context),
                _buildRelations(context),
                _buildBriefs(context),
                _buildDocuments(context),
                _buildPeople(context),
                _buildCompanies(context),
                _buildActionItems(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReviewInbox(
    BuildContext context,
    List<KnowledgeSuggestion> pending,
  ) {
    final c = context.vox;
    if (pending.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Review Inbox is clear. Run Knowledge Scan on any session to stage new memories, people, or companies.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(20),
      itemCount: pending.length,
      itemBuilder: (_, idx) {
        final s = pending[idx];
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${s.entityType.name.toUpperCase()} · ${s.category.label.toUpperCase()}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: c.accent,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'From: ${s.sourceTitle}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(s.title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(s.detail),
                if (s.sourceQuote.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.elevated,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '"${s.sourceQuote}"',
                      style: TextStyle(
                        fontStyle: FontStyle.italic,
                        fontSize: 12.5,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: state.isBusy
                          ? null
                          : () => state.approveSuggestion(s),
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Approve'),
                    ),
                    OutlinedButton.icon(
                      onPressed: state.isBusy
                          ? null
                          : () => _showEditApproveDialog(context, s),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit & Approve'),
                    ),
                    OutlinedButton.icon(
                      onPressed: state.isBusy
                          ? null
                          : () => state.snoozeSuggestion(s),
                      icon: const Icon(Icons.snooze_outlined, size: 16),
                      label: const Text('Snooze 24h'),
                    ),
                    TextButton(
                      onPressed: state.isBusy
                          ? null
                          : () => state.dismissSuggestion(s),
                      child: const Text('Dismiss'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showEditApproveDialog(
    BuildContext context,
    KnowledgeSuggestion s,
  ) async {
    final titleCtrl = TextEditingController(text: s.title);
    final detailCtrl = TextEditingController(text: s.detail);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Edit & Approve Suggestion'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: detailCtrl,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Detail'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final title = titleCtrl.text.trim();
                if (title.isEmpty) return;
                state.approveSuggestion(
                  s,
                  editedTitle: title,
                  editedDetail: detailCtrl.text.trim(),
                );
                Navigator.of(ctx).pop();
              },
              child: const Text('Approve'),
            ),
          ],
        ),
      );
    } finally {
      titleCtrl.dispose();
      detailCtrl.dispose();
    }
  }

  Widget _buildMemoryCards(BuildContext context) {
    final c = context.vox;
    final catMap = {for (final m in state.memoryCategories) m.id: m};
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (state.memoryCategories.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Text('Custom Categories:',
                  style: Theme.of(context).textTheme.bodySmall),
              ...state.memoryCategories.map(
                (cat) => InputChip(
                  label: Text(cat.name, style: const TextStyle(fontSize: 12)),
                  onDeleted: () => state.deleteMemoryCategory(cat.id),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (state.knowledgeCards.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No memory cards yet. Approve items in the Review Inbox or create a New Memory Card.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ...state.knowledgeCards.map((card) {
          final customCat = card.customCategoryId != null
              ? catMap[card.customCategoryId]
              : null;
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '${card.category.label.toUpperCase()} · ${card.lifecycleStatus.name.toUpperCase()} · ${card.scope.name}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: card.lifecycleStatus ==
                                  MemoryLifecycleStatus.outdated
                              ? c.taskRose
                              : c.accent,
                        ),
                      ),
                      if (customCat != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            customCat.name,
                            style: TextStyle(fontSize: 11, color: c.accent),
                          ),
                        ),
                      ],
                      const Spacer(),
                      IconButton(
                        tooltip: card.isPinned ? 'Unpin' : 'Pin memory',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          card.isPinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          size: 16,
                          color: card.isPinned ? c.accent : c.inkMuted,
                        ),
                        onPressed: () => state.updateKnowledgeCardLifecycle(
                          cardId: card.id,
                          isPinned: !card.isPinned,
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Lifecycle & scope',
                        icon: const Icon(Icons.more_horiz, size: 18),
                        onSelected: (val) {
                          if (val.startsWith('life:')) {
                            final st = MemoryLifecycleStatus.values.firstWhere(
                              (e) => e.name == val.substring(5),
                              orElse: () => card.lifecycleStatus,
                            );
                            state.updateKnowledgeCardLifecycle(
                              cardId: card.id,
                              lifecycleStatus: st,
                            );
                          } else if (val.startsWith('scope:')) {
                            final sc = MemoryScope.values.firstWhere(
                              (e) => e.name == val.substring(6),
                              orElse: () => card.scope,
                            );
                            state.updateKnowledgeCardLifecycle(
                              cardId: card.id,
                              scope: sc,
                            );
                          } else if (val.startsWith('cat:')) {
                            state.updateKnowledgeCardLifecycle(
                              cardId: card.id,
                              customCategoryId: val.substring(4),
                            );
                          }
                        },
                        itemBuilder: (_) => [
                          ...MemoryLifecycleStatus.values.map(
                            (st) => PopupMenuItem(
                              value: 'life:${st.name}',
                              child: Text('Status: ${st.name}'),
                            ),
                          ),
                          const PopupMenuDivider(),
                          ...MemoryScope.values.map(
                            (sc) => PopupMenuItem(
                              value: 'scope:${sc.name}',
                              child: Text('Scope: ${sc.name}'),
                            ),
                          ),
                          if (state.memoryCategories.isNotEmpty) ...[
                            const PopupMenuDivider(),
                            ...state.memoryCategories.map(
                              (cat) => PopupMenuItem(
                                value: 'cat:${cat.id}',
                                child: Text('Category: ${cat.name}'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(card.title,
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(card.body),
                  if (card.keywords.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: card.keywords
                          .take(6)
                          .map((k) => Text('#$k',
                              style: Theme.of(context).textTheme.bodySmall))
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildRelations(BuildContext context) {
    final c = context.vox;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Text('Knowledge Graph Relations',
                style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            FilledButton.icon(
              onPressed: () => _showAddRelationDialog(context),
              icon: const Icon(Icons.account_tree_outlined, size: 17),
              label: const Text('New Relation'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.knowledgeRelations.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No relations yet. Connect memories, people, companies, and sessions into an explicit knowledge graph.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...state.knowledgeRelations.map(
            (rel) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: Icon(Icons.hub_outlined, color: c.accent),
                title: Text(
                  '${rel.sourceLabel}  —[${rel.relationType}]→  ${rel.targetLabel}',
                ),
                subtitle: Text(
                  '${rel.sourceType} → ${rel.targetType}${rel.note.isNotEmpty ? ' · ${rel.note}' : ''}',
                ),
                trailing: IconButton(
                  tooltip: 'Remove relation',
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => state.deleteKnowledgeRelation(rel.id),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBriefs(BuildContext context) {
    final c = context.vox;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Saved Briefs & Custom Presets',
                style: Theme.of(context).textTheme.titleLarge),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _showAddBriefPresetDialog(context),
                  icon: const Icon(Icons.tune_rounded, size: 17),
                  label: const Text('New Preset'),
                ),
                FilledButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => state.generateAndSaveBrief(
                            presetId: state.customBriefPresets.firstOrNull?.id ??
                                'daily-brief',
                            title:
                                'Workspace Brief (${DateTime.now().toIso8601String().substring(0, 10)})',
                          ),
                  icon: const Icon(Icons.auto_awesome, size: 17),
                  label: const Text('Generate Brief'),
                ),
              ],
            ),
          ],
        ),
        if (state.customBriefPresets.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: state.customBriefPresets
                .map(
                  (preset) => InputChip(
                    avatar: Icon(Icons.summarize_outlined,
                        size: 15, color: c.accent),
                    label: Text(preset.name),
                    onPressed: state.isBusy
                        ? null
                        : () => state.generateAndSaveBrief(
                              presetId: preset.id,
                              title: preset.name,
                              scope: preset.scope,
                            ),
                    onDeleted: () => state.deleteCustomBriefPreset(preset.id),
                  ),
                )
                .toList(),
          ),
        ],
        const SizedBox(height: 14),
        if (state.savedBriefs.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No saved briefs yet. Click Generate Brief or run a custom brief preset.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...state.savedBriefs.map(
            (b) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(b.title,
                              style: Theme.of(context).textTheme.titleMedium),
                        ),
                        Text(
                          b.scope.toUpperCase(),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: c.accent,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete brief',
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () => state.deleteSavedBrief(b.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SelectableText(b.content),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showAddCategoryDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('New Custom Memory Category'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Category name',
                      hintText: 'e.g. Architecture Decisions',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isNotEmpty) {
                  state.createMemoryCategory(
                    name: nameCtrl.text.trim(),
                    description: descCtrl.text.trim(),
                  );
                }
                Navigator.of(ctx).pop();
              },
              child: const Text('Create'),
            ),
          ],
        ),
      );
    } finally {
      nameCtrl.dispose();
      descCtrl.dispose();
    }
  }

  Future<void> _showAddRelationDialog(BuildContext context) async {
    final srcCtrl = TextEditingController(
      text: state.knowledgeCards.firstOrNull?.title ?? '',
    );
    final tgtCtrl = TextEditingController(
      text: state.contacts.firstOrNull?.name ??
          state.organizations.firstOrNull?.name ??
          '',
    );
    final noteCtrl = TextEditingController();
    var srcType = 'memory';
    var relType = 'relates_to';
    var tgtType = 'person';

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => AlertDialog(
            title: const Text('Create Knowledge Relation'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: srcType,
                      decoration:
                          const InputDecoration(labelText: 'Source type'),
                      items: const [
                        'memory',
                        'person',
                        'organization',
                        'session',
                        'note',
                        'topic'
                      ]
                          .map(
                              (e) => DropdownMenuItem(value: e, child: Text(e)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModal(() => srcType = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: srcCtrl,
                      decoration:
                          const InputDecoration(labelText: 'Source entity'),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: relType,
                      decoration: const InputDecoration(labelText: 'Relation'),
                      items: const [
                        'relates_to',
                        'mentions',
                        'works_at',
                        'decides',
                        'blocks',
                        'supersedes',
                        'owned_by',
                      ]
                          .map(
                              (e) => DropdownMenuItem(value: e, child: Text(e)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModal(() => relType = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: tgtType,
                      decoration:
                          const InputDecoration(labelText: 'Target type'),
                      items: const [
                        'person',
                        'organization',
                        'memory',
                        'session',
                        'note',
                        'topic'
                      ]
                          .map(
                              (e) => DropdownMenuItem(value: e, child: Text(e)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModal(() => tgtType = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: tgtCtrl,
                      decoration:
                          const InputDecoration(labelText: 'Target entity'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: noteCtrl,
                      decoration:
                          const InputDecoration(labelText: 'Optional note'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (srcCtrl.text.trim().isNotEmpty &&
                      tgtCtrl.text.trim().isNotEmpty) {
                    state.createKnowledgeRelation(
                      sourceType: srcType,
                      sourceId: srcCtrl.text.trim().toLowerCase(),
                      sourceLabel: srcCtrl.text.trim(),
                      relationType: relType,
                      targetType: tgtType,
                      targetId: tgtCtrl.text.trim().toLowerCase(),
                      targetLabel: tgtCtrl.text.trim(),
                      note: noteCtrl.text.trim(),
                    );
                  }
                  Navigator.of(ctx).pop();
                },
                child: const Text('Link'),
              ),
            ],
          ),
        ),
      );
    } finally {
      srcCtrl.dispose();
      tgtCtrl.dispose();
      noteCtrl.dispose();
    }
  }

  Future<void> _showAddBriefPresetDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final promptCtrl = TextEditingController(
      text:
          'Summarize key decisions, blockers, and next week action items across all workspace sessions.',
    );
    var scope = 'workspace';
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => AlertDialog(
            title: const Text('New Custom Brief Preset'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Preset name',
                        hintText: 'e.g. Friday Leadership Rollup',
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: scope,
                      decoration: const InputDecoration(labelText: 'Scope'),
                      items: const [
                        'daily',
                        'weekly',
                        'pre_meeting',
                        'workspace',
                        'project'
                      ]
                          .map(
                              (e) => DropdownMenuItem(value: e, child: Text(e)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModal(() => scope = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: promptCtrl,
                      minLines: 3,
                      maxLines: 6,
                      decoration:
                          const InputDecoration(labelText: 'Prompt template'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (nameCtrl.text.trim().isNotEmpty &&
                      promptCtrl.text.trim().isNotEmpty) {
                    state.saveCustomBriefPreset(
                      name: nameCtrl.text.trim(),
                      scope: scope,
                      promptTemplate: promptCtrl.text.trim(),
                    );
                  }
                  Navigator.of(ctx).pop();
                },
                child: const Text('Save Preset'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      promptCtrl.dispose();
    }
  }

  Widget _buildDocuments(BuildContext context) {
    final c = context.vox;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Ingested Documents (${state.documents.length}) · ${state.documentChunks.length} RAG Chunks',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _showChunkRagSearchDialog(context),
                  icon: const Icon(Icons.manage_search_rounded, size: 16),
                  label: const Text('Search Chunks'),
                ),
                FilledButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => _showIngestDocumentDialog(context),
                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                  label: const Text('Ingest PDF / DOCX / MD'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.documents.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No documents ingested yet. Import PDF, DOCX, Markdown, TXT, CSV, or JSON files for local chunk-level RAG search.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...state.documents.map((doc) {
            final chunks = state.chunkCountForDocument(doc.id);
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: Icon(Icons.description_outlined, color: c.accent),
                title: Text(doc.title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(doc.content,
                    maxLines: 3, overflow: TextOverflow.ellipsis),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(doc.fileType.toUpperCase(),
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 11.5)),
                    if (chunks > 0)
                      Text('$chunks chunk(s)',
                          style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _showIngestDocumentDialog(BuildContext context) async {
    final pathCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final textCtrl = TextEditingController();
    String? pendingPath;
    String? pendingName;
    String? pendingText;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ingest Document for Local RAG'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Provide a local file path (.pdf, .docx, .md, .txt, .csv, .json) or paste raw text directly.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pathCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Local file path (optional)',
                      hintText: '/path/to/spec.pdf or /path/to/brief.docx',
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Divider(),
                  const SizedBox(height: 6),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Or paste document title',
                      hintText: 'Q3 Architecture Spec.md',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: textCtrl,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Pasted text content',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final path = pathCtrl.text.trim();
                final name = nameCtrl.text.trim();
                final text = textCtrl.text.trim();
                if (path.isNotEmpty) {
                  pendingPath = path;
                  Navigator.pop(ctx);
                } else if (name.isNotEmpty && text.isNotEmpty) {
                  pendingName = name;
                  pendingText = text;
                  Navigator.pop(ctx);
                }
              },
              child: const Text('Ingest & Chunk'),
            ),
          ],
        ),
      );
    } finally {
      pathCtrl.dispose();
      nameCtrl.dispose();
      textCtrl.dispose();
    }
    if (pendingPath != null) {
      await state.ingestDocumentFromPath(filePath: pendingPath!);
    } else if (pendingName != null && pendingText != null) {
      await state.ingestDocumentText(
        fileName: pendingName!,
        text: pendingText!,
      );
    }
  }

  Future<void> _showChunkRagSearchDialog(BuildContext context) async {
    final queryCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final matches = queryCtrl.text.trim().isEmpty
                ? const <DocumentChunkRecord>[]
                : state.searchDocumentChunks(queryCtrl.text.trim(), limit: 8);
            return AlertDialog(
              title: const Text('Document Chunk RAG Search'),
              content: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 560, maxHeight: 400),
                child: Column(
                  children: [
                    TextField(
                      controller: queryCtrl,
                      autofocus: true,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 18),
                        hintText: 'Search ingested PDF/DOCX/MD chunks...',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: matches.isEmpty
                          ? Center(
                              child: Text(
                                queryCtrl.text.trim().isEmpty
                                    ? 'Type a query to score chunks by BM25-style keyword relevance.'
                                    : 'No matching chunks found.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            )
                          : ListView.builder(
                              itemCount: matches.length,
                              itemBuilder: (_, i) {
                                final chunk = matches[i];
                                final docTitle = state.documents
                                        .where((d) => d.id == chunk.documentId)
                                        .firstOrNull
                                        ?.title ??
                                    chunk.documentId;
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    title: Text(
                                      '$docTitle · chunk #${chunk.chunkIndex + 1} (${chunk.tokenEstimate} tok)',
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    subtitle: Text(
                                      chunk.content,
                                      maxLines: 4,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      queryCtrl.dispose();
    }
  }

  Widget _buildPeople(BuildContext context) {
    final c = context.vox;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Contacts & Meeting History (${state.contacts.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => state.discoverContactsFromHistory(),
                  icon: const Icon(Icons.person_search_outlined, size: 16),
                  label: const Text('Auto-Discover'),
                ),
                FilledButton.icon(
                  onPressed: () => _showAddContactDialog(context),
                  icon: const Icon(Icons.person_add_outlined, size: 16),
                  label: const Text('Add Contact'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.contacts.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No contacts yet. Click "Auto-Discover" to extract speakers and calendar attendees into Contacts.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...state.contacts.map((person) {
            final tl = state.timelineForContact(person);
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                onTap: () => _showContactTimelineDialog(context, person),
                leading: CircleAvatar(
                  backgroundColor: c.accentSoft,
                  foregroundColor: c.accent,
                  child: Text(
                    person.name.isNotEmpty
                        ? person.name[0].toUpperCase()
                        : '?',
                  ),
                ),
                title: Text(person.name,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  [
                    person.role,
                    person.company,
                    person.email,
                    if (tl.sessions.isNotEmpty)
                      '${tl.sessions.length} meeting(s)',
                    if (tl.openActionItems.isNotEmpty)
                      '${tl.openActionItems.length} open item(s)',
                  ].where((e) => e.isNotEmpty).join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _showAddContactDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final roleCtrl = TextEditingController();
    final companyCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Add Contact'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Full Name'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: emailCtrl,
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: roleCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Role / Title'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: companyCtrl,
                    decoration: const InputDecoration(labelText: 'Company'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await state.addContact(
                  name: nameCtrl.text.trim(),
                  email: emailCtrl.text.trim(),
                  role: roleCtrl.text.trim(),
                  company: companyCtrl.text.trim(),
                  notes: notesCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      nameCtrl.dispose();
      emailCtrl.dispose();
      roleCtrl.dispose();
      companyCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  void _showContactTimelineDialog(
    BuildContext context,
    ContactRecord person,
  ) {
    final tl = state.timelineForContact(person);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${person.name} — Meeting History'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 440),
          child: SizedBox(
            width: 560,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (person.role.isNotEmpty ||
                    person.company.isNotEmpty ||
                    person.email.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      [person.role, person.company, person.email]
                          .where((e) => e.isNotEmpty)
                          .join(' · '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                Text('Open Action Items (${tl.openActionItems.length})',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                if (tl.openActionItems.isEmpty)
                  Text('No open action items.',
                      style: Theme.of(context).textTheme.bodySmall)
                else
                  ...tl.openActionItems.map((it) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.check_box_outline_blank,
                            size: 16),
                        title: Text(it.title,
                            style: const TextStyle(fontSize: 13)),
                        subtitle: Text('${it.kind.label} · ${it.owner}'),
                      )),
                const Divider(height: 22),
                Text('Past Meetings (${tl.sessions.length})',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                if (tl.sessions.isEmpty)
                  Text('No linked sessions yet.',
                      style: Theme.of(context).textTheme.bodySmall)
                else
                  ...tl.sessions.map((s) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading:
                            const Icon(Icons.graphic_eq_rounded, size: 16),
                        title: Text(s.title,
                            style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                          (s.summary?.overview ?? '').isNotEmpty
                              ? s.summary!.overview
                              : s.durationLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          state.openSessionDetail(s.id);
                        },
                      )),
                if (tl.upcomingEvents.isNotEmpty) ...[
                  const Divider(height: 22),
                  Text('Upcoming Meetings (${tl.upcomingEvents.length})',
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  ...tl.upcomingEvents.map((e) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event_outlined, size: 16),
                        title: Text(e.title,
                            style: const TextStyle(fontSize: 13)),
                        subtitle: Text(e.location),
                      )),
                ],
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildCompanies(BuildContext context) {
    if (state.organizations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No companies tracked yet. Run Knowledge Scan on a session to extract organizations.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(20),
      itemCount: state.organizations.length,
      itemBuilder: (_, idx) {
        final org = state.organizations[idx];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: const Icon(Icons.business_outlined),
            title: Text(org.name,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              [org.industry, org.notes].where((e) => e.isNotEmpty).join(' · '),
            ),
            trailing: org.website.isNotEmpty ? Text(org.website) : null,
          ),
        );
      },
    );
  }

  Widget _buildActionItems(BuildContext context) {
    if (state.actionItems.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No action items captured yet. Summarize a session or run Knowledge Scan to populate follow-ups.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(20),
      itemCount: state.actionItems.length,
      itemBuilder: (_, idx) {
        final item = state.actionItems[idx];
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: CheckboxListTile(
            value: item.isDone,
            onChanged: (_) => state.toggleActionItemDone(item),
            title: Text(item.title),
            subtitle: Text(
              '${item.kind.label}${item.owner.isNotEmpty ? ' · ${item.owner}' : ''}${item.answer.isNotEmpty ? ' · Answer: ${item.answer}' : ''}',
            ),
          ),
        );
      },
    );
  }

  Future<void> _showAddCardDialog(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    var category = KnowledgeCategory.fact;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('New Memory Card'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<KnowledgeCategory>(
                      initialValue: category,
                      items: KnowledgeCategory.values
                          .map((k) =>
                              DropdownMenuItem(value: k, child: Text(k.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => category = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(labelText: 'Title'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: bodyCtrl,
                      maxLines: 4,
                      decoration: const InputDecoration(labelText: 'Content'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  if (titleCtrl.text.trim().isNotEmpty) {
                    state.addKnowledgeCard(
                      title: titleCtrl.text.trim(),
                      body: bodyCtrl.text.trim(),
                      category: category,
                    );
                  }
                  Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      titleCtrl.dispose();
      bodyCtrl.dispose();
    }
  }
}

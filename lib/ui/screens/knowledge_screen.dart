import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

class KnowledgeScreen extends StatefulWidget {
  const KnowledgeScreen({super.key, required this.state});

  final AppState state;

  @override
  State<KnowledgeScreen> createState() => _KnowledgeScreenState();
}

class _KnowledgeScreenState extends State<KnowledgeScreen> {
  int _tabIndex = 0;
  KnowledgeCategory? _categoryFilter;

  AppState get state => widget.state;

  static Color _categoryColor(KnowledgeCategory category) {
    final palette = VbColorToken.palette;
    return palette[category.index % palette.length].color;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final pending = state.pendingSuggestions;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
              decoration: BoxDecoration(
                color: c.surface,
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VbPageHeader(
                    title: strings.knowledgeTitle,
                    subtitle:
                        'Review extracted facts, curate memory cards, connect entities, search ingested documents, and track people and follow-ups.',
                    icon: Icons.hub_outlined,
                    actions: [
                      VbButton(
                        label: 'New Category',
                        icon: Icons.category_outlined,
                        variant: VbButtonVariant.outline,
                        size: VbButtonSize.sm,
                        onPressed: () => _showAddCategoryDialog(context),
                      ),
                      VbButton(
                        label: 'New Memory Card',
                        icon: Icons.add_rounded,
                        variant: VbButtonVariant.primary,
                        size: VbButtonSize.sm,
                        onPressed: () => _showAddCardDialog(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: VbSegmentedControl<int>(
                      value: _tabIndex,
                      onChanged: (v) => setState(() => _tabIndex = v),
                      compact: true,
                      options: [
                        VbSegmentOption(
                          value: 0,
                          label: 'Review Inbox',
                          badge: '${pending.length}',
                        ),
                        VbSegmentOption(
                          value: 1,
                          label: 'Memory Cards',
                          badge: '${state.knowledgeCards.length}',
                        ),
                        VbSegmentOption(
                          value: 2,
                          label: 'Relations',
                          badge: '${state.knowledgeRelations.length}',
                        ),
                        VbSegmentOption(
                          value: 3,
                          label: 'Briefs',
                          badge: '${state.savedBriefs.length}',
                        ),
                        VbSegmentOption(
                          value: 4,
                          label: 'Documents',
                          badge: '${state.documents.length}',
                        ),
                        VbSegmentOption(
                          value: 5,
                          label: 'People',
                          badge: '${state.contacts.length}',
                        ),
                        VbSegmentOption(
                          value: 6,
                          label: 'Companies',
                          badge: '${state.organizations.length}',
                        ),
                        VbSegmentOption(
                          value: 7,
                          label: 'Action Items',
                          badge: '${state.actionItems.length}',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: switch (_tabIndex) {
                0 => _buildReviewInbox(context, pending),
                1 => _buildMemoryCards(context),
                2 => _buildRelations(context),
                3 => _buildBriefs(context),
                4 => _buildDocuments(context),
                5 => _buildPeople(context),
                6 => _buildCompanies(context),
                _ => _buildActionItems(context),
              },
            ),
          ],
        ),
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
          child: VbEmptyState(
            icon: Icons.inbox_outlined,
            title: 'Review Inbox is clear',
            subtitle:
                'Run Knowledge Scan on any session to stage new memories, people, or companies.',
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(24),
      itemCount: pending.length,
      itemBuilder: (_, idx) {
        final s = pending[idx];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: VbCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    VbStatusBadge(
                      label:
                          '${s.entityType.name.toUpperCase()} · ${s.category.label.toUpperCase()}',
                      tone: VbTone.accent,
                      compact: true,
                    ),
                    Text(
                      'From: ${s.sourceTitle}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(s.title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(s.detail),
                if (s.sourceQuote.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.elevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: c.border),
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
                    VbButton(
                      label: 'Approve',
                      icon: Icons.check_rounded,
                      variant: VbButtonVariant.primary,
                      size: VbButtonSize.sm,
                      onPressed: state.isBusy
                          ? null
                          : () => state.approveSuggestion(s),
                    ),
                    VbButton(
                      label: 'Edit & Approve',
                      icon: Icons.edit_outlined,
                      variant: VbButtonVariant.outline,
                      size: VbButtonSize.sm,
                      onPressed: state.isBusy
                          ? null
                          : () => _showEditApproveDialog(context, s),
                    ),
                    VbButton(
                      label: 'Snooze 24h',
                      icon: Icons.snooze_outlined,
                      variant: VbButtonVariant.outline,
                      size: VbButtonSize.sm,
                      onPressed: state.isBusy
                          ? null
                          : () => state.snoozeSuggestion(s),
                    ),
                    VbButton(
                      label: 'Dismiss',
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.sm,
                      onPressed: state.isBusy
                          ? null
                          : () => state.dismissSuggestion(s),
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
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => VbModalFrame(
          title: 'Edit & Approve Suggestion',
          icon: Icons.edit_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbInput(
                controller: titleCtrl,
                label: 'Title',
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: detailCtrl,
                label: 'Detail',
                minLines: 3,
                maxLines: 5,
              ),
            ],
          ),
          footer: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.sm,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              VbButton(
                label: 'Approve',
                variant: VbButtonVariant.primary,
                size: VbButtonSize.sm,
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
              ),
            ],
          ),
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
    final allCards = state.knowledgeCards;
    final countsByCategory = <KnowledgeCategory, int>{};
    for (final card in allCards) {
      countsByCategory[card.category] =
          (countsByCategory[card.category] ?? 0) + 1;
    }
    final filteredCards = _categoryFilter == null
        ? allCards
        : allCards.where((card) => card.category == _categoryFilter).toList();
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            VbChip(
              label: 'All (${allCards.length})',
              selected: _categoryFilter == null,
              compact: true,
              onTap: () => setState(() => _categoryFilter = null),
            ),
            for (final category in KnowledgeCategory.values)
              if ((countsByCategory[category] ?? 0) > 0 ||
                  _categoryFilter == category)
                VbTopicChip(
                  label: category.label,
                  colorHex: VbColorToken
                      .palette[category.index % VbColorToken.palette.length]
                      .hex,
                  count: countsByCategory[category] ?? 0,
                  selected: _categoryFilter == category,
                  onTap: () => setState(() {
                    _categoryFilter =
                        _categoryFilter == category ? null : category;
                  }),
                ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.memoryCategories.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Custom Categories:',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              ...state.memoryCategories.map(
                (cat) => VbChip(
                  label: cat.name,
                  compact: true,
                  onDelete: () => state.deleteMemoryCategory(cat.id),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        if (filteredCards.isEmpty)
          VbEmptyState(
            icon: Icons.auto_stories_outlined,
            title: _categoryFilter == null
                ? 'No memory cards yet'
                : 'No ${_categoryFilter!.label} memories yet',
            subtitle:
                'Approve items in the Review Inbox or create a New Memory Card.',
            action: VbButton(
              label: 'New Memory Card',
              icon: Icons.add_rounded,
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => _showAddCardDialog(context),
            ),
          ),
        ...filteredCards.map((card) {
          final customCat = card.customCategoryId != null
              ? catMap[card.customCategoryId]
              : null;
          final isOutdated =
              card.lifecycleStatus == MemoryLifecycleStatus.outdated;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: VbCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            VbColorDot(
                              color: _categoryColor(card.category),
                              size: 9,
                            ),
                            VbStatusBadge(
                              label:
                                  '${card.category.label.toUpperCase()} · ${card.lifecycleStatus.name.toUpperCase()} · ${card.scope.name}',
                              tone: isOutdated ? VbTone.danger : VbTone.accent,
                              compact: true,
                            ),
                            if (customCat != null)
                              VbStatusBadge(
                                label: customCat.name,
                                tone: VbTone.neutral,
                                compact: true,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      VbIconButton(
                        tooltip: card.isPinned ? 'Unpin' : 'Pin memory',
                        icon: card.isPinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        size: 30,
                        iconSize: 16,
                        color: card.isPinned ? c.accent : c.inkMuted,
                        onPressed: () => state.updateKnowledgeCardLifecycle(
                          cardId: card.id,
                          isPinned: !card.isPinned,
                        ),
                      ),
                      const SizedBox(width: 4),
                      VbMenuButton<String>(
                        tooltip: 'Lifecycle & scope',
                        size: 30,
                        iconSize: 17,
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
                        items: [
                          ...MemoryLifecycleStatus.values.map(
                            (st) => VbMenuItem(
                              value: 'life:${st.name}',
                              label: 'Status: ${st.name}',
                            ),
                          ),
                          ...MemoryScope.values.indexed.map(
                            (entry) => VbMenuItem(
                              value: 'scope:${entry.$2.name}',
                              label: 'Scope: ${entry.$2.name}',
                              dividerBefore: entry.$1 == 0,
                            ),
                          ),
                          ...state.memoryCategories.indexed.map(
                            (entry) => VbMenuItem(
                              value: 'cat:${entry.$2.id}',
                              label: 'Category: ${entry.$2.name}',
                              dividerBefore: entry.$1 == 0,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    card.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(card.body),
                  if (card.keywords.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: card.keywords
                          .take(6)
                          .map((k) => VbChip(label: '#$k', compact: true))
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
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Knowledge Graph Relations',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            VbButton(
              label: 'New Relation',
              icon: Icons.account_tree_outlined,
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => _showAddRelationDialog(context),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (state.knowledgeRelations.isEmpty)
          VbEmptyState(
            icon: Icons.hub_outlined,
            title: 'No relations yet',
            subtitle:
                'Connect memories, people, companies, and sessions into an explicit knowledge graph.',
            action: VbButton(
              label: 'New Relation',
              icon: Icons.add_rounded,
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => _showAddRelationDialog(context),
            ),
          )
        else
          ...state.knowledgeRelations.map(
            (rel) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: VbCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(Icons.hub_outlined, color: c.accent, size: 17),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${rel.sourceLabel}  —[${rel.relationType}]→  ${rel.targetLabel}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${rel.sourceType} → ${rel.targetType}${rel.note.isNotEmpty ? ' · ${rel.note}' : ''}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    VbIconButton(
                      tooltip: 'Remove relation',
                      icon: Icons.delete_outline,
                      size: 32,
                      iconSize: 17,
                      onPressed: () => state.deleteKnowledgeRelation(rel.id),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBriefs(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Saved Briefs & Custom Presets',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                VbButton(
                  label: 'New Preset',
                  icon: Icons.tune_rounded,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: () => _showAddBriefPresetDialog(context),
                ),
                VbButton(
                  label: 'Generate Brief',
                  icon: Icons.auto_awesome,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: state.isBusy
                      ? null
                      : () => state.generateAndSaveBrief(
                            presetId: state.customBriefPresets.firstOrNull?.id ??
                                'daily-brief',
                            title:
                                'Workspace Brief (${DateTime.now().toIso8601String().substring(0, 10)})',
                          ),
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
                  (preset) => VbChip(
                    icon: Icons.summarize_outlined,
                    label: preset.name,
                    onTap: state.isBusy
                        ? null
                        : () => state.generateAndSaveBrief(
                              presetId: preset.id,
                              title: preset.name,
                              scope: preset.scope,
                            ),
                    onDelete: () => state.deleteCustomBriefPreset(preset.id),
                  ),
                )
                .toList(),
          ),
        ],
        const SizedBox(height: 14),
        if (state.savedBriefs.isEmpty)
          VbEmptyState(
            icon: Icons.summarize_outlined,
            title: 'No saved briefs yet',
            subtitle:
                'Click Generate Brief or run a custom brief preset to archive summaries here.',
          )
        else
          ...state.savedBriefs.map(
            (b) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: VbCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            b.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(width: 8),
                        VbStatusBadge(
                          label: b.scope.toUpperCase(),
                          tone: VbTone.accent,
                          compact: true,
                        ),
                        const SizedBox(width: 6),
                        VbIconButton(
                          tooltip: 'Delete brief',
                          icon: Icons.delete_outline,
                          size: 30,
                          iconSize: 17,
                          onPressed: () => state.deleteSavedBrief(b.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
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
      await VbModal.show<void>(
        context,
        maxWidth: 440,
        builder: (ctx) => VbModalFrame(
          title: 'New Custom Memory Category',
          icon: Icons.category_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbInput(
                controller: nameCtrl,
                label: 'Category name',
                hint: 'e.g. Architecture Decisions',
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: descCtrl,
                label: 'Description',
                hint: 'What belongs in this category',
              ),
            ],
          ),
          footer: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.sm,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              VbButton(
                label: 'Create',
                variant: VbButtonVariant.primary,
                size: VbButtonSize.sm,
                onPressed: () {
                  if (nameCtrl.text.trim().isNotEmpty) {
                    state.createMemoryCategory(
                      name: nameCtrl.text.trim(),
                      description: descCtrl.text.trim(),
                    );
                  }
                  Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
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

    const entityTypes = [
      'memory',
      'person',
      'organization',
      'session',
      'note',
      'topic',
    ];
    const relTypes = [
      'relates_to',
      'mentions',
      'works_at',
      'decides',
      'blocks',
      'supersedes',
      'owned_by',
    ];

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: 'Create Knowledge Relation',
            icon: Icons.account_tree_outlined,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Source type', style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                VbSelect<String>(
                  value: srcType,
                  fullWidth: true,
                  title: 'Source Type',
                  options: entityTypes
                      .map((e) => VbSelectOption(value: e, label: e))
                      .toList(),
                  onChanged: (v) => setModal(() => srcType = v),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: srcCtrl,
                  label: 'Source entity',
                ),
                const SizedBox(height: 10),
                Text('Relation', style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                VbSelect<String>(
                  value: relType,
                  fullWidth: true,
                  title: 'Relation Type',
                  options: relTypes
                      .map((e) => VbSelectOption(value: e, label: e))
                      .toList(),
                  onChanged: (v) => setModal(() => relType = v),
                ),
                const SizedBox(height: 10),
                Text('Target type', style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                VbSelect<String>(
                  value: tgtType,
                  fullWidth: true,
                  title: 'Target Type',
                  options: const [
                    'person',
                    'organization',
                    'memory',
                    'session',
                    'note',
                    'topic',
                  ].map((e) => VbSelectOption(value: e, label: e)).toList(),
                  onChanged: (v) => setModal(() => tgtType = v),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: tgtCtrl,
                  label: 'Target entity',
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: noteCtrl,
                  label: 'Optional note',
                ),
              ],
            ),
            footer: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                VbButton(
                  label: 'Cancel',
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                VbButton(
                  label: 'Link',
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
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
                ),
              ],
            ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: 'New Custom Brief Preset',
            icon: Icons.tune_rounded,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VbInput(
                  controller: nameCtrl,
                  label: 'Preset name',
                  hint: 'e.g. Friday Leadership Rollup',
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                Text('Scope', style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                VbSelect<String>(
                  value: scope,
                  fullWidth: true,
                  title: 'Brief Scope',
                  options: const [
                    'daily',
                    'weekly',
                    'pre_meeting',
                    'workspace',
                    'project',
                  ].map((e) => VbSelectOption(value: e, label: e)).toList(),
                  onChanged: (v) => setModal(() => scope = v),
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: promptCtrl,
                  label: 'Prompt template',
                  minLines: 3,
                  maxLines: 6,
                ),
              ],
            ),
            footer: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                VbButton(
                  label: 'Cancel',
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                VbButton(
                  label: 'Save Preset',
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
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
                ),
              ],
            ),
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
      padding: const EdgeInsets.all(24),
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
              runSpacing: 8,
              children: [
                VbButton(
                  label: 'Search Chunks',
                  icon: Icons.manage_search_rounded,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: () => _showChunkRagSearchDialog(context),
                ),
                VbButton(
                  label: 'Ingest PDF / DOCX / MD',
                  icon: Icons.upload_file_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: state.isBusy
                      ? null
                      : () => _showIngestDocumentDialog(context),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (state.documents.isEmpty)
          VbEmptyState(
            icon: Icons.description_outlined,
            title: 'No documents ingested yet',
            subtitle:
                'Import PDF, DOCX, Markdown, TXT, CSV, or JSON files for local chunk-level RAG search.',
            action: VbButton(
              label: 'Ingest Document',
              icon: Icons.upload_file_rounded,
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: state.isBusy
                  ? null
                  : () => _showIngestDocumentDialog(context),
            ),
          )
        else
          ...state.documents.map((doc) {
            final chunks = state.chunkCountForDocument(doc.id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: VbCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.description_outlined,
                        color: c.accent,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                doc.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              VbStatusBadge(
                                label: doc.fileType.toUpperCase(),
                                tone: VbTone.neutral,
                                compact: true,
                              ),
                              if (chunks > 0)
                                VbStatusBadge(
                                  label: '$chunks chunk(s)',
                                  tone: VbTone.accent,
                                  compact: true,
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            doc.content,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => VbModalFrame(
          title: 'Ingest Document for Local RAG',
          subtitle:
              'Provide a local file path (.pdf, .docx, .md, .txt, .csv, .json) or paste raw text directly.',
          icon: Icons.upload_file_rounded,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbInput(
                controller: pathCtrl,
                label: 'Local file path (optional)',
                hint: '/path/to/spec.pdf or /path/to/brief.docx',
              ),
              const SizedBox(height: 14),
              const Divider(),
              const SizedBox(height: 10),
              VbInput(
                controller: nameCtrl,
                label: 'Or paste document title',
                hint: 'Q3 Architecture Spec.md',
              ),
              const SizedBox(height: 10),
              VbInput(
                controller: textCtrl,
                label: 'Pasted text content',
                minLines: 4,
                maxLines: 6,
              ),
            ],
          ),
          footer: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.sm,
                onPressed: () => Navigator.pop(ctx),
              ),
              VbButton(
                label: 'Ingest & Chunk',
                variant: VbButtonVariant.primary,
                size: VbButtonSize.sm,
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
              ),
            ],
          ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 600,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final matches = queryCtrl.text.trim().isEmpty
                ? const <DocumentChunkRecord>[]
                : state.searchDocumentChunks(queryCtrl.text.trim(), limit: 8);
            return VbModalFrame(
              title: 'Document Chunk RAG Search',
              icon: Icons.manage_search_rounded,
              scrollableBody: false,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  VbInput(
                    controller: queryCtrl,
                    autofocus: true,
                    showClear: true,
                    prefixIcon: Icons.search_rounded,
                    hint: 'Search ingested PDF/DOCX/MD chunks...',
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: matches.isEmpty
                        ? Center(
                            child: Text(
                              queryCtrl.text.trim().isEmpty
                                  ? 'Type a query to score chunks by BM25-style keyword relevance.'
                                  : 'No matching chunks found.',
                              style: Theme.of(ctx).textTheme.bodySmall,
                              textAlign: TextAlign.center,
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
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: VbCard(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '$docTitle · chunk #${chunk.chunkIndex + 1} (${chunk.tokenEstimate} tok)',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        chunk.content,
                                        maxLines: 4,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(ctx).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
              footer: Wrap(
                alignment: WrapAlignment.end,
                children: [
                  VbButton(
                    label: 'Close',
                    variant: VbButtonVariant.primary,
                    size: VbButtonSize.sm,
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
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
      padding: const EdgeInsets.all(24),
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
              runSpacing: 8,
              children: [
                VbButton(
                  label: 'Auto-Discover',
                  icon: Icons.person_search_outlined,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: state.isBusy
                      ? null
                      : () => state.discoverContactsFromHistory(),
                ),
                VbButton(
                  label: 'Add Contact',
                  icon: Icons.person_add_outlined,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: () => _showAddContactDialog(context),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (state.contacts.isEmpty)
          VbEmptyState(
            icon: Icons.people_outline_rounded,
            title: 'No contacts yet',
            subtitle:
                'Click "Auto-Discover" to extract speakers and calendar attendees into Contacts.',
            action: VbButton(
              label: 'Add Contact',
              icon: Icons.person_add_outlined,
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => _showAddContactDialog(context),
            ),
          )
        else
          ...state.contacts.map((person) {
            final tl = state.timelineForContact(person);
            final subtitleParts = [
              person.role,
              person.company,
              person.email,
              if (tl.sessions.isNotEmpty) '${tl.sessions.length} meeting(s)',
              if (tl.openActionItems.isNotEmpty)
                '${tl.openActionItems.length} open item(s)',
            ].where((e) => e.isNotEmpty).join(' · ');
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _showContactTimelineDialog(context, person),
                child: VbCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 19,
                        backgroundColor: c.accentSoft,
                        foregroundColor: c.accent,
                        child: Text(
                          person.name.isNotEmpty
                              ? person.name[0].toUpperCase()
                              : '?',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              person.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            if (subtitleParts.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitleParts,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: c.inkMuted,
                      ),
                    ],
                  ),
                ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => VbModalFrame(
          title: 'Add Contact',
          icon: Icons.person_add_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbInput(
                controller: nameCtrl,
                label: 'Full Name',
                autofocus: true,
              ),
              const SizedBox(height: 10),
              VbInput(controller: emailCtrl, label: 'Email'),
              const SizedBox(height: 10),
              VbInput(controller: roleCtrl, label: 'Role / Title'),
              const SizedBox(height: 10),
              VbInput(controller: companyCtrl, label: 'Company'),
              const SizedBox(height: 10),
              VbInput(
                controller: notesCtrl,
                label: 'Notes',
                minLines: 2,
                maxLines: 3,
              ),
            ],
          ),
          footer: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.sm,
                onPressed: () => Navigator.pop(ctx),
              ),
              VbButton(
                label: 'Save',
                variant: VbButtonVariant.primary,
                size: VbButtonSize.sm,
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
              ),
            ],
          ),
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
    final c = context.vox;
    VbModal.show<void>(
      context,
      maxWidth: 580,
      builder: (ctx) => VbModalFrame(
        title: '${person.name} — Meeting History',
        subtitle: [person.role, person.company, person.email]
            .where((e) => e.isNotEmpty)
            .join(' · '),
        icon: Icons.person_outline_rounded,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Open Action Items (${tl.openActionItems.length})',
              style: Theme.of(ctx).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            if (tl.openActionItems.isEmpty)
              Text(
                'No open action items.',
                style: Theme.of(ctx).textTheme.bodySmall,
              )
            else
              ...tl.openActionItems.map(
                (it) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.check_box_outline_blank,
                        size: 16,
                        color: c.inkMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(it.title, style: const TextStyle(fontSize: 13)),
                            Text(
                              '${it.kind.label} · ${it.owner}',
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const Divider(height: 22),
            Text(
              'Past Meetings (${tl.sessions.length})',
              style: Theme.of(ctx).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            if (tl.sessions.isEmpty)
              Text(
                'No linked sessions yet.',
                style: Theme.of(ctx).textTheme.bodySmall,
              )
            else
              ...tl.sessions.map(
                (s) => InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    Navigator.pop(ctx);
                    state.openSessionDetail(s.id);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 4,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: c.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.title,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              Text(
                                (s.summary?.overview ?? '').isNotEmpty
                                    ? s.summary!.overview
                                    : s.durationLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (tl.upcomingEvents.isNotEmpty) ...[
              const Divider(height: 22),
              Text(
                'Upcoming Meetings (${tl.upcomingEvents.length})',
                style: Theme.of(ctx).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              ...tl.upcomingEvents.map(
                (e) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Icon(Icons.event_outlined, size: 16, color: c.inkMuted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(e.title, style: const TextStyle(fontSize: 13)),
                            if (e.location.isNotEmpty)
                              Text(
                                e.location,
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        footer: Wrap(
          alignment: WrapAlignment.end,
          children: [
            VbButton(
              label: 'Close',
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompanies(BuildContext context) {
    final c = context.vox;
    if (state.organizations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: VbEmptyState(
            icon: Icons.business_outlined,
            title: 'No companies tracked yet',
            subtitle:
                'Run Knowledge Scan on a session to extract organizations.',
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(24),
      itemCount: state.organizations.length,
      itemBuilder: (_, idx) {
        final org = state.organizations[idx];
        final subtitle =
            [org.industry, org.notes].where((e) => e.isNotEmpty).join(' · ');
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: VbCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.business_outlined,
                    color: c.accent,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            org.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          if (org.website.isNotEmpty)
                            VbStatusBadge(
                              label: org.website,
                              tone: VbTone.neutral,
                              compact: true,
                            ),
                        ],
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildActionItems(BuildContext context) {
    final c = context.vox;
    if (state.actionItems.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: VbEmptyState(
            icon: Icons.task_alt_rounded,
            title: 'No action items captured yet',
            subtitle:
                'Summarize a session or run Knowledge Scan to populate follow-ups.',
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(24),
      itemCount: state.actionItems.length,
      itemBuilder: (_, idx) {
        final item = state.actionItems[idx];
        final meta =
            '${item.kind.label}${item.owner.isNotEmpty ? ' · ${item.owner}' : ''}${item.answer.isNotEmpty ? ' · Answer: ${item.answer}' : ''}';
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => state.toggleActionItemDone(item),
            child: VbCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      item.isDone
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: 20,
                      color: item.isDone ? c.olive : c.inkMuted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            decoration:
                                item.isDone ? TextDecoration.lineThrough : null,
                            color: item.isDone ? c.inkMuted : c.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          meta,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            title: 'New Memory Card',
            icon: Icons.auto_stories_outlined,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Category', style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                VbSelect<KnowledgeCategory>(
                  value: category,
                  fullWidth: true,
                  title: 'Memory Category',
                  options: KnowledgeCategory.values
                      .map(
                        (k) => VbSelectOption(
                          value: k,
                          label: k.label,
                          dotColor: _categoryColor(k),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => category = v),
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: titleCtrl,
                  label: 'Title',
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: bodyCtrl,
                  label: 'Content',
                  minLines: 4,
                  maxLines: 6,
                ),
              ],
            ),
            footer: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                VbButton(
                  label: 'Cancel',
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                VbButton(
                  label: 'Save',
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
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
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      titleCtrl.dispose();
      bodyCtrl.dispose();
    }
  }
}

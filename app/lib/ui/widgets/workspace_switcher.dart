import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/workspace_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

class WorkspaceSwitcherTile extends StatelessWidget {
  const WorkspaceSwitcherTile({
    super.key,
    required this.state,
    required this.collapsed,
  });

  final AppState state;
  final bool collapsed;

  String _initialGlyph(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'W';
    return String.fromCharCode(trimmed.runes.first).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final zh = VoxStrings.of(state.settings.uiLocale).isChinese;
    final active = state.meetings.activeWorkspace;
    final activeName = active?.name ?? (zh ? '默认工作区' : 'Default');
    final activeId = active?.id ?? state.meetings.activeWorkspaceId;

    if (collapsed) {
      return Tooltip(
        message: zh ? '工作区：$activeName' : 'Workspace: $activeName',
        child: InkWell(
          borderRadius: BorderRadius.circular(VbRadius.md),
          onTap: () => WorkspaceManagerDialog.show(context, state),
          child: Container(
            width: 40,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.elevated,
              borderRadius: BorderRadius.circular(VbRadius.md),
              border: Border.all(color: c.border),
            ),
            child: Text(
              _initialGlyph(activeName),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: c.accent,
                fontSize: VbFont.body,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: VbMenuButton<String>(
        tooltip: zh ? '切换工作区' : 'Switch workspace',
        onSelected: (value) {
          if (value == '__manage__') {
            WorkspaceManagerDialog.show(context, state);
          } else {
            state.meetings.switchWorkspace(value);
          }
        },
        items: [
          for (final ws in state.meetings.activeWorkspaces)
            VbMenuItem<String>(
              value: ws.id,
              label: ws.name,
              icon: ws.id == activeId
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
          VbMenuItem<String>(
            value: '__manage__',
            label: zh ? '管理工作区…' : 'Manage Workspaces...',
            icon: Icons.workspaces_outline,
            dividerBefore: true,
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: c.elevated,
            borderRadius: BorderRadius.circular(VbRadius.md),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              Icon(Icons.workspaces_outline, size: 15, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  activeName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: VbFont.label,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.unfold_more_rounded, size: 16, color: c.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class WorkspaceManagerDialog extends StatefulWidget {
  const WorkspaceManagerDialog({super.key, required this.state});

  final AppState state;

  static Future<void> show(BuildContext context, AppState state) {
    return VbModal.show<void>(
      context,
      maxWidth: 560,
      maxHeightFraction: 0.84,
      builder: (_) => WorkspaceManagerDialog(state: state),
    );
  }

  @override
  State<WorkspaceManagerDialog> createState() => _WorkspaceManagerDialogState();
}

class _WorkspaceManagerDialogState extends State<WorkspaceManagerDialog> {
  final _nameCtrl = TextEditingController();
  String _selectedProfile = 'work';
  bool _creating = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _createWorkspace() async {
    if (_creating) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    setState(() => _creating = true);
    try {
      await widget.state.meetings.createWorkspace(
        name: name,
        profile: _selectedProfile,
      );
      if (mounted) _nameCtrl.clear();
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
        final activeList = widget.state.meetings.activeWorkspaces;
        final trashed = widget.state.meetings.trashedWorkspaces;
        final isNarrow = MediaQuery.sizeOf(context).width < 520;
        final createControls = [
          VbInput(
            controller: _nameCtrl,
            onSubmitted: (_) => _createWorkspace(),
            hint: zh ? '新建工作区名称（例如：客户项目）' : 'New workspace name (e.g. Client)',
          ),
          VbSelect<String>(
            value: _selectedProfile,
            fullWidth: true,
            title: zh ? '场景模板' : 'Profile',
            options: [
              VbSelectOption(value: 'work', label: zh ? '工作' : 'Work'),
              VbSelectOption(value: 'personal', label: zh ? '个人' : 'Personal'),
              VbSelectOption(value: 'research', label: zh ? '研究' : 'Research'),
              VbSelectOption(value: 'sales', label: zh ? '销售' : 'Sales'),
            ],
            onChanged: (v) => setState(() => _selectedProfile = v),
          ),
          VbButton(
            label: zh ? '创建' : 'Create',
            variant: VbButtonVariant.primary,
            loading: _creating,
            onPressed: _creating ? null : _createWorkspace,
          ),
        ];

        return VbModalFrame(
          title: zh ? '工作区管理' : 'Workspaces',
          icon: Icons.workspaces_outline,
          scrollableBody: false,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isNarrow)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    createControls[0],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: createControls[1]),
                        const SizedBox(width: 8),
                        createControls[2],
                      ],
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(flex: 2, child: createControls[0]),
                    const SizedBox(width: 8),
                    Expanded(child: createControls[1]),
                    const SizedBox(width: 8),
                    createControls[2],
                  ],
                ),
              const SizedBox(height: 14),
              Expanded(
                child: ListView(
                  children: [
                    ...activeList.map((ws) => _workspaceRow(ws, c, zh)),
                    if (trashed.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        zh ? '回收站中的工作区' : 'Trashed Workspaces',
                        style: TextStyle(
                          fontSize: VbFont.small,
                          fontWeight: FontWeight.w700,
                          color: c.inkMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ...trashed.map(
                        (ws) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: VbCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            radius: 10,
                            child: Row(
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  size: 17,
                                  color: c.inkMuted,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    ws.name,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: c.ink,
                                    ),
                                  ),
                                ),
                                VbButton(
                                  label: zh ? '恢复' : 'Restore',
                                  variant: VbButtonVariant.secondary,
                                  size: VbButtonSize.xs,
                                  onPressed: () => widget.state.meetings
                                      .restoreWorkspace(ws.id),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _workspaceRow(WorkspaceRecord ws, VoxbarColors c, bool zh) {
    final isCurrent = widget.state.meetings.activeWorkspaceId == ws.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: VbCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        radius: 10,
        tone: isCurrent ? VbTone.accent : null,
        child: Row(
          children: [
            Icon(
              isCurrent ? Icons.check_circle_rounded : Icons.workspaces_outline,
              size: 18,
              color: isCurrent ? c.accent : c.inkMuted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ws.name,
                    style: TextStyle(
                      fontSize: VbFont.bodyStrong,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    zh
                        ? '场景：${ws.profile} · 语言：${ws.defaultLanguage}'
                        : 'Profile: ${ws.profile} · Lang: ${ws.defaultLanguage}',
                    style: TextStyle(
                      fontSize: VbFont.caption,
                      color: c.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (!isCurrent)
              VbButton(
                label: zh ? '切换' : 'Switch',
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.xs,
                onPressed: () => widget.state.meetings.switchWorkspace(ws.id),
              )
            else
              VbStatusBadge(
                label: zh ? '当前' : 'Active',
                tone: VbTone.accent,
                compact: true,
              ),
            if (widget.state.meetings.activeWorkspaces.length > 1 &&
                ws.id != 'ws_default') ...[
              const SizedBox(width: 6),
              VbIconButton(
                tooltip: zh ? '移至回收站' : 'Move to Trash',
                icon: Icons.delete_outline,
                size: 30,
                iconSize: 16,
                onPressed: () => widget.state.meetings.trashWorkspace(ws.id),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

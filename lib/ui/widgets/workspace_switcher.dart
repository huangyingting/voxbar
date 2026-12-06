import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/parity_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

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
    final active = state.activeWorkspace;
    final activeName = active?.name ?? (zh ? '默认工作区' : 'Default');
    final activeId = active?.id ?? state.activeWorkspaceId;

    if (collapsed) {
      return Tooltip(
        message: zh ? '工作区：$activeName' : 'Workspace: $activeName',
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => WorkspaceManagerDialog.show(context, state),
          child: Container(
            width: 40,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.elevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.border),
            ),
            child: Text(
              _initialGlyph(activeName),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: c.accent,
                fontSize: 13,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: PopupMenuButton<String>(
        tooltip: zh ? '切换工作区' : 'Switch workspace',
        onSelected: (value) {
          if (value == '__manage__') {
            WorkspaceManagerDialog.show(context, state);
          } else {
            state.switchWorkspace(value);
          }
        },
        itemBuilder: (_) {
          final items = <PopupMenuEntry<String>>[];
          for (final ws in state.activeWorkspaces) {
            items.add(
              PopupMenuItem<String>(
                value: ws.id,
                child: Row(
                  children: [
                    Icon(
                      ws.id == activeId
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 16,
                      color: ws.id == activeId ? c.accent : c.inkMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        ws.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          items.add(const PopupMenuDivider());
          items.add(
            PopupMenuItem<String>(
              value: '__manage__',
              child: Row(
                children: [
                  const Icon(Icons.workspaces_outline, size: 16),
                  const SizedBox(width: 8),
                  Text(zh ? '管理工作区…' : 'Manage Workspaces...'),
                ],
              ),
            ),
          );
          return items;
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: c.elevated,
            borderRadius: BorderRadius.circular(10),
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
                    fontSize: 12.5,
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
    return showDialog<void>(
      context: context,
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
      await widget.state.createWorkspace(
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
        final activeList = widget.state.activeWorkspaces;
        final trashed = widget.state.trashedWorkspaces;
        final isNarrow = MediaQuery.sizeOf(context).width < 520;
        final createControls = [
          TextField(
            controller: _nameCtrl,
            onSubmitted: (_) => _createWorkspace(),
            decoration: InputDecoration(
              isDense: true,
              labelText: zh ? '新建工作区名称' : 'New workspace name',
              hintText: zh ? '例如：客户项目' : 'e.g. Client Engagements',
            ),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey(_selectedProfile),
            initialValue: _selectedProfile,
            isDense: true,
            decoration: InputDecoration(
              isDense: true,
              labelText: zh ? '场景模板' : 'Profile',
            ),
            items: [
              DropdownMenuItem(
                  value: 'work', child: Text(zh ? '工作' : 'Work')),
              DropdownMenuItem(
                  value: 'personal', child: Text(zh ? '个人' : 'Personal')),
              DropdownMenuItem(
                  value: 'research', child: Text(zh ? '研究' : 'Research')),
              DropdownMenuItem(
                  value: 'sales', child: Text(zh ? '销售' : 'Sales')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _selectedProfile = v);
            },
          ),
          FilledButton(
            onPressed: _creating ? null : _createWorkspace,
            child: Text(zh ? '创建' : 'Create'),
          ),
        ];

        return Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 580),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.workspaces_outline, color: c.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          zh ? '工作区管理' : 'Workspaces',
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        tooltip: zh ? '关闭' : 'Close',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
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
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: c.inkMuted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ...trashed.map(
                            (ws) => ListTile(
                              dense: true,
                              leading: const Icon(Icons.delete_outline,
                                  size: 18),
                              title: Text(ws.name),
                              trailing: TextButton(
                                onPressed: () =>
                                    widget.state.restoreWorkspace(ws.id),
                                child: Text(zh ? '恢复' : 'Restore'),
                              ),
                            ),
                          ),
                        ],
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

  Widget _workspaceRow(WorkspaceRecord ws, VoxbarColors c, bool zh) {
    final isCurrent = widget.state.activeWorkspaceId == ws.id;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isCurrent ? c.accentSoft : c.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isCurrent ? c.accent : c.border),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(
          isCurrent ? Icons.check_circle : Icons.workspaces_outline,
          size: 18,
          color: isCurrent ? c.accent : c.inkMuted,
        ),
        title: Text(
          ws.name,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(zh
            ? '场景：${ws.profile} · 语言：${ws.defaultLanguage}'
            : 'Profile: ${ws.profile} · Lang: ${ws.defaultLanguage}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isCurrent)
              TextButton(
                onPressed: () => widget.state.switchWorkspace(ws.id),
                child: Text(zh ? '切换' : 'Switch'),
              ),
            if (widget.state.activeWorkspaces.length > 1 &&
                ws.id != 'ws_default')
              IconButton(
                tooltip: zh ? '移至回收站' : 'Move to Trash',
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => widget.state.trashWorkspace(ws.id),
              ),
          ],
        ),
      ),
    );
  }
}

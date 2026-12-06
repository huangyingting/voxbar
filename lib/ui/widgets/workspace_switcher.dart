import 'package:material_ui/material_ui.dart';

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

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final active = state.activeWorkspace;
    final activeName = active?.name ?? 'Default';
    final activeId = active?.id ?? state.activeWorkspaceId;

    if (collapsed) {
      return Tooltip(
        message: 'Workspace: $activeName',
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
              activeName.isEmpty ? 'W' : activeName.substring(0, 1).toUpperCase(),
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
        tooltip: 'Switch workspace',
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
            const PopupMenuItem<String>(
              value: '__manage__',
              child: Row(
                children: [
                  Icon(Icons.workspaces_outline, size: 16),
                  SizedBox(width: 8),
                  Text('Manage Workspaces...'),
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

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final activeList = widget.state.activeWorkspaces;
        final trashed = widget.state.trashedWorkspaces;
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
                      const Expanded(
                        child: Text(
                          'Workspaces',
                          style: TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _nameCtrl,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'New workspace name',
                            hintText: 'e.g. Client Engagements',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedProfile,
                          isDense: true,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Profile',
                          ),
                          items: const [
                            DropdownMenuItem(value: 'work', child: Text('Work')),
                            DropdownMenuItem(
                                value: 'personal', child: Text('Personal')),
                            DropdownMenuItem(
                                value: 'research', child: Text('Research')),
                            DropdownMenuItem(
                                value: 'sales', child: Text('Sales')),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _selectedProfile = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final name = _nameCtrl.text.trim();
                          if (name.isEmpty) return;
                          await widget.state.createWorkspace(
                            name: name,
                            profile: _selectedProfile,
                          );
                          _nameCtrl.clear();
                        },
                        child: const Text('Create'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: ListView(
                      children: [
                        ...activeList.map((ws) => _workspaceRow(ws, c)),
                        if (trashed.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(
                            'Trashed Workspaces',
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
                                child: const Text('Restore'),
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

  Widget _workspaceRow(WorkspaceRecord ws, VoxbarColors c) {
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
        subtitle: Text('Profile: ${ws.profile} · Lang: ${ws.defaultLanguage}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isCurrent)
              TextButton(
                onPressed: () => widget.state.switchWorkspace(ws.id),
                child: const Text('Switch'),
              ),
            if (widget.state.activeWorkspaces.length > 1 &&
                ws.id != 'ws_default')
              IconButton(
                tooltip: 'Move to Trash',
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => widget.state.trashWorkspace(ws.id),
              ),
          ],
        ),
      ),
    );
  }
}

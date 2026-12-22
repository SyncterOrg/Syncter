import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../application/workspace_providers.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class RoleKeys {
  static const newRole = ValueKey('account.roles.new');
  static const name = ValueKey('account.roles.name');
  static const save = ValueKey('account.roles.save');
  static const delete = ValueKey('account.roles.delete');
  static const confirmDelete = ValueKey('account.roles.confirm-delete');
}

/// The permissions a custom role can grant, in the order the boards draw
/// them. Engine names on the left.
const workspacePermissionRows = <({String key, String label})>[
  (key: 'create_backup', label: 'Create backup'),
  (key: 'delete_versions', label: 'Delete versions'),
  (key: 'delete_own_versions', label: 'Delete versions of own backups'),
  (key: 'restore', label: 'Restore'),
  (key: 'share', label: 'Share'),
  (key: 'manage_members', label: 'Manage members'),
];

const _presetNotes = <String, String>{
  'owner': 'Everything, including delete workspace and hand over ownership',
  'admin': 'Everything except delete workspace and hand over ownership',
  'member':
      'Create and restore backups. Delete versions of backups they created.',
  'restore_only': 'Browse and restore backups.',
};

String _permissionLabel(String key) {
  for (final row in workspacePermissionRows) {
    if (row.key == key) return row.label;
  }
  return key;
}

AccountWorkspace? _findWorkspace(
  AsyncValue<List<AccountWorkspace>> list,
  String id,
) {
  for (final w in list.asData?.value ?? const <AccountWorkspace>[]) {
    if (w.id == id) return w;
  }
  return null;
}

/// The roles of one workspace: presets (read only) and custom roles.
class RolesScreen extends ConsumerWidget {
  const RolesScreen({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = _findWorkspace(
      ref.watch(accountWorkspacesProvider),
      workspaceId,
    );
    final roles = ref.watch(workspaceRolesForProvider(workspaceId));
    return ToneGateScaffold(
      title: 'Roles',
      subtitle: workspace?.name,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (roles.hasError)
            ToneErrorNote(
              accountErrorText(
                roles.error!,
                fallback: "Couldn't load the roles. Try again.",
              ),
              size: 13,
            )
          else if (!roles.hasValue)
            const Center(child: CircularProgressIndicator())
          else ...[
            const ToneSectionHeader('Presets'),
            ToneCard(
              child: Column(
                children: [
                  for (var i = 0; i < roles.value!.presets.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _roleRow(
                      context,
                      roles.value!.presets[i],
                      preset: true,
                      workspaceId: workspaceId,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),
            const ToneSectionHeader('Custom roles'),
            ToneCard(
              child: Column(
                children: [
                  for (final role in roles.value!.custom) ...[
                    _roleRow(
                      context,
                      role,
                      preset: false,
                      workspaceId: workspaceId,
                    ),
                    const Divider(height: 1),
                  ],
                  ToneListRow(
                    key: RoleKeys.newRole,
                    title: 'New role',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            RoleEditScreen(workspaceId: workspaceId),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _roleRow(
    BuildContext context,
    WorkspaceRole role, {
    required bool preset,
    required String workspaceId,
  }) {
    return ToneListRow(
      key: ValueKey('account.roles.${preset ? 'preset' : 'custom'}.${role.id}'),
      title: role.name,
      subtitle: preset
          ? _presetNotes[role.id]
          : role.permissions.map(_permissionLabel).join(', '),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RoleEditScreen(
            workspaceId: workspaceId,
            role: role,
            readOnly: preset,
          ),
        ),
      ),
    );
  }
}

/// One custom role to edit, a new custom role, or a preset to look at.
class RoleEditScreen extends ConsumerStatefulWidget {
  const RoleEditScreen({
    super.key,
    required this.workspaceId,
    this.role,
    this.readOnly = false,
  });

  final String workspaceId;

  /// The role being edited; null for a new custom role.
  final WorkspaceRole? role;

  /// Presets cannot change; their toggles only show what they grant.
  final bool readOnly;

  @override
  ConsumerState<RoleEditScreen> createState() => _RoleEditScreenState();
}

class _RoleEditScreenState extends ConsumerState<RoleEditScreen> {
  late final TextEditingController _name = TextEditingController(
    text: widget.role?.name ?? '',
  );
  late final Set<String> _granted = {...?widget.role?.permissions};
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 40) {
      showToneToast(
        context,
        message: 'Use 1 to 40 characters for the name.',
        type: ToneToastType.error,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(engineAccountProvider)
          .workspaceSaveRole(
            workspaceId: widget.workspaceId,
            roleId: widget.role?.id,
            name: name,
            permissions: [
              for (final row in workspacePermissionRows)
                if (_granted.contains(row.key)) row.key,
            ],
          );
      ref.invalidate(workspaceRolesForProvider(widget.workspaceId));
      if (!mounted) return;
      Navigator.of(context).maybePop();
      showToneToast(
        context,
        message: '$name was saved',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[RoleEditScreen] save failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: accountErrorText(
          error,
          fallback: "Couldn't save the role. Try again.",
        ),
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _confirmDelete() {
    final role = widget.role;
    if (role == null) return;
    showToneSheet<void>(
      context,
      title: 'Delete ${role.name}?',
      subtitle:
          'People and open invites with this role need another one first.',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneButton(
            key: RoleKeys.confirmDelete,
            label: 'Delete role',
            kind: ToneButtonKind.danger,
            expand: true,
            onPressed: () async {
              Navigator.of(sheetContext).pop();
              await _delete(role);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _delete(WorkspaceRole role) async {
    try {
      await ref
          .read(engineAccountProvider)
          .workspaceDeleteRole(
            workspaceId: widget.workspaceId,
            roleId: role.id,
          );
      ref.invalidate(workspaceRolesForProvider(widget.workspaceId));
      if (!mounted) return;
      Navigator.of(context).maybePop();
      showToneToast(
        context,
        message: '${role.name} was deleted',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[RoleEditScreen] delete failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: accountErrorText(
          error,
          fallback: "Couldn't finish that. Try again.",
        ),
        type: ToneToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final readOnly = widget.readOnly;
    final title = widget.role?.name ?? 'New role';
    return ToneGateScaffold(
      title: title,
      subtitle: readOnly
          ? 'Preset'
          : (widget.role == null ? 'Custom role' : null),
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!readOnly) ...[
            ToneField(
              fieldKey: RoleKeys.name,
              controller: _name,
              label: 'Role name',
              textInputAction: TextInputAction.done,
              maxLength: 40,
            ),
            const SizedBox(height: 20),
          ],
          const ToneSectionHeader('Permissions'),
          ToneCard(
            child: Column(
              children: [
                for (var i = 0; i < workspacePermissionRows.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _permissionRow(workspacePermissionRows[i], readOnly),
                ],
              ],
            ),
          ),
          if (!readOnly) ...[
            const SizedBox(height: 24),
            ToneButton(
              key: RoleKeys.save,
              label: 'Save role',
              expand: true,
              onPressed: _busy ? null : _save,
            ),
            if (widget.role != null) ...[
              const SizedBox(height: 12),
              ToneButton(
                key: RoleKeys.delete,
                label: 'Delete role',
                kind: ToneButtonKind.danger,
                expand: true,
                onPressed: _busy ? null : _confirmDelete,
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _permissionRow(({String key, String label}) row, bool readOnly) {
    final on = _granted.contains(row.key);
    if (readOnly) {
      return ToneListRow(
        key: ValueKey('account.roles.perm.${row.key}'),
        title: row.label,
        trailingChevron: false,
        trailing: ToneToggle(value: on, visualOnly: true),
      );
    }
    return ToneToggleRow(
      key: ValueKey('account.roles.perm.${row.key}'),
      title: row.label,
      value: on,
      onChanged: (value) => setState(() {
        if (value) {
          _granted.add(row.key);
        } else {
          _granted.remove(row.key);
        }
      }),
    );
  }
}

/// Picks a role for one member. The owner role moves only by hand-over, so
/// it is drawn first but disabled.
Future<void> showChangeRoleSheet(
  BuildContext context, {
  required WidgetRef ref,
  required String workspaceId,
  required String workspaceName,
  required AccountMember member,
  required WorkspaceRoles roles,
}) {
  return showToneSheet<void>(
    context,
    title: 'Change role',
    subtitle: "${member.email}'s role in $workspaceName.",
    builder: (sheetContext) {
      final options = [
        ...roles.presets.where((r) => r.id == 'owner'),
        ...roles.presets.where((r) => r.id != 'owner'),
        ...roles.custom,
      ];
      return ToneCard(
        child: Column(
          children: [
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              ToneListRow(
                key: ValueKey('account.role.option.${options[i].id}'),
                title: options[i].name,
                value: options[i].id == member.roleKey ? 'Current' : null,
                trailingChevron: false,
                onTap:
                    options[i].id == member.roleKey || options[i].id == 'owner'
                    ? null
                    : () => _setRole(
                        context,
                        sheetContext: sheetContext,
                        ref: ref,
                        workspaceId: workspaceId,
                        member: member,
                        role: options[i],
                      ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Saves the new role, then tells the page below the closed sheet.
Future<void> _setRole(
  BuildContext host, {
  required BuildContext sheetContext,
  required WidgetRef ref,
  required String workspaceId,
  required AccountMember member,
  required WorkspaceRole role,
}) async {
  Navigator.of(sheetContext).pop();
  try {
    await ref
        .read(engineAccountProvider)
        .workspaceSetMemberRole(
          workspaceId: workspaceId,
          userId: member.userId,
          role: role.id,
        );
    ref.invalidate(workspaceMembersProvider(workspaceId));
    if (!host.mounted) return;
    showToneToast(
      host,
      message: '${member.email} is now ${role.name}',
      type: ToneToastType.success,
    );
  } on Object catch (error) {
    debugPrint('[RolesScreen] role change failed: $error');
    if (!host.mounted) return;
    showToneToast(
      host,
      message: accountErrorText(
        error,
        fallback: "Couldn't change the role. Try again.",
      ),
      type: ToneToastType.error,
    );
  }
}

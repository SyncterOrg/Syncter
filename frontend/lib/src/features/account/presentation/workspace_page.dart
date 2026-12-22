import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../application/workspace_admin_providers.dart';
import '../application/workspace_providers.dart';
import '../data/engine_account.dart';
import 'audit_log_screen.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'hand_over_screen.dart';
import 'members_screens.dart';
import 'policies_screens.dart';
import 'restore_approval_screens.dart';
import 'roles_screens.dart';
import 'team_device_screen.dart';

abstract final class WorkspacePageKeys {
  static const leave = ValueKey('account.workspace.leave');
  static const delete = ValueKey('account.workspace.delete');
  static const handOver = ValueKey('account.workspace.hand-over');
  static const confirm = ValueKey('account.workspace.confirm');
  static const roles = ValueKey('account.workspace.roles');
  static const policies = ValueKey('account.workspace.policies');
  static const restoreRequests = ValueKey('account.workspace.restore-requests');
  static const audit = ValueKey('account.workspace.audit');
  static const teamDevice = ValueKey('account.workspace.team-device');
}

/// One workspace's page: members, leaving it, and deleting it when nobody
/// else is in it.
class WorkspacePage extends ConsumerWidget {
  const WorkspacePage({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspaces = ref.watch(accountWorkspacesProvider).asData?.value;
    AccountWorkspace? workspace;
    for (final w in workspaces ?? const <AccountWorkspace>[]) {
      if (w.id == workspaceId) workspace = w;
    }
    final name = workspace?.name ?? '';
    final members = ref.watch(workspaceMembersProvider(workspaceId)).asData;
    final others = (members?.value ?? const <AccountMember>[])
        .where((m) => m.status == 'active' && m.roleKey != 'owner')
        .length;
    final isOwner = workspace?.role == 'owner';
    final roles = ref
        .watch(workspaceRolesForProvider(workspaceId))
        .asData
        ?.value;
    bool can(String permission) =>
        holdsWorkspacePermission(roles, workspace, permission);

    return ToneGateScaffold(
      title: name.isEmpty ? 'Workspace' : name,
      subtitle: workspace?.roleName,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: workspace == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ToneCard(
                  child: Column(
                    children: [
                      ToneListRow(
                        title: 'Members',
                        subtitle: 'People, invites and approvals',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                MembersScreen(workspaceId: workspaceId),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (can('manage_roles') ||
                    can('manage_policies') ||
                    can('restore') ||
                    can('view_audit_log') ||
                    can('manage_members')) ...[
                  const SizedBox(height: 16),
                  ToneCard(
                    child: Column(
                      children: [
                        if (can('manage_roles'))
                          ToneListRow(
                            key: WorkspacePageKeys.roles,
                            title: 'Roles',
                            subtitle: 'Presets and custom roles',
                            onTap: () => _push(
                              context,
                              RolesScreen(workspaceId: workspaceId),
                            ),
                          ),
                        if (can('manage_policies'))
                          ToneListRow(
                            key: WorkspacePageKeys.policies,
                            title: 'Policies',
                            subtitle: 'Security, devices, data and sign-in',
                            onTap: () => _push(
                              context,
                              PoliciesScreen(workspaceId: workspaceId),
                            ),
                          ),
                        if (can('restore'))
                          ToneListRow(
                            key: WorkspacePageKeys.restoreRequests,
                            title: 'Restore requests',
                            subtitle: 'Members asking to restore',
                            onTap: () => _push(
                              context,
                              RestoreRequestsScreen(workspaceId: workspaceId),
                            ),
                          ),
                        if (can('view_audit_log'))
                          ToneListRow(
                            key: WorkspacePageKeys.audit,
                            title: 'Audit log',
                            subtitle: 'Who changed what, searched here',
                            onTap: () => _push(
                              context,
                              AuditLogScreen(
                                workspaceId: workspaceId,
                                workspaceName: name,
                              ),
                            ),
                          ),
                        if (can('manage_members'))
                          ToneListRow(
                            key: WorkspacePageKeys.teamDevice,
                            title: 'Always-on team device',
                            subtitle: 'A server that hands out team keys',
                            onTap: () => _push(
                              context,
                              TeamDeviceScreen(workspaceName: name),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (!isOwner)
                  _DangerButton(
                    key: WorkspacePageKeys.leave,
                    label: 'Leave workspace',
                    onPressed: () => _confirmLeave(context, workspace!),
                  )
                else if (others == 0)
                  _DangerButton(
                    key: WorkspacePageKeys.delete,
                    label: 'Delete workspace',
                    onPressed: () => _confirmDelete(context, workspace!),
                  )
                else
                  ToneCard(
                    child: ToneListRow(
                      key: WorkspacePageKeys.handOver,
                      title: 'Hand over ownership',
                      subtitle: 'Hand over before you leave or delete.',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => HandOverScreen(
                            workspaces: [(id: workspace!.id, name: name)],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  static void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  void _confirmLeave(BuildContext context, AccountWorkspace workspace) {
    _confirm(
      context,
      title: 'Leave ${workspace.name}?',
      subtitle: 'You lose access to its backups on this device.',
      label: 'Leave workspace',
      done: (container, host) async {
        await container
            .read(engineAccountProvider)
            .workspaceLeave(workspace.id);
        await _forgetSpace(container, workspace.id);
        return 'You left ${workspace.name}';
      },
    );
  }

  void _confirmDelete(BuildContext context, AccountWorkspace workspace) {
    _confirm(
      context,
      title: 'Delete ${workspace.name}?',
      subtitle: 'Its members and invites are removed. This cannot be undone.',
      label: 'Delete workspace',
      done: (container, host) async {
        await container
            .read(engineAccountProvider)
            .workspaceDelete(workspace.id);
        await _forgetSpace(container, workspace.id);
        return 'Deleted ${workspace.name}';
      },
    );
  }

  void _confirm(
    BuildContext pageContext, {
    required String title,
    required String subtitle,
    required String label,
    required Future<String> Function(
      ProviderContainer container,
      BuildContext host,
    )
    done,
  }) {
    showToneSheet<void>(
      pageContext,
      title: title,
      subtitle: subtitle,
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneButton(
            key: WorkspacePageKeys.confirm,
            label: label,
            kind: ToneButtonKind.danger,
            expand: true,
            onPressed: () {
              final container = ProviderScope.containerOf(sheetContext);
              final host = pageContext;
              final page = Navigator.of(pageContext);
              Navigator.of(sheetContext).pop();
              unawaited(_runAndLeave(page, host, container, done));
            },
          ),
          ToneGateLink(
            label: 'Not now',
            alignEnd: false,
            bottomGap: 0,
            onTap: () => Navigator.of(sheetContext).pop(),
          ),
        ],
      ),
    );
  }

  Future<void> _runAndLeave(
    NavigatorState page,
    BuildContext host,
    ProviderContainer container,
    Future<String> Function(ProviderContainer, BuildContext) done,
  ) async {
    try {
      final message = await done(container, host);
      container.invalidate(accountWorkspacesProvider);
      if (!host.mounted) return;
      page.maybePop();
      showToneToast(host, message: message, type: ToneToastType.success);
    } on Object catch (error) {
      debugPrint('[WorkspacePage] change failed: $error');
      if (!host.mounted) return;
      showToneToast(
        host,
        message: accountErrorText(
          error,
          fallback: "Couldn't finish that. Try again.",
        ),
        type: ToneToastType.error,
      );
    }
  }
}

/// Removes the space choice when the workspace it named is gone.
Future<void> _forgetSpace(
  ProviderContainer container,
  String workspaceId,
) async {
  final current = container.read(activeSpaceProvider);
  if (current == workspaceId) {
    await container.read(activeSpaceProvider.notifier).select('');
  }
}

class _DangerButton extends StatelessWidget {
  const _DangerButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ToneButton(
      label: label,
      kind: ToneButtonKind.danger,
      expand: true,
      onPressed: onPressed,
    );
  }
}

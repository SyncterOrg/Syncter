import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_hold_button.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../settings/presentation/two_step_screen.dart';
import '../application/backup_list_cleaner.dart';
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
import 'space_sheets.dart';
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
  static const twoStep = ValueKey('account.workspace.two-step');
  static const rename = ValueKey('account.workspace.rename');
  static const keyChange = ValueKey('account.workspace.key-change');
}

/// One workspace's page: members, leaving it, and deleting it when nobody
/// else is in it.
class WorkspacePage extends ConsumerWidget {
  const WorkspacePage({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspaces = ref.watch(accountWorkspacesProvider);
    AccountWorkspace? workspace;
    for (final w in workspaces.value ?? const <AccountWorkspace>[]) {
      if (w.id == workspaceId) workspace = w;
    }
    final name = workspace?.name ?? '';
    final members = ref.watch(workspaceMembersProvider(workspaceId));
    // Null until the list is here: nobody may take a list that did not load
    // for a workspace without members.
    final others = members.value
        ?.where((m) => m.status == 'active' && m.roleKey != 'owner')
        .length;
    final isOwner = workspace?.role == 'owner';
    final roles = ref
        .watch(workspaceRolesForProvider(workspaceId))
        .asData
        ?.value;
    bool can(String permission) =>
        holdsWorkspacePermission(roles, workspace, permission);

    final answersRequests =
        ref.watch(answersRestoreRequestsProvider(workspaceId)).value ?? false;

    return ToneGateScaffold(
      title: name.isEmpty ? 'Workspace' : name,
      subtitle: workspace?.roleName,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: workspace == null
          ? _missing(context, ref, workspaces)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (workspace.twoFactorRequired) ...[
                  ToneBanner(
                    key: WorkspacePageKeys.twoStep,
                    role: ToneRole.amber,
                    title: 'Turn on two-step verification',
                    body: 'This workspace asks every member for it. Its backups open here after you turn it on.',
                    actionLabel: 'Turn it on',
                    onAction: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const TwoStepScreen(),
                        ),
                      );
                      if (context.mounted) {
                        ref.invalidate(accountWorkspacesProvider);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                ] else if (workspace.keyChangeNeeded &&
                    can('manage_members')) ...[
                  const ToneBanner(
                    key: WorkspacePageKeys.keyChange,
                    role: ToneRole.amber,
                    title: "The team key hasn't changed yet",
                    body: 'Somebody left, and their old key still works. Open Syncter on a device that opens the team backups.',
                  ),
                  const SizedBox(height: 16),
                ],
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
                    can('rename_workspace') ||
                    answersRequests ||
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
                        if (answersRequests)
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
                        if (can('rename_workspace'))
                          ToneListRow(
                            key: WorkspacePageKeys.rename,
                            title: 'Rename workspace',
                            onTap: () =>
                                showRenameWorkspaceSheet(context, workspace!),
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
                else if (others == null && members.hasError)
                  ToneGateRetry(
                    message: accountErrorText(
                      members.error!,
                      fallback: "Couldn't load the members. Try again.",
                    ),
                    onRetry: () =>
                        ref.invalidate(workspaceMembersProvider(workspaceId)),
                  )
                else if (others == null)
                  const Center(child: CircularProgressIndicator())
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

  /// The workspace is not in the list: it is loading, the list failed, or this
  /// account is not in it any more.
  Widget _missing(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<AccountWorkspace>> workspaces,
  ) {
    if (workspaces.hasValue) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ToneBody("This workspace isn't available any more."),
          const SizedBox(height: 16),
          ToneButton(
            label: 'Done',
            expand: true,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      );
    }
    if (workspaces.hasError) {
      return ToneGateRetry(
        message: accountErrorText(
          workspaces.error!,
          fallback: "Couldn't load the workspace. Try again.",
        ),
        onRetry: () => ref.invalidate(accountWorkspacesProvider),
      );
    }
    return const Center(child: CircularProgressIndicator());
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
        await _endWorkspace(
          container,
          workspace.id,
          container.read(engineAccountProvider).workspaceLeave,
        );
        return 'You left ${workspace.name}';
      },
    );
  }

  void _confirmDelete(BuildContext context, AccountWorkspace workspace) {
    _confirm(
      context,
      title: 'Delete ${workspace.name}?',
      subtitle:
          "Nobody can open the team's backups any more. This cannot be undone.",
      label: 'Delete workspace',
      hold: true,
      done: (container, host) async {
        await _endWorkspace(
          container,
          workspace.id,
          container.read(engineAccountProvider).workspaceDelete,
        );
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
    bool hold = false,
  }) {
    showToneSheet<void>(
      pageContext,
      title: title,
      subtitle: subtitle,
      builder: (sheetContext) {
        void confirm() {
          final container = ProviderScope.containerOf(sheetContext);
          final host = pageContext;
          final page = Navigator.of(pageContext);
          Navigator.of(sheetContext).pop();
          unawaited(_runAndLeave(page, host, container, done));
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hold)
              ToneHoldButton(
                key: WorkspacePageKeys.confirm,
                label: label,
                onConfirmed: confirm,
              )
            else
              ToneButton(
                key: WorkspacePageKeys.confirm,
                label: label,
                kind: ToneButtonKind.danger,
                expand: true,
                onPressed: confirm,
              ),
            ToneGateLink(
              label: 'Not now',
              alignEnd: false,
              bottomGap: 0,
              onTap: () => Navigator.of(sheetContext).pop(),
            ),
          ],
        );
      },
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

/// Leaves or deletes a workspace, then takes its backups and the space choice
/// off this device.
Future<void> _endWorkspace(
  ProviderContainer container,
  String workspaceId,
  Future<void> Function(String id) end,
) async {
  final cleaner = container.read(backupListCleanerProvider);
  var backups = const <String>[];
  try {
    backups = await cleaner.backupsOf(workspaceId);
  } on Object catch (error) {
    debugPrint('[WorkspacePage] backups not read: ${error.runtimeType}');
  }
  await end(workspaceId);
  try {
    await cleaner.forget(backups);
  } on Object catch (error) {
    // The workspace ended all the same; its rows stay and do not open.
    debugPrint('[WorkspacePage] backups not removed: ${error.runtimeType}');
  }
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

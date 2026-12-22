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
import '../application/account_status_provider.dart';
import '../application/workspace_providers.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'team_join_screens.dart';

abstract final class SpaceKeys {
  static const newWorkspace = ValueKey('account.space.new-workspace');
  static const create = ValueKey('account.space.create');
  static const name = ValueKey('account.space.name');
  static const personal = ValueKey('account.space.personal');
  static ValueKey<String> workspace(String id) =>
      ValueKey('account.space.workspace.$id');
}

/// The space row's id for Personal.
const personalSpaceId = '';

/// Opens the "Switch space" sheet. Picking a row makes it the current space
/// on this device.
Future<void> showSpaceSwitcherSheet(BuildContext context) {
  return showToneSheet<void>(
    context,
    title: 'Switch space',
    subtitle: 'Each space has its own backups, storage, members and policies.',
    builder: (_) => _SpaceSwitcherBody(hostContext: context),
  );
}

/// Phone and desktop share the sheet. Signed out, it lists Personal only.
class _SpaceSwitcherBody extends ConsumerWidget {
  const _SpaceSwitcherBody({required this.hostContext});

  /// The page under the sheet; sheets opened from here show toasts over it.
  final BuildContext hostContext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn =
        ref.watch(engineAccountStatusProvider).asData?.value.signedIn ?? false;
    final workspaces = signedIn
        ? ref.watch(accountWorkspacesProvider).asData?.value ?? const []
        : const <AccountWorkspace>[];
    final current = ref.watch(activeSpaceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Spaces'),
        ToneGroupCard(
          children: [
            ToneListRow(
              key: SpaceKeys.personal,
              title: 'Personal',
              subtitle: 'Your own backups and devices',
              trailingChevron: false,
              value: current.isEmpty ? 'Current' : null,
              onTap: () => _select(context, ref, personalSpaceId),
            ),
            for (final workspace in workspaces)
              ToneListRow(
                key: SpaceKeys.workspace(workspace.id),
                title: workspace.name,
                subtitle: _workspaceSubtitle(ref, workspace),
                trailingChevron: false,
                value: current == workspace.id ? 'Current' : null,
                onTap: () => _openWorkspace(context, ref, workspace),
              ),
            if (signedIn)
              ToneListRow(
                key: SpaceKeys.newWorkspace,
                title: 'New workspace',
                leading: const Icon(Icons.add, size: 18),
                trailingChevron: false,
                onTap: () => _newWorkspace(context),
              ),
          ],
        ),
      ],
    );
  }

  String _workspaceSubtitle(WidgetRef ref, AccountWorkspace workspace) {
    if (workspace.twoFactorRequired) return 'Turn on two-step verification';
    if (workspace.pendingApproval) return 'Waiting for approval';
    if (workspace.waitingForTeam) return 'Waiting for your team';
    final active = ref
        .watch(workspaceMembersProvider(workspace.id))
        .asData
        ?.value
        .where((m) => m.status == 'active')
        .length;
    final role = workspace.roleName;
    if (active == null) return role;
    final people = active == 1 ? '1 member' : '$active members';
    return role.isEmpty ? people : '$role · $people';
  }

  void _select(BuildContext context, WidgetRef ref, String id) {
    unawaited(ref.read(activeSpaceProvider.notifier).select(id));
    Navigator.of(context).pop();
  }

  void _openWorkspace(
    BuildContext context,
    WidgetRef ref,
    AccountWorkspace workspace,
  ) {
    if (workspace.twoFactorRequired ||
        workspace.waitingForTeam ||
        workspace.pendingApproval) {
      final navigator = Navigator.of(context, rootNavigator: true);
      navigator.pop();
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => TeamWaitScreen(workspaceId: workspace.id),
        ),
      );
      return;
    }
    _select(context, ref, workspace.id);
  }

  void _newWorkspace(BuildContext context) {
    Navigator.of(context).pop();
    showNewWorkspaceSheet(hostContext);
  }
}

/// The "New workspace" sheet. The new workspace becomes the current space.
Future<void> showNewWorkspaceSheet(BuildContext context) {
  return showToneSheet<void>(
    context,
    title: 'New workspace',
    subtitle:
        'Own backups, storage, members and policies. Separate from Personal.',
    builder: (_) => _NewWorkspaceBody(hostContext: context),
  );
}

/// The same sheet for a workspace that exists.
Future<void> showRenameWorkspaceSheet(
  BuildContext context,
  AccountWorkspace workspace,
) {
  return showToneSheet<void>(
    context,
    title: 'Rename workspace',
    subtitle: 'Every member sees the new name.',
    builder: (_) =>
        _NewWorkspaceBody(hostContext: context, renaming: workspace),
  );
}

class _NewWorkspaceBody extends ConsumerStatefulWidget {
  const _NewWorkspaceBody({required this.hostContext, this.renaming});

  /// The page under the sheet; the toast shows over it.
  final BuildContext hostContext;

  /// The workspace that gets a new name; null makes a new one.
  final AccountWorkspace? renaming;

  @override
  ConsumerState<_NewWorkspaceBody> createState() => _NewWorkspaceBodyState();
}

class _NewWorkspaceBodyState extends ConsumerState<_NewWorkspaceBody> {
  late final _name = TextEditingController(text: widget.renaming?.name);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (_busy) return;
    final renaming = widget.renaming;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final engine = ref.read(engineAccountProvider);
      final String done;
      if (renaming != null) {
        await engine.workspaceRename(renaming.id, name);
        done = 'Renamed to $name';
      } else {
        final created = await engine.workspaceCreate(name);
        await ref.read(activeSpaceProvider.notifier).select(created.id);
        done = 'Created ${created.name}';
      }
      ref.invalidate(accountWorkspacesProvider);
      if (!mounted) return;
      final host = widget.hostContext;
      Navigator.of(context).pop();
      if (!host.mounted) return;
      showToneToast(host, message: done, type: ToneToastType.success);
    } on Object catch (error) {
      debugPrint('[NewWorkspaceSheet] save failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: renaming == null
              ? "Couldn't create the workspace. Try again."
              : "Couldn't rename the workspace. Try again.",
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: SpaceKeys.name,
          controller: _name,
          label: 'Workspace name',
          note: widget.renaming == null
              ? 'You can invite people after you create it.'
              : null,
          enabled: !_busy,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ToneErrorNote(_error!, size: 13),
        ],
        const SizedBox(height: 16),
        ToneButton(
          key: SpaceKeys.create,
          label: widget.renaming == null ? 'Create workspace' : 'Save',
          expand: true,
          loading: _busy,
          onPressed: _busy ? null : _submit,
        ),
      ],
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../auth/data/sync_client_service.dart' show syncServerUrlProvider;
import '../application/account_status_provider.dart';
import '../application/workspace_providers.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'roles_screens.dart';

abstract final class MemberKeys {
  static const invite = ValueKey('account.members.invite');
  static const send = ValueKey('account.members.send');
  static const email = ValueKey('account.members.email');
  static const linkToggle = ValueKey('account.members.link-toggle');
  static const copyLink = ValueKey('account.members.copy-link');
  static const remove = ValueKey('account.members.remove');
  static const pending = ValueKey('account.members.pending');
}

/// The roles an invite can give. Owner is only reached by hand-over.
const inviteRoleOptions = <ToneSelectOption<String>>[
  ToneSelectOption(value: 'admin', label: 'Admin'),
  ToneSelectOption(value: 'member', label: 'Member'),
  ToneSelectOption(value: 'restore_only', label: 'Restore only'),
];

String _roleLabel(String key) {
  for (final option in inviteRoleOptions) {
    if (option.value == key) return option.label;
  }
  return key;
}

/// Whether the viewer's role in [workspace] holds [permission].
bool _holds(WorkspaceRoles? roles, AccountWorkspace? workspace, String perm) {
  if (roles == null || workspace == null) return false;
  return roles.permissionsOf(workspace.role).contains(perm);
}

/// Members, invites and the invite link of one workspace.
class MembersScreen extends ConsumerWidget {
  const MembersScreen({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = _find(ref.watch(accountWorkspacesProvider), workspaceId);
    final roles = ref.watch(workspaceRolesForProvider(workspaceId)).asData;
    final members = ref.watch(workspaceMembersProvider(workspaceId));
    final invites = ref.watch(workspaceInvitesProvider(workspaceId));
    final canManage = _holds(roles?.value, workspace, 'manage_members');
    final name = workspace?.name ?? '';
    // A person never removes themselves here; they leave from the workspace page.
    final viewerEmail =
        (ref.watch(engineAccountStatusProvider).asData?.value.email ?? '')
            .trim()
            .toLowerCase();

    final all = members.asData?.value ?? const <AccountMember>[];
    final active = all.where((m) => m.status == 'active').toList();
    final people = all
        .where((m) => m.status == 'active' || m.status == 'invited')
        .toList();
    final pending = all.where((m) => m.status == 'pending_approval').length;
    final linkOn = (invites.asData?.value ?? const <WorkspaceInvite>[]).any(
      (i) => i.kind == 'link' && !i.expired,
    );

    return ToneGateScaffold(
      title: 'Members',
      subtitle: name.isEmpty
          ? null
          : '$name · ${active.length} ${active.length == 1 ? 'member' : 'members'}',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (members.hasError)
            ToneErrorNote(
              accountErrorText(
                members.error!,
                fallback: "Couldn't load the members. Try again.",
              ),
              size: 13,
            )
          else if (!members.hasValue)
            const Center(child: CircularProgressIndicator())
          else ...[
            const ToneSectionHeader('People'),
            ToneCard(
              child: Column(
                children: [
                  for (var i = 0; i < people.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _memberRow(
                      context,
                      ref,
                      people[i],
                      workspace: workspace,
                      roles: roles?.value,
                      isSelf:
                          people[i].email.trim().toLowerCase() == viewerEmail,
                      canRemove: canManage && people[i].roleKey != 'owner',
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (canManage) ...[
            const SizedBox(height: 20),
            const ToneSectionHeader('Invites'),
            ToneCard(
              child: Column(
                children: [
                  ToneToggleRow(
                    key: MemberKeys.linkToggle,
                    title: 'Invite link',
                    subtitle: 'Expires after 7 days',
                    value: linkOn,
                    onChanged: (_) => showInviteLinkSheet(
                      context,
                      workspaceId: workspaceId,
                      workspaceName: name,
                    ),
                  ),
                  const Divider(height: 1),
                  ToneListRow(
                    key: MemberKeys.pending,
                    title: 'Pending approvals',
                    subtitle: 'People who joined and wait for you',
                    value: '$pending',
                    trailingChevron: true,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            PendingApprovalsScreen(workspaceId: workspaceId),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ToneButton(
              key: MemberKeys.invite,
              label: 'Invite by email',
              expand: true,
              onPressed: () => showInviteEmailSheet(
                context,
                workspaceId: workspaceId,
                workspaceName: name,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _memberRow(
    BuildContext context,
    WidgetRef ref,
    AccountMember member, {
    required AccountWorkspace? workspace,
    required WorkspaceRoles? roles,
    required bool isSelf,
    required bool canRemove,
  }) {
    final invited = member.status == 'invited';
    final removable = canRemove && !isSelf;
    final changeRole = removable && roles != null;
    return ToneListRow(
      key: ValueKey('account.members.${member.userId}'),
      title: member.email,
      subtitle: invited ? 'Invited · waiting' : _roleLabel(member.role),
      trailingChevron: removable && !changeRole,
      trailing: changeRole
          ? ToneRowAction(
              key: ValueKey('account.members.role.${member.userId}'),
              label: 'Role',
              onTap: () => showChangeRoleSheet(
                context,
                ref: ref,
                workspaceId: workspaceId,
                workspaceName: workspace?.name ?? '',
                member: member,
                roles: roles,
              ),
            )
          : null,
      onTap: removable
          ? () => showRemoveMemberSheet(
              context,
              workspaceId: workspaceId,
              workspaceName: workspace?.name ?? '',
              member: member,
            )
          : null,
    );
  }
}

AccountWorkspace? _find(AsyncValue<List<AccountWorkspace>> list, String id) {
  for (final w in list.asData?.value ?? const <AccountWorkspace>[]) {
    if (w.id == id) return w;
  }
  return null;
}

/// Approve or decline people who joined and wait for approval.
class PendingApprovalsScreen extends ConsumerWidget {
  const PendingApprovalsScreen({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(workspaceMembersProvider(workspaceId));
    final waiting = (members.asData?.value ?? const <AccountMember>[])
        .where((m) => m.status == 'pending_approval')
        .toList(growable: false);
    return ToneGateScaffold(
      title: 'Pending approvals',
      subtitle: 'Joined by invite link',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (members.hasError)
            ToneErrorNote(
              accountErrorText(
                members.error!,
                fallback: "Couldn't load the approvals. Try again.",
              ),
              size: 13,
            )
          else if (!members.hasValue)
            const Center(child: CircularProgressIndicator())
          else if (waiting.isEmpty)
            const ToneNote('No one is waiting for approval.')
          else
            ToneCard(
              child: Column(
                children: [
                  for (var i = 0; i < waiting.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _ApprovalRow(workspaceId: workspaceId, member: waiting[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ApprovalRow extends ConsumerStatefulWidget {
  const _ApprovalRow({required this.workspaceId, required this.member});

  final String workspaceId;
  final AccountMember member;

  @override
  ConsumerState<_ApprovalRow> createState() => _ApprovalRowState();
}

class _ApprovalRowState extends ConsumerState<_ApprovalRow> {
  bool _busy = false;

  Future<void> _run({required bool approve}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final engine = ref.read(engineAccountProvider);
    try {
      if (approve) {
        await engine.workspaceApproveMember(
          workspaceId: widget.workspaceId,
          userId: widget.member.userId,
        );
      } else {
        await engine.workspaceRemoveMember(
          workspaceId: widget.workspaceId,
          userId: widget.member.userId,
        );
      }
      ref.invalidate(workspaceMembersProvider(widget.workspaceId));
      if (!mounted) return;
      showToneToast(
        context,
        message: approve
            ? '${widget.member.email} is approved'
            : '${widget.member.email} was declined',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[PendingApprovalsScreen] answer failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: accountErrorText(
          error,
          fallback: "Couldn't answer. Try again.",
        ),
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.member.email),
          const SizedBox(height: 8),
          Row(
            children: [
              ToneRowAction(
                key: ValueKey('account.approve.${widget.member.userId}'),
                label: 'Approve',
                onTap: _busy ? null : () => _run(approve: true),
              ),
              const SizedBox(width: 16),
              ToneRowAction(
                key: ValueKey('account.decline.${widget.member.userId}'),
                label: 'Decline',
                muted: true,
                onTap: _busy ? null : () => _run(approve: false),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The "Remove" confirmation. Removing starts the team key change; the team
/// pass runs it.
Future<void> showRemoveMemberSheet(
  BuildContext context, {
  required String workspaceId,
  required String workspaceName,
  required AccountMember member,
}) {
  return showToneSheet<void>(
    context,
    title: 'Remove ${member.email}?',
    subtitle: '${member.email} loses access to $workspaceName backups.',
    builder: (_) => _RemoveMemberBody(
      hostContext: context,
      workspaceId: workspaceId,
      member: member,
    ),
  );
}

class _RemoveMemberBody extends ConsumerWidget {
  const _RemoveMemberBody({
    required this.hostContext,
    required this.workspaceId,
    required this.member,
  });

  /// The members page, which stays on screen when this sheet closes.
  final BuildContext hostContext;
  final String workspaceId;
  final AccountMember member;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Devices wiped',
              subtitle: 'Wiped the next time they connect.',
              trailingChevron: false,
            ),
            ToneListRow(
              title: 'Team key changes',
              subtitle: 'Remaining members get the new key.',
              trailingChevron: false,
            ),
            ToneListRow(
              title: 'Access keys replaced',
              subtitle: 'Old keys are removed from backups.',
              trailingChevron: false,
            ),
            ToneListRow(
              title: 'Storage logins changed',
              subtitle: 'Changed where the provider allows.',
              trailingChevron: false,
            ),
          ],
        ),
        const SizedBox(height: 16),
        ToneButton(
          key: MemberKeys.remove,
          label: 'Remove member',
          kind: ToneButtonKind.danger,
          expand: true,
          onPressed: () {
            // The sheet closes, so the work runs on the container and the
            // page's own context, which stay valid after this sheet is gone.
            final container = ProviderScope.containerOf(context);
            Navigator.of(context).pop();
            unawaited(
              _removeMember(
                host: hostContext,
                container: container,
                workspaceId: workspaceId,
                member: member,
              ),
            );
          },
        ),
        ToneGateLink(
          label: 'Not now',
          alignEnd: false,
          bottomGap: 0,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

Future<void> _removeMember({
  required BuildContext host,
  required ProviderContainer container,
  required String workspaceId,
  required AccountMember member,
}) async {
  try {
    final removal = await container
        .read(engineAccountProvider)
        .workspaceRemoveMember(workspaceId: workspaceId, userId: member.userId);
    container.invalidate(workspaceMembersProvider(workspaceId));
    container.invalidate(workspaceInvitesProvider(workspaceId));
    if (!host.mounted) return;
    showToneToast(
      host,
      message: '${member.email} was removed',
      sub: removal.inviteLinksTurnedOff > 0
          ? 'Their devices are wiped when they connect. Invite links are off now.'
          : 'Their devices are wiped when they connect.',
      type: ToneToastType.success,
    );
  } on Object catch (error) {
    debugPrint('[MembersScreen] remove failed: $error');
    if (!host.mounted) return;
    showToneToast(
      host,
      message: accountErrorText(
        error,
        fallback: "Couldn't remove them. Try again.",
      ),
      type: ToneToastType.error,
    );
  }
}

/// Invite one address by email with a role.
Future<void> showInviteEmailSheet(
  BuildContext context, {
  required String workspaceId,
  required String workspaceName,
}) {
  return showToneSheet<void>(
    context,
    title: 'Invite by email',
    subtitle: 'They get a link to join $workspaceName.',
    builder: (_) => _InviteEmailBody(
      hostContext: context,
      workspaceId: workspaceId,
      workspaceName: workspaceName,
    ),
  );
}

class _InviteEmailBody extends ConsumerStatefulWidget {
  const _InviteEmailBody({
    required this.hostContext,
    required this.workspaceId,
    required this.workspaceName,
  });

  /// The page that opened the sheet; it stays on screen when the sheet closes.
  final BuildContext hostContext;
  final String workspaceId;
  final String workspaceName;

  @override
  ConsumerState<_InviteEmailBody> createState() => _InviteEmailBodyState();
}

class _InviteEmailBodyState extends ConsumerState<_InviteEmailBody> {
  final _email = TextEditingController();
  String _role = 'member';
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final address = _email.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    final host = widget.hostContext;
    try {
      final result = await ref
          .read(engineAccountProvider)
          .workspaceInviteEmail(
            workspaceId: widget.workspaceId,
            email: address,
            role: _role,
          );
      ref.invalidate(workspaceInvitesProvider(widget.workspaceId));
      ref.invalidate(workspaceMembersProvider(widget.workspaceId));
      if (!mounted) return;
      Navigator.of(context).pop();
      if (!host.mounted) return;
      showToneToast(
        host,
        message: 'Invite sent to $address',
        sub: result.emailSent
            ? null
            : 'The email could not be sent. Copy the invite link instead.',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[InviteEmailSheet] invite failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is FfiException && error.code == 'email_invalid'
            ? 'Enter a valid email address.'
            : accountErrorText(
                error,
                fallback: "Couldn't send the invite. Try again.",
              );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final custom = ref
        .watch(workspaceRolesForProvider(widget.workspaceId))
        .value
        ?.custom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: MemberKeys.email,
          controller: _email,
          label: 'Email',
          enabled: !_busy,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _send(),
        ),
        const SizedBox(height: 16),
        ToneSelectField<String>(
          label: 'Role',
          value: _role,
          options: [
            ...inviteRoleOptions,
            for (final role in custom ?? const <WorkspaceRole>[])
              ToneSelectOption(value: role.id, label: role.name),
          ],
          onChanged: _busy
              ? null
              : (value) => setState(() => _role = value ?? _role),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ToneErrorNote(_error!, size: 13),
        ],
        const SizedBox(height: 16),
        ToneButton(
          key: MemberKeys.send,
          label: 'Send invite',
          expand: true,
          loading: _busy,
          onPressed: _busy ? null : _send,
        ),
        ToneGateLink(
          label: 'Copy invite link',
          alignEnd: false,
          bottomGap: 0,
          onTap: () {
            final host = widget.hostContext;
            Navigator.of(context).pop();
            showInviteLinkSheet(
              host,
              workspaceId: widget.workspaceId,
              workspaceName: widget.workspaceName,
            );
          },
        ),
      ],
    );
  }
}

/// The invite link: on or off, its expiry, and copy. The token is shown once
/// by the engine, so the link is built and copied from this sheet only; the
/// secret part stays hidden on screen. While the app runs, copying again gives
/// the same link.
Future<void> showInviteLinkSheet(
  BuildContext context, {
  required String workspaceId,
  required String workspaceName,
}) {
  return showToneSheet<void>(
    context,
    title: 'Invite link',
    subtitle: 'Expires after 7 days.',
    builder: (_) => _InviteLinkBody(workspaceId: workspaceId),
  );
}

class _InviteLinkBody extends ConsumerStatefulWidget {
  const _InviteLinkBody({required this.workspaceId});

  final String workspaceId;

  @override
  ConsumerState<_InviteLinkBody> createState() => _InviteLinkBodyState();
}

class _InviteLinkBodyState extends ConsumerState<_InviteLinkBody> {
  String? _error;
  bool _busy = false;

  Future<void> _turnOn() => _run(_newLink);

  Future<String> _newLink() async {
    final engine = ref.read(engineAccountProvider);
    final tokens = ref.read(inviteLinkTokensProvider.notifier);
    final token = await engine.workspaceInviteLink(
      workspaceId: widget.workspaceId,
      role: 'member',
    );
    final links = _links(await engine.workspaceInvites(widget.workspaceId));
    if (links.isNotEmpty) tokens.keep(links.last.id, token);
    return token;
  }

  /// The working links, the newest last.
  List<WorkspaceInvite> _links(List<WorkspaceInvite> invites) => [
    for (final invite in invites)
      if (invite.kind == 'link' && !invite.expired) invite,
  ]..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));

  Future<void> _turnOff() async {
    await _run(() async {
      final engine = ref.read(engineAccountProvider);
      final invites = await engine.workspaceInvites(widget.workspaceId);
      for (final invite in invites.where((i) => i.kind == 'link')) {
        await engine.workspaceRevokeInvite(
          workspaceId: widget.workspaceId,
          inviteId: invite.id,
        );
      }
    });
  }

  Future<void> _copy(String base, String? known) async {
    await _run(() async {
      final token = known ?? await _newLink();
      await Clipboard.setData(ClipboardData(text: '$base/invite/$token'));
      if (!mounted) return;
      showToneToast(context, message: 'Invite link copied');
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      ref.invalidate(workspaceInvitesProvider(widget.workspaceId));
    } on Object catch (error) {
      debugPrint('[InviteLinkSheet] link action failed: $error');
      if (mounted) {
        _error = accountErrorText(
          error,
          fallback: "Couldn't change the invite link. Try again.",
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final invites = ref.watch(workspaceInvitesProvider(widget.workspaceId));
    final links = _links(invites.value ?? const []);
    final tokens = ref.watch(inviteLinkTokensProvider);
    final known = links.reversed
        .where((link) => tokens.containsKey(link.id))
        .firstOrNull;
    final on = links.isNotEmpty;
    final base = (ref.watch(syncServerUrlProvider).asData?.value ?? '')
        .replaceAll(RegExp(r'/+$'), '');
    final expiresIn = links.isEmpty
        ? 7
        : (known ?? links.last).expiresAt.difference(DateTime.now()).inDays + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneCard(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Text(
              '$base/invite/••••••••',
              key: const ValueKey('account.invite-link.masked'),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        ToneToggleRow(
          key: MemberKeys.linkToggle,
          title: 'Invite link on',
          subtitle: 'People can join with it',
          value: on,
          enabled: !_busy,
          onChanged: (value) => value ? _turnOn() : _turnOff(),
        ),
        const SizedBox(height: 12),
        ToneCard(
          child: ToneListRow(
            title: 'Expires',
            value: expiresIn == 1 ? 'In 1 day' : 'In $expiresIn days',
            trailingChevron: false,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ToneErrorNote(_error!, size: 13),
        ],
        const SizedBox(height: 16),
        ToneButton(
          key: MemberKeys.copyLink,
          label: 'Copy link',
          expand: true,
          loading: _busy,
          onPressed: !on || _busy || base.isEmpty
              ? null
              : () => _copy(base, tokens[known?.id]),
        ),
      ],
    );
  }
}

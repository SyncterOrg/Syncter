import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../application/workspace_admin_providers.dart';
import '../application/workspace_providers.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'company_sign_in_screen.dart';
import 'gate_ui.dart';

abstract final class PolicyKeys {
  static const require2fa = ValueKey('account.policy.require-2fa');
  static const webApp = ValueKey('account.policy.web-app');
  static const deviceLimit = ValueKey('account.policy.device-limit');
  static const adminApproves = ValueKey('account.policy.admin-approves');
  static const signInLength = ValueKey('account.policy.sign-in-length');
  static const whoCanDelete = ValueKey('account.policy.who-can-delete');
  static const retention = ValueKey('account.policy.retention');
  static const auditLog = ValueKey('account.policy.audit-log');
  static const restoreApproval = ValueKey('account.policy.restore-approval');
  static const sharing = ValueKey('account.policy.sharing');
  static const teamKeys = ValueKey('account.policy.team-keys');
  static const companySignIn = ValueKey('account.policy.company-sign-in');
  static const domainJoin = ValueKey('account.policy.domain-join');
  static const requireApproval = ValueKey('account.restore.require');
  static const approvers = ValueKey('account.restore.approvers');
  static const lifetime = ValueKey('account.restore.lifetime');
  static const saveApprovers = ValueKey('account.restore.save-approvers');
  static const approverPick = ValueKey('account.restore.pick');
}

/// One choice in an option sheet.
class PolicyOption<T> {
  const PolicyOption(this.value, this.label, {this.note});

  final T value;
  final String label;
  final String? note;
}

const _teamKeyOptions = <PolicyOption<String>>[
  PolicyOption(
    'company_sign_in',
    'Trust company sign-in',
    note: 'Automatic for SSO members.',
  ),
  PolicyOption(
    'admin_signed_invites',
    'Admin-signed invites',
    note: 'An admin signs each invite.',
  ),
  PolicyOption(
    'admin_approval',
    'Admin approval',
    note: 'An admin approves each new member.',
  ),
];

const _domainJoinOptions = <PolicyOption<String>>[
  PolicyOption('off', 'Off', note: 'Invite only'),
  PolicyOption(
    'approve_once',
    'Approve once',
    note: 'Admin approves each person once',
  ),
  PolicyOption(
    'automatic',
    'Automatic',
    note: 'Company sign-in vouches for each join at once.',
  ),
];

const _deleteOptions = <PolicyOption<String>>[
  PolicyOption('owner', 'Owner'),
  PolicyOption('admin', 'Admins'),
  PolicyOption('members', 'Per role'),
];

const _sharingOptions = <PolicyOption<String>>[
  PolicyOption('public', 'None'),
  PolicyOption('no_public_links', 'No public links'),
  PolicyOption('inside_workspace', 'Inside only'),
];

const _deviceLimitOptions = <PolicyOption<int>>[
  PolicyOption(0, 'None'),
  PolicyOption(5, '5'),
  PolicyOption(10, '10'),
  PolicyOption(25, '25'),
  PolicyOption(50, '50'),
];

const _signInDayOptions = <PolicyOption<int>>[
  PolicyOption(0, 'No limit'),
  PolicyOption(7, '7 days'),
  PolicyOption(30, '30 days'),
  PolicyOption(90, '90 days'),
];

const _retentionOptions = <PolicyOption<int>>[
  PolicyOption(0, 'Off'),
  PolicyOption(30, '30 days'),
  PolicyOption(90, '90 days'),
  PolicyOption(365, '1 year'),
];

const _lifetimeOptions = <PolicyOption<String>>[
  PolicyOption('one_use', 'One use', note: 'Covers a single restore'),
  PolicyOption('24h', '24 hours'),
  PolicyOption('7d', '7 days'),
  PolicyOption('unlimited', 'Unlimited', note: 'Approval never expires'),
];

String _labelOf<T>(List<PolicyOption<T>> options, T value) {
  for (final o in options) {
    if (o.value == value) return o.label;
  }
  return '';
}

/// Shows the choices as rows; the current one is marked. Returns the picked
/// value, or null when the sheet closes without a pick.
Future<T?> _pickOption<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required T current,
  required List<PolicyOption<T>> options,
}) {
  return showToneSheet<T>(
    context,
    title: title,
    subtitle: subtitle,
    builder: (sheetContext) => ToneCard(
      child: Column(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            ToneListRow(
              key: ValueKey('account.option.${options[i].value}'),
              title: options[i].label,
              subtitle: options[i].note,
              value: options[i].value == current ? 'Current' : null,
              trailingChevron: false,
              onTap: () => Navigator.of(sheetContext).pop(options[i].value),
            ),
          ],
        ],
      ),
    ),
  );
}

Map<String, dynamic> _group(Map<String, dynamic> p, String key) =>
    Map<String, dynamic>.from(p[key] as Map? ?? const <String, dynamic>{});

Map<String, dynamic> _withField(
  Map<String, dynamic> p,
  String group,
  String key,
  Object? value,
) => {
  ...p,
  group: {..._group(p, group), key: value},
};

/// Saves the whole policy object and reloads it. Errors stay on the page as
/// a toast; the page keeps showing the saved policy.
Future<void> _savePolicies(
  BuildContext context,
  WidgetRef ref,
  String workspaceId,
  Map<String, dynamic> next,
) async {
  try {
    await ref
        .read(engineAccountProvider)
        .workspaceSavePolicies(workspaceId: workspaceId, policies: next);
    ref.invalidate(workspacePoliciesProvider(workspaceId));
    if (!context.mounted) return;
    showToneToast(
      context,
      message: 'Policies saved',
      type: ToneToastType.success,
    );
  } on Object catch (error) {
    debugPrint('[PoliciesScreen] save failed: $error');
    if (!context.mounted) return;
    showToneToast(
      context,
      message: accountErrorText(
        error,
        fallback: "Couldn't save the policies. Try again.",
      ),
      type: ToneToastType.error,
    );
  }
}

/// The admin policy page (WS-4). Each change saves at once.
class PoliciesScreen extends ConsumerWidget {
  const PoliciesScreen({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = _find(ref.watch(accountWorkspacesProvider), workspaceId);
    final policies = ref.watch(workspacePoliciesProvider(workspaceId));
    final p = policies.asData?.value;

    return ToneGateScaffold(
      title: 'Policies',
      subtitle: workspace?.name,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (policies.hasError)
            ToneErrorNote(
              accountErrorText(
                policies.error!,
                fallback: "Couldn't load the policies. Try again.",
              ),
              size: 13,
            )
          else if (p == null)
            const Center(child: CircularProgressIndicator())
          else
            ..._sections(context, ref, p),
        ],
      ),
    );
  }

  List<Widget> _sections(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> p,
  ) {
    final canManagePolicies = holdsWorkspacePermission(
      ref.watch(workspaceRolesForProvider(workspaceId)).asData?.value,
      _find(ref.watch(accountWorkspacesProvider), workspaceId),
      'manage_policies',
    );
    void save(Map<String, dynamic> next) =>
        _savePolicies(context, ref, workspaceId, next);
    final devices = _group(p, 'devices');
    final limit = (devices['limit'] as num?)?.toInt() ?? 0;
    final signInDays = (devices['signInDays'] as num?)?.toInt() ?? 0;
    final restore = _group(p, 'restoreApproval');
    final teamKeyMode = p['teamKeyMode'] as String? ?? 'company_sign_in';
    final ssoAutoJoin = p['ssoAutoJoin'] as String? ?? 'approve_once';
    final sharing = p['sharing'] as String? ?? 'public';
    final retention = (p['retentionLockDays'] as num?)?.toInt() ?? 0;
    final who = p['whoCanDelete'] as String? ?? 'members';
    final storages = (p['allowedStorageTypes'] as List<dynamic>? ?? const []);

    return [
      const ToneSectionHeader('Security'),
      ToneCard(
        child: Column(
          children: [
            ToneToggleRow(
              key: PolicyKeys.require2fa,
              title: 'Require 2FA',
              subtitle: 'Second step at sign-in',
              value: p['require2FA'] == true,
              onChanged: (v) => save({...p, 'require2FA': v}),
            ),
            const Divider(height: 1),
            ToneListRow(
              key: PolicyKeys.webApp,
              title: 'Web app for members',
              value: p['blockWebApp'] == true ? 'Blocked' : 'Allowed',
              onTap: () async {
                final picked = await _pickOption<bool>(
                  context,
                  title: 'Web app for members',
                  current: p['blockWebApp'] == true,
                  options: const [
                    PolicyOption(false, 'Allowed'),
                    PolicyOption(true, 'Blocked'),
                  ],
                );
                if (picked != null && context.mounted) {
                  save({...p, 'blockWebApp': picked});
                }
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      const ToneSectionHeader('Devices'),
      ToneCard(
        child: Column(
          children: [
            ToneListRow(
              key: PolicyKeys.deviceLimit,
              title: 'Device limit',
              value: limit == 0 ? 'None' : '$limit',
              onTap: () async {
                final picked = await _pickOption<int>(
                  context,
                  title: 'Device limit',
                  current: limit,
                  options: _deviceLimitOptions,
                );
                if (picked != null && context.mounted) {
                  save(_withField(p, 'devices', 'limit', picked));
                }
              },
            ),
            const Divider(height: 1),
            ToneToggleRow(
              key: PolicyKeys.adminApproves,
              title: 'Admin approves devices',
              subtitle: 'New devices wait for an admin',
              value: devices['adminApproval'] == true,
              onChanged: (v) =>
                  save(_withField(p, 'devices', 'adminApproval', v)),
            ),
            const Divider(height: 1),
            ToneListRow(
              key: PolicyKeys.signInLength,
              title: 'Sign-in length',
              value: _labelOf(_signInDayOptions, signInDays),
              onTap: () async {
                final picked = await _pickOption<int>(
                  context,
                  title: 'Sign-in length',
                  current: signInDays,
                  options: _signInDayOptions,
                );
                if (picked != null && context.mounted) {
                  save(_withField(p, 'devices', 'signInDays', picked));
                }
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      const ToneSectionHeader('Data'),
      ToneCard(
        child: Column(
          children: [
            ToneListRow(
              key: PolicyKeys.whoCanDelete,
              title: 'Who can delete',
              value: _labelOf(_deleteOptions, who),
              onTap: () async {
                final picked = await _pickOption<String>(
                  context,
                  title: 'Who can delete',
                  current: who,
                  options: _deleteOptions,
                );
                if (picked != null && context.mounted) {
                  save({...p, 'whoCanDelete': picked});
                }
              },
            ),
            const Divider(height: 1),
            ToneListRow(
              key: PolicyKeys.retention,
              title: 'Retention lock',
              subtitle: retention == 0 ? null : 'Nobody can shorten it',
              value: _labelOf(_retentionOptions, retention),
              onTap: () async {
                final picked = await _pickOption<int>(
                  context,
                  title: 'Retention lock',
                  subtitle: 'Nobody can shorten it.',
                  current: retention,
                  options: _retentionOptions,
                );
                if (picked != null && context.mounted) {
                  save({...p, 'retentionLockDays': picked});
                }
              },
            ),
            const Divider(height: 1),
            ToneToggleRow(
              key: PolicyKeys.auditLog,
              title: 'Audit log',
              subtitle: 'Admins read it on their devices',
              value: p['auditLog'] == true,
              onChanged: (v) => save({...p, 'auditLog': v}),
            ),
            const Divider(height: 1),
            ToneListRow(
              title: 'Allowed storage',
              value: storages.isEmpty ? 'All' : storages.join(', '),
              trailingChevron: false,
            ),
            const Divider(height: 1),
            ToneListRow(
              key: PolicyKeys.restoreApproval,
              title: 'Restore approval',
              subtitle: 'Asks an admin first',
              value: restore['required'] == true ? 'On' : 'Off',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      RestoreApprovalPolicyScreen(workspaceId: workspaceId),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      const ToneSectionHeader('Sharing'),
      ToneCard(
        child: ToneListRow(
          key: PolicyKeys.sharing,
          title: 'Sharing limits',
          subtitle: sharing == 'public' ? null : 'No public links',
          value: _labelOf(_sharingOptions, sharing),
          onTap: () async {
            final picked = await _pickOption<String>(
              context,
              title: 'Sharing limits',
              current: sharing,
              options: _sharingOptions,
            );
            if (picked != null && context.mounted) {
              save({...p, 'sharing': picked});
            }
          },
        ),
      ),
      const SizedBox(height: 20),
      const ToneSectionHeader('Sign-in'),
      ToneCard(
        child: Column(
          children: [
            ToneListRow(
              key: PolicyKeys.teamKeys,
              title: 'Team keys',
              subtitle: teamKeyMode == 'company_sign_in'
                  ? 'Default: trust company sign-in'
                  : _labelOf(_teamKeyOptions, teamKeyMode),
              onTap: () async {
                final picked = await _pickOption<String>(
                  context,
                  title: 'Team keys',
                  subtitle: 'How new members get the team key.',
                  current: teamKeyMode,
                  options: _teamKeyOptions,
                );
                if (picked != null && context.mounted) {
                  save({...p, 'teamKeyMode': picked});
                }
              },
            ),
            const Divider(height: 1),
            ToneListRow(
              key: PolicyKeys.companySignIn,
              title: 'Company sign-in',
              subtitle: 'OpenID Connect and domains',
              trailingChevron: canManagePolicies,
              onTap: canManagePolicies
                  ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            CompanySignInScreen(workspaceId: workspaceId),
                      ),
                    )
                  : null,
            ),
            const Divider(height: 1),
            ToneListRow(
              key: PolicyKeys.domainJoin,
              title: 'Domain auto-join',
              subtitle: _domainJoinOptions
                  .firstWhere(
                    (o) => o.value == ssoAutoJoin,
                    orElse: () => _domainJoinOptions[1],
                  )
                  .note,
              onTap: () async {
                final picked = await _pickOption<String>(
                  context,
                  title: 'Domain auto-join',
                  subtitle: 'How people with your email domain join.',
                  current: ssoAutoJoin,
                  options: _domainJoinOptions,
                );
                if (picked != null && context.mounted) {
                  save({...p, 'ssoAutoJoin': picked});
                }
              },
            ),
          ],
        ),
      ),
    ];
  }
}

/// The restore approval rule of a workspace (WS-5): whether a whole-backup
/// restore or download needs approval, who approves, and how long it lasts.
class RestoreApprovalPolicyScreen extends ConsumerWidget {
  const RestoreApprovalPolicyScreen({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(workspacePoliciesProvider(workspaceId)).asData?.value;
    final restore = p == null
        ? const <String, dynamic>{}
        : _group(p, 'restoreApproval');
    final approverIds = [
      for (final id in restore['approverIds'] as List<dynamic>? ?? const [])
        if (id is String) id,
    ];
    final members = ref.watch(workspaceMembersProvider(workspaceId)).asData;
    final names = [
      for (final m in members?.value ?? const <AccountMember>[])
        if (approverIds.contains(m.userId)) m.email,
    ];
    final isRequired = restore['required'] == true;
    final lifetime = restore['lifetime'] as String? ?? '24h';

    return ToneGateScaffold(
      title: 'Restore approval',
      subtitle: 'Whole-backup restore and bulk download.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: p == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ToneCard(
                  child: ToneToggleRow(
                    key: PolicyKeys.requireApproval,
                    title: 'Require approval',
                    value: isRequired,
                    onChanged: (v) {
                      if (v && approverIds.isEmpty) {
                        showToneToast(
                          context,
                          message: 'Choose who approves first.',
                          type: ToneToastType.error,
                        );
                        return;
                      }
                      _save(context, ref, p, {...restore, 'required': v});
                    },
                  ),
                ),
                const ToneNote(
                  'Applies to a whole-backup restore and to bulk downloads.',
                ),
                const SizedBox(height: 20),
                const ToneSectionHeader('Approvers'),
                ToneCard(
                  child: ToneListRow(
                    key: PolicyKeys.approvers,
                    title: 'Who approves',
                    subtitle: names.isEmpty ? null : names.join(', '),
                    value: names.isEmpty ? 'None' : '${names.length}',
                    onTap: () => _pickApprovers(context, ref, p, members),
                  ),
                ),
                const SizedBox(height: 20),
                const ToneSectionHeader('Approval'),
                ToneCard(
                  child: ToneListRow(
                    key: PolicyKeys.lifetime,
                    title: 'Approval lasts',
                    value: _labelOf(_lifetimeOptions, lifetime),
                    onTap: () async {
                      final picked = await _pickOption<String>(
                        context,
                        title: 'Approval lasts',
                        subtitle: 'Set for this workspace.',
                        current: lifetime,
                        options: _lifetimeOptions,
                      );
                      if (picked != null && context.mounted) {
                        _save(context, ref, p, {
                          ...restore,
                          'lifetime': picked,
                        });
                      }
                    },
                  ),
                ),
                const ToneNote(
                  'Only the approvers get the request. Copying a team backup into another backup follows the same rule.',
                ),
              ],
            ),
    );
  }

  void _save(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> policies,
    Map<String, dynamic> restore,
  ) {
    unawaited(
      _savePolicies(context, ref, workspaceId, {
        ...policies,
        'restoreApproval': restore,
      }),
    );
  }

  Future<void> _pickApprovers(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> policies,
    AsyncValue<List<AccountMember>>? members,
  ) async {
    final restore = _group(policies, 'restoreApproval');
    final chosen = {
      for (final id in restore['approverIds'] as List<dynamic>? ?? const [])
        if (id is String) id,
    };
    final active = (members?.value ?? const <AccountMember>[])
        .where((m) => m.status == 'active')
        .toList(growable: false);
    if (!context.mounted) return;
    final picked = await showToneSheet<Set<String>>(
      context,
      title: 'Who approves',
      subtitle: 'Approvers see the request and decide.',
      builder: (sheetContext) => _ApproverPicker(
        members: active,
        initial: chosen,
        onDone: (ids) => Navigator.of(sheetContext).pop(ids),
      ),
    );
    if (picked == null || !context.mounted) return;
    _save(context, ref, policies, {
      ...restore,
      'approverIds': picked.toList(growable: false),
    });
  }
}

class _ApproverPicker extends StatefulWidget {
  const _ApproverPicker({
    required this.members,
    required this.initial,
    required this.onDone,
  });

  final List<AccountMember> members;
  final Set<String> initial;
  final ValueChanged<Set<String>> onDone;

  @override
  State<_ApproverPicker> createState() => _ApproverPickerState();
}

class _ApproverPickerState extends State<_ApproverPicker> {
  late final Set<String> _chosen = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneCard(
          child: Column(
            children: [
              for (var i = 0; i < widget.members.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ToneCheckboxRow(
                  key: ValueKey(
                    'account.restore.pick.${widget.members[i].userId}',
                  ),
                  label: widget.members[i].email,
                  value: _chosen.contains(widget.members[i].userId),
                  onChanged: (v) => setState(() {
                    if (v) {
                      _chosen.add(widget.members[i].userId);
                    } else {
                      _chosen.remove(widget.members[i].userId);
                    }
                  }),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        ToneButton(
          key: PolicyKeys.saveApprovers,
          label: 'Save',
          expand: true,
          onPressed: () => widget.onDone(_chosen),
        ),
      ],
    );
  }
}

AccountWorkspace? _find(AsyncValue<List<AccountWorkspace>> list, String id) {
  for (final w in list.asData?.value ?? const <AccountWorkspace>[]) {
    if (w.id == id) return w;
  }
  return null;
}

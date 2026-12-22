import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class HandOverKeys {
  static const continueButton = ValueKey('account.hand-over.continue');
  static const confirm = ValueKey('account.hand-over.confirm');
}

/// Hands each owned workspace to another active member, one after the other.
/// Pops with `true` when every workspace has a new owner.
class HandOverScreen extends ConsumerStatefulWidget {
  const HandOverScreen({super.key, required this.workspaces});

  final List<OwnedWorkspace> workspaces;

  @override
  ConsumerState<HandOverScreen> createState() => _HandOverScreenState();
}

class _HandOverScreenState extends ConsumerState<HandOverScreen> {
  int _index = 0;
  List<AccountMember>? _members;
  String? _selected;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMembers());
  }

  OwnedWorkspace get _workspace => widget.workspaces[_index];

  /// The active members of the current workspace, other than its owner.
  /// Admins are listed first, as on the board.
  List<AccountMember> _candidates(List<AccountMember> members) {
    return members
        .where((m) => m.status == 'active' && m.role != 'Owner')
        .toList(growable: false);
  }

  Future<void> _loadMembers() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _members = null;
      _selected = null;
    });
    try {
      final members = await ref
          .read(engineAccountProvider)
          .workspaceMembers(_workspace.id);
      if (!mounted) return;
      setState(() => _members = _candidates(members));
    } on Object catch (error) {
      debugPrint('[HandOverScreen] members failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't load the members. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  AccountMember? get _chosen {
    final members = _members;
    final id = _selected;
    if (members == null || id == null) return null;
    for (final member in members) {
      if (member.userId == id) return member;
    }
    return null;
  }

  Future<void> _confirm() async {
    final chosen = _chosen;
    if (chosen == null || _busy) return;
    final confirmed = await showToneSheet<bool>(
      context,
      title: 'Hand over to ${chosen.email}?',
      subtitle: '${chosen.email} becomes the owner of ${_workspace.name}.',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneButton(
            key: HandOverKeys.confirm,
            label: 'Hand over ownership',
            expand: true,
            onPressed: () => Navigator.of(sheetContext).pop(true),
          ),
          const SizedBox(height: 12),
          ToneGateLink(
            label: 'Not now',
            alignEnd: false,
            bottomGap: 0,
            onTap: () => Navigator.of(sheetContext).pop(false),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(engineAccountProvider)
          .workspaceHandOver(workspaceId: _workspace.id, userId: chosen.userId);
      if (!mounted) return;
      showToneToast(
        context,
        message: '${chosen.email} owns ${_workspace.name} now',
        type: ToneToastType.success,
      );
      if (_index + 1 < widget.workspaces.length) {
        setState(() => _index += 1);
        await _loadMembers();
      } else {
        Navigator.of(context).pop(true);
      }
    } on Object catch (error) {
      debugPrint('[HandOverScreen] hand over failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: "Couldn't hand over ownership. Try again.",
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final members = _members;
    final admins = [
      if (members != null)
        for (final m in members)
          if (m.role == 'Admin') m,
    ];
    final others = [
      if (members != null)
        for (final m in members)
          if (m.role != 'Admin') m,
    ];
    return ToneGateScaffold(
      title: 'Hand over ownership',
      subtitle: 'Choose who owns ${_workspace.name} next.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (members == null && _error == null)
            const Center(child: CircularProgressIndicator())
          else if (members == null)
            ToneGateRetry(message: _error!, onRetry: _loadMembers)
          else if (members.isEmpty)
            const ToneNote('Nobody can take over yet. Invite somebody first.')
          else ...[
            if (admins.isNotEmpty) ...[
              const ToneSectionHeader('Admins'),
              _memberGroup(admins),
              const SizedBox(height: 16),
            ],
            if (others.isNotEmpty) ...[
              const ToneSectionHeader('Members'),
              _memberGroup(others),
              const SizedBox(height: 16),
            ],
          ],
          if (members != null && _error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 16),
          ToneButton(
            key: HandOverKeys.continueButton,
            label: 'Continue',
            expand: true,
            loading: _busy,
            onPressed: _chosen == null || _busy ? null : _confirm,
          ),
        ],
      ),
    );
  }

  Widget _memberGroup(List<AccountMember> rows) {
    return ToneCard(
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            ToneListRow(
              key: ValueKey('account.hand-over.${rows[i].userId}'),
              title: rows[i].email,
              subtitle: rows[i].role,
              trailingChevron: false,
              selected: _selected == rows[i].userId,
              trailing: _selected == rows[i].userId
                  ? Icon(Icons.check, color: context.mono.ink, size: 18)
                  : null,
              onTap: _busy
                  ? null
                  : () => setState(() => _selected = rows[i].userId),
            ),
          ],
        ],
      ),
    );
  }
}

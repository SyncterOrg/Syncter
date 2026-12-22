import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_choice_chip.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../application/workspace_admin_providers.dart';
import '../data/workspace_admin_models.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class AuditKeys {
  static const search = ValueKey('account.audit.search');
  static const more = ValueKey('account.audit.more');
  static const chipAll = ValueKey('account.audit.chip.all');
  static const chipRestores = ValueKey('account.audit.chip.restore');
  static const chipDeletes = ValueKey('account.audit.chip.delete');
  static const chipMembers = ValueKey('account.audit.chip.member');
}

const _chips = <({String kind, String label, ValueKey<String> key})>[
  (kind: '', label: 'All', key: AuditKeys.chipAll),
  (kind: 'restore', label: 'Restores', key: AuditKeys.chipRestores),
  (kind: 'delete', label: 'Deletes', key: AuditKeys.chipDeletes),
  (kind: 'member', label: 'Members', key: AuditKeys.chipMembers),
];

/// The sentence for one entry. The engine writes codes; the app words them.
String auditSentence(AuditEntry e) {
  final who = e.actorEmail.isEmpty ? 'Someone' : e.actorEmail;
  final target = e.targetEmail.isEmpty ? 'a member' : e.targetEmail;
  return switch (e.action) {
    'workspace_created' => '$who created the workspace',
    'workspace_renamed' => '$who renamed the workspace',
    'workspace_left' => '$who left the workspace',
    'ownership_handed_over' => '$who handed over ownership to $target',
    'member_invited' => '$who invited $target',
    'invite_link_made' => '$who made an invite link',
    'member_joined' => '$who joined the workspace',
    'member_approved' => '$who approved $target',
    'member_role_changed' => "$who changed $target's role",
    'member_removed' => '$who removed $target',
    'role_saved' => '$who saved a role',
    'role_deleted' => '$who deleted a role',
    'policies_saved' => '$who changed a policy',
    'restore_requested' => '$who asked to restore a backup',
    'restore_approved' => '$who approved a restore',
    'restore_denied' => '$who declined a restore',
    'restore_used' => '$who restored a backup',
    _ => '$who made a change',
  };
}

String _kindLabel(String kind) => switch (kind) {
  'restore' => 'Restored',
  'delete' => 'Deleted',
  'member' => 'Members',
  _ => 'Settings',
};

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// "Today 09:12", "Yesterday 17:40", "Mon 11:05", then the date.
String auditWhen(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(n.year, n.month, n.day);
  final days = today.difference(day).inDays;
  if (days == 0) return 'Today ${_hhmm(at)}';
  if (days == 1) return 'Yesterday ${_hhmm(at)}';
  if (days < 7) return '${_weekdays[at.weekday - 1]} ${_hhmm(at)}';
  return '${at.day}/${at.month}/${at.year} ${_hhmm(at)}';
}

String _longWhen(DateTime at) {
  final now = DateTime.now();
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(now.year, now.month, now.day);
  final prefix = day == today ? 'Today' : auditWhen(at).split(' ').first;
  return '$prefix, ${_hhmm(at)}';
}

bool _matches(AuditEntry e, String query) {
  if (query.isEmpty) return true;
  final q = query.toLowerCase();
  bool has(String s) => s.toLowerCase().contains(q);
  return has(auditSentence(e)) ||
      has(e.action) ||
      has(e.actorEmail) ||
      has(e.targetEmail) ||
      has(e.backupId) ||
      has(e.backupName) ||
      e.files.any(has);
}

/// The audit log of one workspace (WS-7). Admins only: the server refuses
/// other readers and the role check hides the page for them.
class AuditLogScreen extends ConsumerStatefulWidget {
  const AuditLogScreen({
    super.key,
    required this.workspaceId,
    required this.workspaceName,
  });

  final String workspaceId;
  final String workspaceName;

  @override
  ConsumerState<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends ConsumerState<AuditLogScreen> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final log = ref.watch(auditLogProvider(widget.workspaceId));
    final kind = ref.read(auditLogProvider(widget.workspaceId).notifier).kind;
    final query = _search.text.trim();
    final page = log.asData?.value;
    final shown = [
      for (final e in page?.entries ?? const <AuditEntry>[])
        if (_matches(e, query)) e,
    ];

    return ToneGateScaffold(
      title: 'Audit log',
      subtitle: 'Admins only. Searched on this device.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: AuditKeys.search,
            controller: _search,
            hint: 'Search people, backups or files',
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final chip in _chips)
                ToneChoiceChip(
                  key: chip.key,
                  label: chip.label,
                  selected: kind == chip.kind,
                  onTap: () => ref
                      .read(auditLogProvider(widget.workspaceId).notifier)
                      .setKind(chip.kind),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (log.hasError)
            ToneErrorNote(
              accountErrorText(
                log.error!,
                fallback: "Couldn't load the audit log. Try again.",
              ),
              size: 13,
            )
          else if (!log.hasValue)
            const Center(child: CircularProgressIndicator())
          else if (query.isNotEmpty) ...[
            ToneSectionHeader(
              '${shown.length} ${shown.length == 1 ? 'result' : 'results'}',
            ),
            if (shown.isEmpty)
              _NoResults()
            else
              _EntryCard(
                entries: shown,
                workspaceName: widget.workspaceName,
                onTap: (e) => _showEntry(context, e),
              ),
            // The search sees the loaded pages only.
            if (page!.nextBefore > 0) ...[
              const SizedBox(height: 16),
              _more('Search older entries'),
            ],
          ] else if (page!.entries.isEmpty)
            const ToneNote('Nothing logged yet.')
          else ...[
            _EntryCard(
              entries: page.entries,
              workspaceName: widget.workspaceName,
              onTap: (e) => _showEntry(context, e),
            ),
            if (page.nextBefore > 0) ...[
              const SizedBox(height: 16),
              _more('Show more'),
            ],
          ],
        ],
      ),
    );
  }

  Widget _more(String label) => ToneButton(
    key: AuditKeys.more,
    label: label,
    kind: ToneButtonKind.secondary,
    expand: true,
    onPressed: _loadMore,
  );

  Future<void> _loadMore() async {
    try {
      await ref.read(auditLogProvider(widget.workspaceId).notifier).loadMore();
    } on Object catch (error) {
      debugPrint('[AuditLogScreen] load more failed: ${error.runtimeType}');
      if (!mounted) return;
      showToneToast(
        context,
        message: accountErrorText(
          error,
          fallback: "Couldn't load more. Try again.",
        ),
        type: ToneToastType.error,
      );
    }
  }

  void _showEntry(BuildContext context, AuditEntry e) {
    final backup = e.backupName.isEmpty ? null : e.backupName;
    showToneSheet<void>(
      context,
      title: auditSentence(e),
      subtitle: '${_longWhen(e.at)} · Admins only.',
      builder: (_) => ToneCard(
        child: Column(
          children: [
            ToneListRow(
              title: 'What',
              value: _kindLabel(e.kind),
              trailingChevron: false,
            ),
            const Divider(height: 1),
            ToneListRow(
              title: 'Who',
              value: e.actorEmail.isEmpty ? '—' : e.actorEmail,
              trailingChevron: false,
            ),
            const Divider(height: 1),
            ToneListRow(
              title: 'When',
              value: _longWhen(e.at),
              trailingChevron: false,
            ),
            if (backup != null) ...[
              const Divider(height: 1),
              ToneListRow(
                title: 'Backup',
                value: backup,
                trailingChevron: false,
              ),
            ],
            if (e.files.isNotEmpty) ...[
              const Divider(height: 1),
              ToneListRow(
                title: 'Files',
                subtitle: e.fileCount > e.files.length
                    ? '${e.files.join(', ')} and ${e.fileCount - e.files.length} more'
                    : e.files.join(', '),
                trailingChevron: false,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.entries,
    required this.onTap,
    this.workspaceName = '',
  });

  final List<AuditEntry> entries;
  final String workspaceName;
  final ValueChanged<AuditEntry> onTap;

  @override
  Widget build(BuildContext context) {
    return ToneCard(
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            ToneListRow(
              key: ValueKey('account.audit.entry.${entries[i].id}'),
              title: auditSentence(entries[i]),
              subtitle:
                  '${auditWhen(entries[i].at)} · '
                  '${entries[i].backupName.isEmpty ? workspaceName : entries[i].backupName}',
              onTap: () => onTap(entries[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _NoResults extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 24),
        const ToneIllustration(ToneIllustrationSubject.search, size: 140),
        const SizedBox(height: 12),
        Text(
          'No entries found',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        const ToneNote('Try another person, backup or file name.'),
      ],
    );
  }
}

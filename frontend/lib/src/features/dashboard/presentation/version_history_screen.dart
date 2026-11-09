import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import 'snapshot_diff_screen.dart';
import 'snapshot_manage_screen.dart';

class VersionHistoryScreen extends StatelessWidget {
  final RepositoryConfig repository;
  final SnapshotGroup group;

  const VersionHistoryScreen({
    super.key,
    required this.repository,
    required this.group,
  });

  @override
  Widget build(BuildContext context) {
    final versions = group.versions;
    final host = group.hostname.trim().isEmpty
        ? repository.name
        : group.hostname;

    return QuietPage(
      maxWidth: 720,
      vertical: 48,
      scrollable: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: group.displayLabel,
            subtitle: host,
            compactTitle: true,
            onBack: () => Navigator.of(context).maybePop(),
            actions: [
              QuietLink(
                label: 'Manage',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SnapshotManageScreen(
                      repository: repository,
                      group: group,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 40),
          const QuietSectionLabel('Versions'),
          Expanded(
            child: versions.isEmpty
                ? const QuietEmptyState(
                    title: 'No versions',
                    body: 'This backup target has no versions yet.',
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 32),
                    itemCount: versions.length,
                    itemBuilder: (context, index) {
                      final snapshot = versions[index];
                      final hasOlder = index + 1 < versions.length;
                      final shortId = snapshot.id.length >= 8
                          ? snapshot.id.substring(0, 8)
                          : snapshot.id;

                      return _VersionRow(
                        snapshot: snapshot,
                        isLatest: index == 0,
                        isLast: index == versions.length - 1,
                        onBrowse: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SnapshotBrowserScreen(
                                snapshotID: snapshot.id,
                                password: repository.password,
                                snapshotLabel: shortId,
                                repository: repository,
                              ),
                            ),
                          );
                        },
                        onDiff: hasOlder
                            ? () {
                                final older = versions[index + 1];
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => SnapshotDiffScreen(
                                      repository: repository,
                                      snapshotOld: older,
                                      snapshotNew: snapshot,
                                    ),
                                  ),
                                );
                              }
                            : null,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _VersionRow extends StatelessWidget {
  final SnapshotSummary snapshot;
  final bool isLatest;
  final bool isLast;
  final VoidCallback onBrowse;
  final VoidCallback? onDiff;

  const _VersionRow({
    required this.snapshot,
    required this.isLatest,
    required this.isLast,
    required this.onBrowse,
    this.onDiff,
  });

  @override
  Widget build(BuildContext context) {
    final shortId = snapshot.id.length >= 8
        ? snapshot.id.substring(0, 8)
        : snapshot.id;
    final details = <String>[_formatTime(snapshot.time)];
    if (snapshot.tags.isNotEmpty) {
      details.add(snapshot.tags.join(' · '));
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onBrowse,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: context.quietHair),
              bottom: isLast
                  ? BorderSide(color: context.quietHair)
                  : BorderSide.none,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          shortId,
                          style: context.codeTextStyle(
                            context.quietBodySm.copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: context.quietInk,
                            ),
                          ),
                        ),
                        if (isLatest) ...[
                          const SizedBox(width: 10),
                          Text('Latest', style: context.quietHint),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      details.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.quietBodySm.copyWith(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              if (onDiff != null) ...[
                const SizedBox(width: 12),
                QuietLink(label: 'Diff', onTap: onDiff),
              ],
              const SizedBox(width: 8),
              QuietGlyph('chevron-right', size: 15, color: context.quietFaint),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }
}

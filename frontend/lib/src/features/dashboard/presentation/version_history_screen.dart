import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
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
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final colorScheme = theme.colorScheme;
    final versions = group.versions;

    return Scaffold(
      appBar: AppBar(
        title: Text(group.displayLabel),
        actions: [
          IconButton(
            tooltip: 'Manage snapshots',
            icon: const Icon(Icons.delete_sweep_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    SnapshotManageScreen(repository: repository, group: group),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header info
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(
                    alpha: appTheme.borderOpacity,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(
                        alpha: appTheme.iconContainerOpacity,
                      ),
                      borderRadius: BorderRadius.circular(
                        appTheme.iconContainerRadius - 4,
                      ),
                    ),
                    child: Icon(
                      Icons.layers_rounded,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${versions.length} versions',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${group.hostname} • ${group.paths.join(', ')}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: appTheme.mutedMedium,
                            ),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Version timeline
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              itemCount: versions.length,
              itemBuilder: (context, index) {
                final sn = versions[index];
                final isFirst = index == 0;
                final isLast = index == versions.length - 1;
                final hasPrevious = index + 1 < versions.length;

                return _VersionTimelineTile(
                  snapshot: sn,
                  isLatest: isFirst,
                  isLast: isLast,
                  onBrowse: () {
                    final shortId = sn.id.length >= 8
                        ? sn.id.substring(0, 8)
                        : sn.id;
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SnapshotBrowserScreen(
                          snapshotID: sn.id,
                          password: repository.password,
                          snapshotLabel: shortId,
                          repository: repository,
                        ),
                      ),
                    );
                  },
                  onDiff: hasPrevious
                      ? () {
                          final older = versions[index + 1];
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SnapshotDiffScreen(
                                repository: repository,
                                snapshotOld: older,
                                snapshotNew: sn,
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

class _VersionTimelineTile extends StatelessWidget {
  final SnapshotSummary snapshot;
  final bool isLatest;
  final bool isLast;
  final VoidCallback onBrowse;
  final VoidCallback? onDiff;

  const _VersionTimelineTile({
    required this.snapshot,
    required this.isLatest,
    required this.isLast,
    required this.onBrowse,
    this.onDiff,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final shortId = snapshot.id.length >= 8
        ? snapshot.id.substring(0, 8)
        : snapshot.id;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Timeline indicator
          SizedBox(
            width: 40,
            child: Column(
              children: [
                if (!isLatest)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: colorScheme.outlineVariant,
                    ),
                  ),
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isLatest
                        ? colorScheme.primary
                        : colorScheme.outlineVariant,
                    border: isLatest
                        ? Border.all(
                            color: colorScheme.primary.withValues(alpha: 0.3),
                            width: 3,
                          )
                        : null,
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: colorScheme.outlineVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Content card
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: isLatest
                        ? colorScheme.primary.withValues(alpha: 0.4)
                        : colorScheme.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (isLatest) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.primary.withValues(
                                  alpha: 0.16,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'LATEST',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            shortId,
                            style: context.codeTextStyle(
                              theme.textTheme.bodyMedium,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            _formatTime(snapshot.time),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: appTheme.mutedMedium,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (snapshot.tags.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 4,
                          children: snapshot.tags
                              .map(
                                (t) => Chip(
                                  label: Text(t),
                                  visualDensity: VisualDensity.compact,
                                  labelStyle: theme.textTheme.labelSmall,
                                  side: BorderSide.none,
                                  backgroundColor: colorScheme
                                      .secondaryContainer
                                      .withValues(alpha: 0.5),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: onBrowse,
                            icon: const Icon(
                              Icons.folder_open_rounded,
                              size: 18,
                            ),
                            label: const Text('Browse'),
                          ),
                          if (onDiff != null) ...[
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: onDiff,
                              icon: const Icon(
                                Icons.compare_arrows_rounded,
                                size: 18,
                              ),
                              label: const Text('Diff'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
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

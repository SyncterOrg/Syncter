import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/snapshot_version_controller.dart';
import '../domain/diff_result.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_summary.dart';

class SnapshotDiffScreen extends ConsumerWidget {
  final RepositoryConfig repository;
  final SnapshotSummary snapshotOld;
  final SnapshotSummary snapshotNew;

  const SnapshotDiffScreen({
    super.key,
    required this.repository,
    required this.snapshotOld,
    required this.snapshotNew,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final diffAsync = ref.watch(
      snapshotDiffProvider(
        snapshotId1: snapshotOld.id,
        snapshotId2: snapshotNew.id,
        password: repository.password,
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Snapshot Diff'),
      ),
      body: diffAsync.when(
        data: (diff) => _DiffContent(
          diff: diff,
          snapshotOld: snapshotOld,
          snapshotNew: snapshotNew,
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded,
                    size: 48, color: colorScheme.error),
                const SizedBox(height: 12),
                Text(
                  'Failed to compute diff',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  '$error',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.62),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DiffContent extends StatelessWidget {
  final DiffResult diff;
  final SnapshotSummary snapshotOld;
  final SnapshotSummary snapshotNew;

  const _DiffContent({
    required this.diff,
    required this.snapshotOld,
    required this.snapshotNew,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final shortOld = snapshotOld.id.length >= 8
        ? snapshotOld.id.substring(0, 8)
        : snapshotOld.id;
    final shortNew = snapshotNew.id.length >= 8
        ? snapshotNew.id.substring(0, 8)
        : snapshotNew.id;

    return CustomScrollView(
      slivers: [
        // Stats header
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.compare_arrows_rounded,
                          color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$shortOld → $shortNew',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _StatChip(
                        label: '${diff.stats.changedFiles} changed',
                        color: colorScheme.tertiary,
                      ),
                      const SizedBox(width: 8),
                      _StatChip(
                        label: '+${diff.stats.added.files} added',
                        color: Colors.green,
                      ),
                      const SizedBox(width: 8),
                      _StatChip(
                        label: '-${diff.stats.removed.files} removed',
                        color: colorScheme.error,
                      ),
                    ],
                  ),
                  if (diff.stats.added.bytes > 0 ||
                      diff.stats.removed.bytes > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      '+${_formatBytes(diff.stats.added.bytes)} / '
                      '-${_formatBytes(diff.stats.removed.bytes)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: colorScheme.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),

        // Changes list
        if (diff.changes.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.check_circle_outline_rounded,
                        size: 48,
                        color:
                            colorScheme.onSurface.withValues(alpha: 0.35)),
                    const SizedBox(height: 12),
                    Text(
                      'No file changes between these snapshots',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: diff.changes.length,
            itemBuilder: (context, index) {
              final change = diff.changes[index];
              return _DiffChangeTile(change: change);
            },
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 32)),
      ],
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final Color color;

  const _StatChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _DiffChangeTile extends StatelessWidget {
  final DiffChange change;

  const _DiffChangeTile({required this.change});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (icon, color, label) = _modifierInfo(change.modifier, colorScheme);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              change.path,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  (IconData, Color, String) _modifierInfo(
      String modifier, ColorScheme cs) {
    switch (modifier) {
      case '+':
        return (Icons.add_rounded, Colors.green, 'Added');
      case '-':
        return (Icons.remove_rounded, cs.error, 'Removed');
      case 'U':
        return (Icons.edit_rounded, cs.tertiary, 'Modified');
      case 'T':
        return (Icons.swap_horiz_rounded, Colors.orange, 'Type changed');
      default:
        return (Icons.help_outline_rounded, cs.onSurface, modifier);
    }
  }
}

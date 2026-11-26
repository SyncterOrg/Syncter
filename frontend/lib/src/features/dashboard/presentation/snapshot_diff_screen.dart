import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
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
    final diffAsync = ref.watch(
      snapshotDiffProvider(
        snapshotId1: snapshotOld.id,
        snapshotId2: snapshotNew.id,
        password: repository.password,
      ),
    );

    return QuietPage(
      maxWidth: 880,
      vertical: 48,
      scrollable: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: 'Compare versions',
            subtitle:
                '${formatVersionTime(context, snapshotOld.time)} → '
                '${formatVersionTime(context, snapshotNew.time)} · '
                '${repository.name}',
            compactTitle: true,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 32),
          Expanded(
            child: diffAsync.when(
              data: (diff) => _DiffContent(diff: diff),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => SingleChildScrollView(
                child: QuietEmptyState(
                  title: 'Could not compute diff',
                  body: uiErrorMessage(
                    error,
                    fallback: 'The versions could not be compared. Try again.',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiffContent extends StatelessWidget {
  final DiffResult diff;

  const _DiffContent({required this.diff});

  @override
  Widget build(BuildContext context) {
    final addedBytes = diff.stats.added.bytes;
    final removedBytes = diff.stats.removed.bytes;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            Text(
              '${diff.stats.changedFiles} changed',
              style: context.quietBodySm,
            ),
            Text(
              '+${diff.stats.added.files} added',
              style: context.quietBodySm,
            ),
            Text(
              '-${diff.stats.removed.files} removed',
              style: context.quietBodySm,
            ),
          ],
        ),
        if (addedBytes > 0 || removedBytes > 0) ...[
          const SizedBox(height: 8),
          Text(
            '+${_formatBytes(addedBytes)} / -${_formatBytes(removedBytes)}',
            style: context.codeTextStyle(context.quietHint),
          ),
        ],
        const SizedBox(height: 24),
        if (diff.changes.isEmpty)
          const QuietEmptyState(
            title: 'No file changes',
            body: 'These versions contain the same files.',
          )
        else ...[
          const QuietSectionLabel('Files'),
          for (var index = 0; index < diff.changes.length; index++)
            _DiffChangeRow(
              change: diff.changes[index],
              isLast: index == diff.changes.length - 1,
            ),
        ],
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

class _DiffChangeRow extends StatelessWidget {
  final DiffChange change;
  final bool isLast;

  const _DiffChangeRow({required this.change, required this.isLast});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (symbol, color, label) = _modifierInfo(context, colorScheme);

    return Semantics(
      container: true,
      label: '$label ${change.path}',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 12),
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
            SizedBox(
              width: 20,
              child: Text(
                symbol,
                style: context.codeTextStyle(
                  context.quietBodySm.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  color: color,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                change.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.codeTextStyle(context.quietBodySm),
              ),
            ),
          ],
        ),
      ),
    );
  }

  (String, Color, String) _modifierInfo(BuildContext context, ColorScheme cs) {
    switch (change.modifier) {
      case '+':
        return ('+', context.quietMuted, 'Added');
      case '-':
        return ('-', cs.error, 'Removed');
      case 'U':
        return ('~', context.quietMuted, 'Modified');
      case 'T':
        return ('T', context.quietMuted, 'Type changed');
      default:
        return (change.modifier, context.quietMuted, change.modifier);
    }
  }
}

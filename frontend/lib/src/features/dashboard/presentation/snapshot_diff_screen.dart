import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../domain/diff_result.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_summary.dart';
import 'tone_ui.dart';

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
        repository: repository,
        snapshotId1: snapshotOld.id,
        snapshotId2: snapshotNew.id,
      ),
    );
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final accent = ToneRole.device.accent(Theme.of(context).brightness);

    final content = diffAsync.when(
      data: (diff) => _DiffContent(diff: diff),
      loading: () => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const ToneIllustration(ToneIllustrationSubject.files, size: 220),
            const SizedBox(height: 20),
            SizedBox(
              width: 44,
              height: 44,
              child: CircularProgressIndicator(strokeWidth: 4, color: accent),
            ),
          ],
        ),
      ),
      error: (error, _) => SingleChildScrollView(
        child: ToneEmptyState(
          subject: ToneIllustrationSubject.error,
          title: 'Could not compute diff',
          body: uiErrorMessage(
            error,
            fallback: 'The versions could not be compared. Try again.',
          ),
        ),
      ),
    );

    return QuietPage(
      maxWidth: 1160,
      vertical: 48,
      scrollable: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'Compare versions',
            subtitle:
                '${formatVersionTime(context, snapshotOld.time)} → '
                '${formatVersionTime(context, snapshotNew.time)} · '
                '${repository.name}',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          Expanded(
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: content),
                      const SizedBox(width: 40),
                      SizedBox(
                        width: 400,
                        child: diffAsync.isLoading
                            ? const Column(
                                children: [
                                  ToneSkeleton(rows: 3),
                                  SizedBox(height: 20),
                                  ToneSkeleton(rows: 3),
                                ],
                              )
                            : _ComparedSidebar(
                                repository: repository,
                                snapshotOld: snapshotOld,
                                snapshotNew: snapshotNew,
                              ),
                      ),
                    ],
                  )
                : content,
          ),
        ],
      ),
    );
  }
}

class _ComparedSidebar extends StatelessWidget {
  const _ComparedSidebar({
    required this.repository,
    required this.snapshotOld,
    required this.snapshotNew,
  });

  final RepositoryConfig repository;
  final SnapshotSummary snapshotOld;
  final SnapshotSummary snapshotNew;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final isLocal = repository.type == 'local';
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ToneSectionHeader('Versions compared'),
          const SizedBox(height: 8),
          ToneGroupCard(
            children: [
              ToneListRow(
                title: formatVersionTime(context, snapshotNew.time),
                subtitle: _sub(context, snapshotNew, latest: true),
                showChevron: false,
                minHeight: 64,
              ),
              ToneListRow(
                title: formatVersionTime(context, snapshotOld.time),
                subtitle: _sub(context, snapshotOld, latest: false),
                showChevron: false,
                minHeight: 64,
              ),
            ],
          ),
          const SizedBox(height: 24),
          const ToneSectionHeader('Backup'),
          const SizedBox(height: 8),
          ToneCard(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                ToneTile(
                  role: isLocal ? ToneRole.device : ToneRole.cloud,
                  icon: isLocal ? 'laptop' : 'cloud',
                  size: 40,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(repository.name, style: context.toneRowTitle),
                      const SizedBox(height: 2),
                      Text(
                        repository.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.toneBody.copyWith(
                          fontSize: 12.5,
                          color: mono.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const ToneSectionHeader('Backup settings'),
          const SizedBox(height: 8),
          ToneBackupSettingsCard(repository: repository),
        ],
      ),
    );
  }

  String _sub(
    BuildContext context,
    SnapshotSummary snapshot, {
    required bool latest,
  }) {
    final parts = <String>[
      if (latest) 'Latest',
      _relative(snapshot.time),
      ...snapshot.tags,
    ];
    return parts.join(' · ');
  }

  String _relative(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
  }
}

class _DiffContent extends StatelessWidget {
  final DiffResult diff;

  const _DiffContent({required this.diff});

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final addedBytes = diff.stats.added.bytes;
    final removedBytes = diff.stats.removed.bytes;
    final summaryStyle = TextStyle(
      fontFamily: 'Inter',
      fontSize: 13.5,
      height: 20 / 13.5,
      color: mono.ink,
    );

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Wrap(
          spacing: 20,
          runSpacing: 6,
          children: [
            Text('${diff.stats.changedFiles} changed', style: summaryStyle),
            Text('+${diff.stats.added.files} added', style: summaryStyle),
            Text('-${diff.stats.removed.files} removed', style: summaryStyle),
          ],
        ),
        if (addedBytes > 0 || removedBytes > 0) ...[
          const SizedBox(height: 8),
          Text(
            '+${_formatBytes(addedBytes)} / -${_formatBytes(removedBytes)}',
            style: context.codeTextStyle(
              context.toneBody.copyWith(fontSize: 12),
              color: mono.muted,
            ),
          ),
        ],
        const SizedBox(height: 24),
        if (diff.changes.isEmpty)
          const ToneEmptyState(
            subject: ToneIllustrationSubject.files,
            title: 'No file changes',
            body: 'These versions contain the same files.',
          )
        else ...[
          const ToneSectionHeader('Files'),
          const SizedBox(height: 8),
          ToneGroupCard(
            dividerIndent: 16,
            children: [
              for (final change in diff.changes) _DiffChangeRow(change: change),
            ],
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

  const _DiffChangeRow({required this.change});

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final (symbol, color, label) = _modifierInfo(context, brightness);

    return Semantics(
      container: true,
      label: '$label ${change.path}',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  symbol,
                  style: context.codeTextStyle(
                    TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  change.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.codeTextStyle(
                    TextStyle(fontSize: 13, color: mono.ink),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  (String, Color, String) _modifierInfo(
    BuildContext context,
    Brightness brightness,
  ) {
    final mono = context.mono;
    final rose = ToneRole.rose.accent(brightness);
    switch (change.modifier) {
      case '+':
        return ('+', mono.muted, 'Added');
      case '-':
        return ('-', rose, 'Removed');
      case 'U':
        return ('~', mono.muted, 'Modified');
      case 'T':
        return ('T', mono.muted, 'Type changed');
      default:
        return (change.modifier, mono.muted, change.modifier);
    }
  }
}

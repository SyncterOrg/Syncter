import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/presentation/desktop_sidebar.dart';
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
    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;

    final content = diffAsync.when(
      data: (diff) => _DiffContent(diff: diff),
      loading: () => wide
          ? const Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: EdgeInsets.only(top: 200),
                child: _CompareRing(size: 56),
              ),
            )
          : const SingleChildScrollView(
              padding: EdgeInsets.only(top: 13),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ToneIllustration(ToneIllustrationSubject.files, size: 220),
                  SizedBox(height: 34),
                  _CompareRing(size: 44),
                ],
              ),
            ),
      error: (error, _) => SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.only(top: wide ? 128 : 13),
          child: ToneEmptyState(
            subject: ToneIllustrationSubject.error,
            title: 'Could not compute diff',
            body: uiErrorMessage(
              error,
              fallback: 'The versions could not be compared. Try again.',
            ),
          ),
        ),
      ),
    );

    return QuietPage(
      maxWidth: wide ? 1200 : 760,
      vertical: 40,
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
            wideEdgeOutset: 80,
            wideSubtitleGap: 4,
          ),
          SizedBox(height: wide ? 28 : 21),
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
                                  SizedBox(height: 24),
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
                titleStyle: context.toneRowTitle.copyWith(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
                subtitle: _sub(context, snapshotNew, latest: true),
                showChevron: false,
                minHeight: 64,
              ),
              ToneListRow(
                title: formatVersionTime(context, snapshotOld.time),
                titleStyle: context.toneRowTitle.copyWith(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
                subtitle: _sub(context, snapshotOld, latest: false),
                showChevron: false,
                minHeight: 64,
              ),
            ],
          ),
          const SizedBox(height: 24),
          const ToneSectionHeader('Backup'),
          const SizedBox(height: 8),
          SidebarBackupContextCard(repository: repository),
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

class _DiffContent extends StatefulWidget {
  final DiffResult diff;

  const _DiffContent({required this.diff});

  @override
  State<_DiffContent> createState() => _DiffContentState();
}

class _DiffContentState extends State<_DiffContent> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final diff = widget.diff;
    final mono = context.mono;
    final addedBytes = diff.stats.added.bytes;
    final removedBytes = diff.stats.removed.bytes;
    final summaryStyle = TextStyle(
      fontFamily: 'Inter',
      fontSize: 13.5,
      height: 20 / 13.5,
      color: mono.ink,
    );

    final wide = MediaQuery.sizeOf(context).width >= 760;
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Wrap(
          spacing: wide ? 59 : 38,
          runSpacing: 6,
          children: [
            Text('${diff.stats.changedFiles} changed', style: summaryStyle),
            Text('+${diff.stats.added.files} added', style: summaryStyle),
            Text('-${diff.stats.removed.files} removed', style: summaryStyle),
          ],
        ),
        if (addedBytes > 0 || removedBytes > 0) ...[
          const SizedBox(height: 6),
          Text(
            '+${TransferFormatters.formatBytes(addedBytes)} / -${TransferFormatters.formatBytes(removedBytes)}',
            style: context.codeTextStyle(
              context.toneBody.copyWith(fontSize: 12),
              color: mono.muted,
            ),
          ),
          const SizedBox(height: 20),
        ] else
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
              for (final change
                  in (_expanded
                      ? diff.changes
                      : diff.changes.take(toneChangeListLimit)))
                _DiffChangeRow(change: change),
              if (diff.changes.length > toneChangeListLimit)
                ToneShowMoreRow(
                  total: diff.changes.length,
                  expanded: _expanded,
                  onTap: () => setState(() => _expanded = !_expanded),
                ),
            ],
          ),
        ],
      ],
    );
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
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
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

class _CompareRing extends StatelessWidget {
  const _CompareRing({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final accent = ToneRole.device.accent(Theme.of(context).brightness);
    return Semantics(
      label: 'Comparing versions',
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _CompareRingPainter(track: mono.track, arc: accent),
        ),
      ),
    );
  }
}

class _CompareRingPainter extends CustomPainter {
  const _CompareRingPainter({required this.track, required this.arc});

  final Color track;
  final Color arc;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 5.0;
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - stroke) / 2;
    final trackPaint = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawCircle(center, radius, trackPaint);
    final arcPaint = Paint()
      ..color = arc
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      110 * math.pi / 180,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _CompareRingPainter oldDelegate) =>
      oldDelegate.track != track || oldDelegate.arc != arc;
}

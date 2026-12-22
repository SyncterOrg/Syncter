import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../folder_sync/application/folder_sync_runner.dart';
import '../application/activity_jobs.dart';

/// Key of the job pill.
const activityPillKey = ValueKey<String>('activity.pill');

/// Key of the floating job list.
const activityListKey = ValueKey<String>('activity.list');

/// The floating-surface treatment shared by the job pill and the job list:
/// tab fill, hairline edge, 30 px blur behind and the floating shadow.
class ToneFloatingSurface extends StatelessWidget {
  const ToneFloatingSurface({
    super.key,
    required this.radius,
    required this.child,
  });

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final borderRadius = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: mono.tab,
        borderRadius: borderRadius,
        border: Border.all(color: mono.line),
        boxShadow: context.toneFloatShadow,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

/// Running jobs collapse into a pill above the tab bar (phone) or at the
/// bottom-right of the content (desktop). Tap opens the job list.
class ActivityPill extends StatelessWidget {
  const ActivityPill({super.key, required this.jobs, required this.onTap});

  final List<ActivityJob> jobs;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (jobs.isEmpty) return const SizedBox.shrink();
    final mono = context.mono;
    final job = jobs.first;
    final fraction = job.fraction;
    final percent = fraction == null
        ? null
        : '${(fraction.clamp(0.0, 1.0) * 100).round()}%';
    final extra = jobs.length - 1;
    final paused = job.paused;
    final label = [
      job.title,
      if (paused) 'Paused' else if (percent != null) percent,
      if (extra > 0) '$extra more',
    ].join(', ');
    final statusText = paused
        ? ' · Paused'
        : percent != null
        ? ' · $percent'
        : '';

    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(ToneRadius.pill),
          child: ToneFloatingSurface(
            radius: ToneRadius.pill,
            child: SizedBox(
              height: 58,
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
                    child: Row(
                      children: [
                        ToneTile(icon: job.icon, role: job.role, size: 34),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  job.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: 14,
                                    height: 20 / 14,
                                    fontWeight: FontWeight.w600,
                                    color: mono.ink,
                                  ),
                                ),
                              ),
                              if (statusText.isNotEmpty)
                                Text(
                                  statusText,
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: 14,
                                    height: 20 / 14,
                                    fontWeight: FontWeight.w600,
                                    color: mono.ink,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (extra > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            width: 36,
                            height: 24,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: mono.raised,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '+$extra',
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 12,
                                height: 16 / 12,
                                fontWeight: FontWeight.w600,
                                color: mono.ink,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 8),
                        QuietGlyph('chevron-up', size: 18, color: mono.muted),
                      ],
                    ),
                  ),
                  if (fraction != null)
                    Positioned(
                      left: 58,
                      right: 94,
                      bottom: 14,
                      height: 4,
                      child: ToneProgressBar(
                        value: fraction,
                        role: job.role,
                        height: 4,
                        backgroundColor: mono.tab,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Says that a job did not stop, pause or continue; [action] is the button.
void showJobActionError(BuildContext context, String action, Object error) {
  showToneToast(
    context,
    message: error is FolderSyncException
        ? error.message
        : switch (action) {
            'pause' => 'The job could not be paused. Try again.',
            'resume' => 'The job could not be resumed. Try again.',
            _ => 'The job could not be cancelled. Try again.',
          },
    type: ToneToastType.error,
  );
}

/// One job list row: tile, title, subtitle, optional progress bar and the
/// pause / resume / cancel buttons the job supports.
class ActivityJobRow extends StatefulWidget {
  const ActivityJobRow({
    super.key,
    required this.job,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 14),
    this.tileSize = 38,
    this.tileGap = 12,
    this.actionGap = 8,
  });

  final ActivityJob job;
  final EdgeInsetsGeometry padding;
  final double tileSize;
  final double tileGap;

  /// Drawn distance between two action circles; each circle's hit slot takes
  /// half of it on either side so neighbours never overlap.
  final double actionGap;

  @override
  State<ActivityJobRow> createState() => _ActivityJobRowState();
}

class _ActivityJobRowState extends State<ActivityJobRow> {
  String? _busyAction;

  Future<void> _run(String action, Future<void> Function()? callback) async {
    if (callback == null || _busyAction != null) return;
    setState(() => _busyAction = action);
    try {
      await callback();
    } on Object catch (error) {
      debugPrint('[ActivityJobRow] $action failed: $error');
      if (mounted) showJobActionError(context, action, error);
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final job = widget.job;
    final fraction = job.fraction;
    final paused = job.paused;
    final busy = _busyAction != null;
    final showResume = paused && job.canResume;
    final showPause = !paused && job.canPause;
    final slotWidth = 30.0 + widget.actionGap;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 76),
      child: Padding(
        padding: widget.padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ToneTile(icon: job.icon, role: job.role, size: widget.tileSize),
            SizedBox(width: widget.tileGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    job.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 14,
                      height: 20 / 14,
                      fontWeight: FontWeight.w600,
                      color: mono.ink,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    paused ? 'Paused' : job.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneCaption.copyWith(
                      fontSize: 11.5,
                      color: paused
                          ? ToneRole.amber.accent(Theme.of(context).brightness)
                          : null,
                    ),
                  ),
                  if (fraction != null) ...[
                    const SizedBox(height: 6),
                    ToneProgressBar(
                      value: fraction,
                      role: job.role,
                      height: 4,
                      backgroundColor: mono.tab,
                    ),
                  ],
                ],
              ),
            ),
            if (showResume)
              _ActivityIconAction(
                icon: 'play',
                tooltip: 'Resume ${job.title}',
                slotWidth: slotWidth,
                loading: _busyAction == 'resume',
                onPressed: busy ? null : () => _run('resume', job.onResume),
              )
            else if (showPause)
              _ActivityIconAction(
                icon: 'pause',
                tooltip: 'Pause ${job.title}',
                slotWidth: slotWidth,
                loading: _busyAction == 'pause',
                onPressed: busy ? null : () => _run('pause', job.onPause),
              ),
            if (job.canCancel)
              _ActivityIconAction(
                icon: 'x',
                tooltip: 'Cancel ${job.title}',
                slotWidth: slotWidth,
                loading: _busyAction == 'cancel',
                onPressed: busy ? null : () => _run('cancel', job.onCancel),
              ),
          ],
        ),
      ),
    );
  }
}

/// 30 px circular action in a 44 px high slot that stops at the middle of
/// the gap to its neighbour. Shows a small loader while its action runs and
/// ignores taps while busy.
class _ActivityIconAction extends StatelessWidget {
  const _ActivityIconAction({
    required this.icon,
    required this.tooltip,
    required this.slotWidth,
    required this.loading,
    required this.onPressed,
  });

  final String icon;
  final String tooltip;
  final double slotWidth;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onPressed != null && !loading;
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        onTap: enabled ? onPressed : null,
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            customBorder: const StadiumBorder(),
            child: SizedBox(
              width: slotWidth,
              height: 44,
              child: Center(
                child: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: mono.tab,
                    shape: BoxShape.circle,
                    border: Border.all(color: mono.line),
                  ),
                  child: loading
                      ? ToneLoader(size: 14, color: mono.muted)
                      : QuietGlyph(
                          icon,
                          size: 14,
                          color: enabled ? mono.muted : mono.faint,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The job list opens from the pill. A floating list, no scrim; pause or cancel each job
/// and open the Activity screen from the footer.
class ActivityListPanel extends StatefulWidget {
  const ActivityListPanel({
    super.key,
    required this.jobs,
    required this.onOpenActivity,
  });

  final List<ActivityJob> jobs;
  final VoidCallback onOpenActivity;

  @override
  State<ActivityListPanel> createState() => _ActivityListPanelState();
}

class _ActivityListPanelState extends State<ActivityListPanel> {
  bool _pausingAll = false;

  Future<void> _pauseAll() async {
    if (_pausingAll) return;
    setState(() => _pausingAll = true);
    try {
      for (final job in widget.jobs) {
        if (!job.paused && job.canPause) {
          try {
            await job.onPause?.call();
          } on Object catch (error) {
            debugPrint('[ActivityListPanel] pause ${job.id} failed: $error');
          }
        }
      }
    } finally {
      if (mounted) setState(() => _pausingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobs = widget.jobs;
    if (jobs.isEmpty) return const SizedBox.shrink();
    final mono = context.mono;
    final canPauseAny = jobs.any((job) => !job.paused && job.canPause);
    final screenHeight = MediaQuery.sizeOf(context).height;

    return ToneFloatingSurface(
      radius: 24,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screenHeight * 0.62),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 54,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Activity',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 16,
                          height: 22 / 16,
                          fontWeight: FontWeight.w600,
                          color: mono.ink,
                        ),
                      ),
                    ),
                    if (canPauseAny)
                      Semantics(
                        button: true,
                        enabled: !_pausingAll,
                        label: 'Pause all',
                        onTap: _pausingAll ? null : _pauseAll,
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: _pausingAll ? null : _pauseAll,
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(
                            height: 44,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'PAUSE ALL',
                                    style: context.toneSectionLabel.copyWith(
                                      fontSize: 10.5,
                                      color: _pausingAll
                                          ? mono.faint
                                          : mono.muted,
                                    ),
                                  ),
                                  if (_pausingAll) ...[
                                    const SizedBox(width: 6),
                                    ToneLoader(size: 12, color: mono.muted),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final job in jobs) ...[
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 16,
                        endIndent: 16,
                        color: mono.line,
                      ),
                      ActivityJobRow(
                        job: job,
                        padding: const EdgeInsets.fromLTRB(16, 14, 18, 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 16,
              endIndent: 16,
              color: mono.line,
            ),
            Semantics(
              button: true,
              label: 'Open Activity',
              onTap: widget.onOpenActivity,
              excludeSemantics: true,
              child: InkWell(
                onTap: widget.onOpenActivity,
                child: SizedBox(
                  height: 46,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Open Activity',
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 13.5,
                              height: 18 / 13.5,
                              fontWeight: FontWeight.w600,
                              color: mono.ink,
                            ),
                          ),
                        ),
                        QuietGlyph(
                          'chevron-right',
                          size: 16,
                          color: mono.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Show older" row under a history that has more than it shows.
class ShowOlderRow extends StatelessWidget {
  const ShowOlderRow({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    child: Align(
      alignment: Alignment.centerLeft,
      child: ToneLink(label: 'Show older', onTap: onTap),
    ),
  );
}

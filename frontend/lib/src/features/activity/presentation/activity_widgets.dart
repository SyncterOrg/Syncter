import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/activity_jobs.dart';

/// Key of the N1 activity pill.
const activityPillKey = ValueKey<String>('activity.pill');

/// Key of the N1+ floating activity list.
const activityListKey = ValueKey<String>('activity.list');

/// The floating-surface treatment shared by the N1 pill and the N1+ list:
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

/// N1: running jobs collapse into a pill above the tab bar (phone) or at the
/// bottom-right of the content (desktop). Tap opens the N1+ list.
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
    final label = [
      job.title,
      if (percent != null) percent,
      if (extra > 0) '$extra more',
    ].join(', ');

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
                              if (percent != null)
                                Text(
                                  ' · $percent',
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

/// One N1+ activity row: tile, title, subtitle, optional N2 bar and the
/// pause / cancel buttons the job supports.
class ActivityJobRow extends StatelessWidget {
  const ActivityJobRow({
    super.key,
    required this.job,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 14),
  });

  final ActivityJob job;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final fraction = job.fraction;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 76),
      child: Padding(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ToneTile(icon: job.icon, role: job.role, size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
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
                  const SizedBox(height: 1),
                  Text(
                    job.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneCaption.copyWith(fontSize: 11.5),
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
            if (job.running && job.canPause) ...[
              const SizedBox(width: 8),
              ToneIconButton(
                icon: 'pause',
                tooltip: 'Pause ${job.title}',
                size: 30,
                iconSize: 14,
                onPressed: () => job.onPause?.call(),
              ),
            ],
            if (job.canCancel) ...[
              const SizedBox(width: 8),
              ToneIconButton(
                icon: 'x',
                tooltip: 'Cancel ${job.title}',
                size: 30,
                iconSize: 14,
                onPressed: () => job.onCancel?.call(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// N1+: the pill opened. A floating list, no scrim; pause or cancel each job
/// and open the Activity screen from the footer.
class ActivityListPanel extends StatelessWidget {
  const ActivityListPanel({
    super.key,
    required this.jobs,
    required this.onOpenActivity,
  });

  final List<ActivityJob> jobs;
  final VoidCallback onOpenActivity;

  Future<void> _pauseAll() async {
    for (final job in jobs) {
      if (job.running && job.canPause) {
        await job.onPause?.call();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (jobs.isEmpty) return const SizedBox.shrink();
    final mono = context.mono;
    final canPauseAny = jobs.any((job) => job.running && job.canPause);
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
                        label: 'Pause all',
                        onTap: _pauseAll,
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: _pauseAll,
                          borderRadius: BorderRadius.circular(6),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ),
                            child: Text(
                              'PAUSE ALL',
                              style: context.toneSectionLabel.copyWith(
                                fontSize: 10.5,
                                color: mono.muted,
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
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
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
              onTap: onOpenActivity,
              excludeSemantics: true,
              child: InkWell(
                onTap: onOpenActivity,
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

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../application/files_clock.dart';

/// Picks a version of a backup on a strip of ticks, one per snapshot, oldest
/// on the left; tap a tick, or drag along them and let go at the one to open.
/// Phones get a compact strip between previous and next arrows.
///
/// [snapshots] are newest first. [selected] is the index of the shown version.
class BackupTimeStrip extends ConsumerStatefulWidget {
  const BackupTimeStrip({
    super.key,
    required this.snapshots,
    required this.selected,
    required this.onSelect,
    required this.compact,
  });

  final List<SnapshotSummary> snapshots;
  final int selected;
  final ValueChanged<SnapshotSummary> onSelect;
  final bool compact;

  @override
  ConsumerState<BackupTimeStrip> createState() => _BackupTimeStripState();
}

class _BackupTimeStripState extends ConsumerState<BackupTimeStrip> {
  /// The tick under a running drag. Its version opens when the drag ends:
  /// opening each one on the way would replace this strip under the pointer.
  int? _dragged;

  List<SnapshotSummary> get snapshots => widget.snapshots;
  int get selected => _dragged ?? widget.selected;
  ValueChanged<SnapshotSummary> get onSelect => widget.onSelect;

  @override
  Widget build(BuildContext context) {
    if (snapshots.isEmpty || selected < 0) return const SizedBox.shrink();
    final now = ref.read(filesClockProvider)();
    return widget.compact ? _compact(context, now) : _strip(context, now);
  }

  Widget _compact(BuildContext context, DateTime now) {
    final older = selected + 1 < snapshots.length ? selected + 1 : null;
    final newer = selected > 0 ? selected - 1 : null;
    final time = snapshots[selected].time;
    final localizations = MaterialLocalizations.of(context);
    final local = time.toLocal();
    // A drag reaches back years, where the day alone would not say which one.
    final day = local.year == now.year
        ? localizations.formatShortMonthDay(local)
        : localizations.formatShortDate(local);
    final label =
        '$day · '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: context.mono.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.quietHair),
      ),
      child: Row(
        children: [
          ToneIconButton(
            icon: 'arrow-left',
            tooltip: 'Older version',
            onPressed: older == null ? null : () => onSelect(snapshots[older]),
          ),
          Expanded(
            child: _scrubber(
              inset: 8,
              builder: (width) => ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      label,
                      style: context.toneRowTitle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (snapshots.length > 1) ...[
                      const SizedBox(height: 2),
                      CustomPaint(
                        size: Size(width, 12),
                        painter: _TicksPainter(
                          count: snapshots.length,
                          selected: snapshots.length - 1 - selected,
                          inset: 8,
                          color: context.mono.faint,
                          accent: context.mono.accent,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          ToneIconButton(
            icon: 'arrow-right',
            tooltip: 'Newer version',
            onPressed: newer == null ? null : () => onSelect(snapshots[newer]),
          ),
        ],
      ),
    );
  }

  Widget _strip(BuildContext context, DateTime now) {
    final count = snapshots.length;
    final localizations = MaterialLocalizations.of(context);
    // Labels thin out when the ticks crowd together.
    final every = count <= 7 ? 1 : (count / 7).ceil();
    final accent = context.mono.accent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Read-only. Showing the backup from '
            '${localizations.formatMediumDate(snapshots[selected].time.toLocal())}, '
            '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(snapshots[selected].time.toLocal()))}.',
            style: context.toneCaption,
          ),
          const SizedBox(height: 6),
          _scrubber(
            inset: 32,
            builder: (width) => SizedBox(
              height: 44,
              width: width,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 30,
                    child: Container(height: 1, color: context.quietHair),
                  ),
                  for (var display = 0; display < count; display++)
                    Positioned(
                      left: _tickX(display, count, width, 32) - 36,
                      width: 72,
                      top: 0,
                      child: _Tick(
                        label: _label(
                          context,
                          snapshots[count - 1 - display].time,
                          now,
                          show: display % every == 0 || display == count - 1,
                        ),
                        selected: count - 1 - display == selected,
                        accent: accent,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Makes [builder]'s strip choose a version by a tap or a drag. [inset] is
  /// the space before the first and after the last tick.
  Widget _scrubber({
    required double inset,
    required Widget Function(double width) builder,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final gestures = GestureDetector(
          behavior: HitTestBehavior.opaque,
          // A screen reader's tap has no position: it would open the oldest.
          excludeFromSemantics: true,
          onTapUp: (details) =>
              _open(_tickAt(details.localPosition.dx, width, inset)),
          onHorizontalDragUpdate: (details) => setState(
            () => _dragged = _tickAt(details.localPosition.dx, width, inset),
          ),
          onHorizontalDragCancel: () => setState(() => _dragged = null),
          onHorizontalDragEnd: (_) {
            final index = _dragged;
            setState(() => _dragged = null);
            if (index != null) _open(index);
          },
          child: builder(width),
        );
        return Semantics(
          container: true,
          label: 'Backup version',
          onIncrease: selected > 0 ? () => _open(selected - 1) : null,
          onDecrease: selected + 1 < snapshots.length
              ? () => _open(selected + 1)
              : null,
          child: gestures,
        );
      },
    );
  }

  void _open(int index) {
    if (index != widget.selected) onSelect(snapshots[index]);
  }

  /// The snapshot nearest to [dx] on the strip.
  int _tickAt(double dx, double width, double inset) {
    final count = snapshots.length;
    if (count < 2) return 0;
    final span = width - 2 * inset;
    final display = ((dx - inset) / span * (count - 1)).round().clamp(
      0,
      count - 1,
    );
    return count - 1 - display;
  }

  String _label(
    BuildContext context,
    DateTime time,
    DateTime now, {
    required bool show,
  }) {
    if (!show) return '';
    final local = time.toLocal();
    final today =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    if (today) return 'Today';
    return MaterialLocalizations.of(context).formatShortMonthDay(local);
  }
}

/// Where tick [display] of [count] stands on a strip of [width].
double _tickX(int display, int count, double width, double inset) => count == 1
    ? width / 2
    : inset + display * (width - 2 * inset) / (count - 1);

/// The phone strip's ticks. Where they would touch, it draws every nth one.
class _TicksPainter extends CustomPainter {
  const _TicksPainter({
    required this.count,
    required this.selected,
    required this.inset,
    required this.color,
    required this.accent,
  });

  final int count;

  /// The selected tick, counted from the oldest.
  final int selected;
  final double inset;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    void tick(int display, double width, double height, Color color) {
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(
            _tickX(display, count, size.width, inset),
            size.height / 2,
          ),
          width: width,
          height: height,
        ),
        Paint()..color = color,
      );
    }

    final step = (size.width - 2 * inset) / (count - 1);
    final every = math.max(1, (4 / step).ceil());
    for (var display = 0; display < count; display += every) {
      if (display != selected) tick(display, 1, 6, color);
    }
    tick(selected, 2, 12, accent);
  }

  @override
  bool shouldRepaint(_TicksPainter old) =>
      old.count != count ||
      old.selected != selected ||
      old.color != color ||
      old.accent != accent;
}

class _Tick extends StatelessWidget {
  const _Tick({
    required this.label,
    required this.selected,
    required this.accent,
  });

  final String label;
  final bool selected;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: selected
              ? context.toneRowTitle.copyWith(fontSize: 11.5)
              : context.toneCaption,
          maxLines: 1,
          overflow: TextOverflow.clip,
        ),
        const SizedBox(height: 6),
        Container(
          width: selected ? 2 : 1,
          height: selected ? 12 : 8,
          color: selected ? accent : context.quietHair,
        ),
      ],
    );
  }
}

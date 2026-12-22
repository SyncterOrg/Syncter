import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_tokens.dart';

/// P1 progress: a smooth solid run in the role accent (the design's `bar()`
/// P1 uses one colour, `acc(T, role)`), its leading edge dissolving into dots.
///
/// Determinate bars animate between values; [indeterminate] sweeps one short
/// run across the track instead. The track is 4 px tall by default.
class ToneProgressBar extends StatelessWidget {
  const ToneProgressBar({
    super.key,
    this.value = 0,
    this.role = ToneRole.device,
    this.height = 4,
    this.indeterminate = false,
    this.duration = const Duration(milliseconds: 400),
    this.backgroundColor,
    this.semanticLabel,
  });

  /// Completion in 0..1. Ignored when [indeterminate] is true.
  final double value;

  /// Role whose accent colours the run and its dissolving head.
  final ToneRole role;

  /// Bar height in px.
  final double height;

  /// Sweep a short run across the track instead of showing a value.
  final bool indeterminate;

  /// Animation time for a value change (determinate bars only).
  final Duration duration;

  /// Track colour; defaults to the tone track token.
  final Color? backgroundColor;

  /// Screen-reader label; the value is announced either way.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final track = backgroundColor ?? mono.track;

    final Widget bar = indeterminate
        ? _IndeterminateBar(
            role: role,
            height: height,
            track: track,
            reduceMotion: reduceMotion,
          )
        : TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
            duration: reduceMotion ? Duration.zero : duration,
            curve: Curves.easeOutCubic,
            builder: (context, animated, _) => CustomPaint(
              size: Size(double.infinity, height),
              painter: ToneProgressPainter(
                start: 0,
                end: animated,
                colors: [role.start, role.end],
                dotColor: role.accent(Theme.of(context).brightness),
                trackColor: track,
                barHeight: height,
              ),
            ),
          );

    return Semantics(
      label: semanticLabel,
      value: indeterminate ? null : '${(value.clamp(0.0, 1.0) * 100).round()}%',
      excludeSemantics: true,
      child: SizedBox(height: height, child: bar),
    );
  }
}

class _IndeterminateBar extends StatefulWidget {
  const _IndeterminateBar({
    required this.role,
    required this.height,
    required this.track,
    required this.reduceMotion,
  });

  final ToneRole role;
  final double height;
  final Color track;
  final bool reduceMotion;

  @override
  State<_IndeterminateBar> createState() => _IndeterminateBarState();
}

class _IndeterminateBarState extends State<_IndeterminateBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (!widget.reduceMotion) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _IndeterminateBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduceMotion && _controller.isAnimating) {
      _controller.stop();
    } else if (!widget.reduceMotion && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reduceMotion) {
      return CustomPaint(
        size: Size(double.infinity, widget.height),
        painter: ToneProgressPainter(
          start: 0,
          end: 0.4,
          colors: [widget.role.start, widget.role.end],
          dotColor: widget.role.accent(Theme.of(context).brightness),
          trackColor: widget.track,
          barHeight: widget.height,
        ),
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        // One short run enters from the left and leaves on the right.
        const segment = 0.4;
        final head = _controller.value * (1 + segment) - segment;
        return CustomPaint(
          size: Size(double.infinity, widget.height),
          painter: ToneProgressPainter(
            start: head,
            end: head + segment,
            colors: [widget.role.start, widget.role.end],
            dotColor: widget.role.accent(Theme.of(context).brightness),
            trackColor: widget.track,
            barHeight: widget.height,
          ),
        );
      },
    );
  }
}

/// Small indeterminate loader glyph (the design's `loader-circle`): a
/// rotating stroke for busy rows and buttons. Not a Material spinner.
class ToneLoader extends StatefulWidget {
  const ToneLoader({super.key, this.size = 18, this.color, this.semanticLabel});

  final double size;
  final Color? color;
  final String? semanticLabel;

  @override
  State<ToneLoader> createState() => _ToneLoaderState();
}

class _ToneLoaderState extends State<ToneLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    _controller.repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glyph = RotationTransition(
      turns: _controller,
      child: QuietGlyph(
        'loader-circle',
        size: widget.size,
        color: widget.color ?? context.mono.muted,
      ),
    );
    final label = widget.semanticLabel;
    if (label == null) return ExcludeSemantics(child: glyph);
    return Semantics(
      label: label,
      child: ExcludeSemantics(child: glyph),
    );
  }
}

/// Paints one P1 bar: rounded track, solid accent run, dissolving dot head.
@immutable
class ToneProgressPainter extends CustomPainter {
  const ToneProgressPainter({
    required this.start,
    required this.end,
    required this.colors,
    required this.dotColor,
    required this.trackColor,
    required this.barHeight,
  });

  /// Run start as a fraction of the width (may be negative while an
  /// indeterminate run enters the track).
  final double start;

  /// Run end as a fraction of the width.
  final double end;

  /// The role gradient. P1 is a single accent colour in the design, so the
  /// painter draws [dotColor]; the field stays for API compatibility.
  final List<Color> colors;

  /// Colour of the run and its dissolving head's dots: the role accent for
  /// the canvas.
  final Color dotColor;

  /// Track colour.
  final Color trackColor;

  /// Bar height in px (the painter's box height).
  final double barHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final h = barHeight;
    final y = (size.height - h) / 2;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & Size(size.width, size.height),
      Radius.circular(size.height / 2),
    );
    canvas.save();
    canvas.clipRRect(rrect);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, y, size.width, h),
        Radius.circular(h / 2),
      ),
      Paint()..color = trackColor,
    );

    final x0 = start * size.width;
    final x1 = end * size.width;
    if (x1 > x0 && x1 > 0 && x0 < size.width) {
      _drawRun(canvas, x0, x1, y, h, size);
    }
    canvas.restore();
  }

  void _drawRun(
    Canvas canvas,
    double x0,
    double x1,
    double y,
    double h,
    Size size,
  ) {
    // The design's P1: L = min(48, fw * 0.8), s0 = fw - L, and the solid
    // run fades to transparent at end = max(h, s0 + L * 0.55) under the dots.
    final length = x1 - x0;
    final dissolve = math.min(48.0, length * 0.8);
    final s0 = x1 - dissolve;
    final fadeEnd = math.max(x0 + h, s0 + dissolve * 0.55);

    final span = fadeEnd - x0;
    if (span <= 0) return;
    final headStop = ((s0 - x0) / span).clamp(0.0, 1.0);

    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [dotColor, dotColor.withValues(alpha: 0)],
        stops: [headStop, 1],
      ).createShader(Rect.fromLTWH(x0, y, span, h));

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x0, y, span, h),
        Radius.circular(h / 2),
      ),
      paint,
    );

    // The head dissolves into a staggered dot lattice over the fading run.
    final rows = h <= 4 ? 2 : 3;
    final step = h / rows;
    final dotPaint = Paint()..color = dotColor;
    final dotsEnd = x1 + 2;
    for (var row = 0; row < rows; row++) {
      var px = s0 + (row.isOdd ? step / 2 : 0);
      while (px <= dotsEnd) {
        final fade = dissolve <= 0 ? 0.0 : (1 - (px - s0) / dissolve);
        final radius =
            step * 0.5 * math.pow(math.max(0.0, fade), 1.4).toDouble();
        if (radius > 0.15 && px >= 0 && px <= size.width) {
          canvas.drawCircle(
            Offset(px, y + step * (row + 0.5)),
            radius,
            dotPaint,
          );
        }
        px += step;
      }
    }
  }

  @override
  bool shouldRepaint(covariant ToneProgressPainter oldDelegate) {
    return oldDelegate.start != start ||
        oldDelegate.end != end ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.dotColor != dotColor ||
        oldDelegate.barHeight != barHeight ||
        !listEquals(oldDelegate.colors, colors);
  }
}

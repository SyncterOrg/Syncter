import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Which halftone field a [HalftonePainter] draws.
///
/// Every kind is one of the design's dot treatments: a lattice of dots on a
/// 45° grid whose radius falls off from a centre or an edge. The kind decides
/// the formula; the painter's fields tune it.
enum HalftoneKind {
  /// G1 — a round glow around a card's art ([radius] is the glow radius in px,
  /// [center] an [Alignment] inside the box).
  radialGlow,

  /// Dot spot — a tight spot just below an icon; [radius] is the glyph size in px.
  iconSpot,

  /// B7 — the pool of dots under a button, sized from the button box.
  buttonHalo,

  /// T6 — dots rising from the bottom edge of a tab bar cell.
  tabFloor,

  /// The rail — the same floor turned sideways: dots at the rail's inner edge.
  railMarker,

  /// The banner's dot wash fading in from the left edge.
  edgeFade,

  /// R1 — the white dot highlight in a role tile's top-left corner.
  tileHighlight,
}

/// Paints a halftone dot field.
///
/// Dots sit on a lattice rotated by [angle] (45° by default, like the
/// design's `screen()`), each with a radius the kind's formula returns for its
/// position; dots smaller than 0.15 px are dropped and the rest are inset from
/// the box edge by their own radius, so nothing is clipped mid-dot.
///
/// The painter is a value object: rebuilds with equal fields compare equal in
/// [shouldRepaint], so a widget that rebuilds without changing its dots does
/// not repaint.
@immutable
class HalftonePainter extends CustomPainter {
  const HalftonePainter({
    required this.kind,
    required this.color,
    this.opacity = 1,
    this.step,
    this.peak,
    this.exponent,
    this.angle = 45,
    this.center = Alignment.center,
    this.radius = 0,
    this.clipRadius = 0,
    this.expand = 0,
    this.excludeCenter = false,
  }) : assert(opacity >= 0 && opacity <= 1);

  /// Which dot field to draw.
  final HalftoneKind kind;

  /// Dot colour (the role accent, white for a highlight, …).
  final Color color;

  /// Dot opacity (the design uses 0.42 dark / 0.32 light for card glows).
  final double opacity;

  /// Lattice spacing in px; null uses the kind's default.
  final double? step;

  /// Peak dot radius in px; null uses the kind's default.
  final double? peak;

  /// Falloff exponent; null uses the kind's default.
  final double? exponent;

  /// Lattice rotation in degrees.
  final double angle;

  /// Field centre for [HalftoneKind.radialGlow], as an alignment in the box.
  final Alignment center;

  /// Glow radius (radialGlow) or glyph size (iconSpot), in px.
  final double radius;

  /// Corner radius the dots must stay inside; 0 for a square box.
  final double clipRadius;

  /// Extra room the field is allowed to paint outside the box, in px (the
  /// button halo reaches 22 px beyond the button). The lattice and the edge
  /// inset both grow by this much; the painter is not clipped by its own box,
  /// so the extra dots land in the parent's padding.
  final double expand;

  /// When true, the dots are clipped *out* of the box itself (an even-odd
  /// donut), so a transparent control shows only the glow around it.
  final bool excludeCenter;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final spacing = step ?? _defaultStep(size);
    if (spacing <= 0) return;
    final angleRad = angle * math.pi / 180;
    final cosA = math.cos(angleRad);
    final sinA = math.sin(angleRad);
    final left = -expand;
    final top = -expand;
    final width = size.width + expand * 2;
    final height = size.height + expand * 2;
    final cx = left + width / 2;
    final cy = top + height / 2;
    final n = (_hypot(width, height) / 2 / spacing).floor() + 2;

    if (excludeCenter) {
      final donut = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Rect.fromLTWH(left, top, width, height))
        ..addRRect(
          RRect.fromRectAndRadius(
            Offset.zero & size,
            Radius.circular(clipRadius),
          ),
        );
      canvas.clipPath(donut);
    }

    final paint = Paint()..color = color.withValues(alpha: opacity);
    for (var i = -n; i <= n; i++) {
      for (var j = -n; j <= n; j++) {
        final px = cx + (i * cosA - j * sinA) * spacing;
        final py = cy + (i * sinA + j * cosA) * spacing;
        if (px < left - spacing || px > left + width + spacing) continue;
        if (py < top - spacing || py > top + height + spacing) continue;
        final d = _radiusAt(px, py, size, spacing);
        if (d <= 0.15) continue;
        if (!_inside(px, py, d, left, top, width, height)) continue;
        canvas.drawCircle(Offset(px, py), d, paint);
      }
    }
  }

  double _defaultStep(Size size) => switch (kind) {
    HalftoneKind.iconSpot => radius / 11,
    HalftoneKind.tileHighlight => size.height / 15,
    HalftoneKind.tabFloor || HalftoneKind.railMarker => 2.4,
    HalftoneKind.radialGlow => 3.6,
    HalftoneKind.buttonHalo || HalftoneKind.edgeFade => 3.0,
  };

  /// The dot radius at (px, py), in px; 0 where the field has faded out.
  double _radiusAt(double px, double py, Size size, double spacing) {
    final u = size.width == 0 ? 0.0 : px / size.width;
    final v = size.height == 0 ? 0.0 : py / size.height;
    return switch (kind) {
      HalftoneKind.radialGlow => _falloff(
        _hypot(
          px - (center.x + 1) / 2 * size.width,
          py - (center.y + 1) / 2 * size.height,
        ),
        radius,
        peak ?? 1.55,
        exponent ?? 1.35,
      ),
      HalftoneKind.iconSpot => _falloff(
        _hypot(
          (px - size.width / 2) / (0.4 * radius),
          (py - (size.height / 2 + 0.56 * radius)) / (0.12 * radius),
        ),
        1,
        peak ?? spacing * 0.5,
        exponent ?? 0.7,
      ),
      HalftoneKind.buttonHalo => _falloff(
        _hypot(
          (px - size.width / 2) / (size.width / 2 + 14),
          (py - size.height * 0.7) / (size.height / 2 + 12),
        ),
        1,
        peak ?? 1.45,
        exponent ?? 1.1,
      ),
      HalftoneKind.tabFloor =>
        (peak ?? 1.15) *
            math.pow(_pos(v), exponent ?? 1.6).toDouble() *
            math.pow(_pos(1 - (u * 2 - 1).abs()), 0.9).toDouble(),
      HalftoneKind.railMarker =>
        (peak ?? 1.15) *
            math.pow(_pos((u - 0.1) / 0.9), exponent ?? 1.5).toDouble() *
            math.pow(_pos(1 - (v * 2 - 1).abs()), 0.9).toDouble(),
      HalftoneKind.edgeFade =>
        (peak ?? 1.3) * math.pow(_pos(1 - u), exponent ?? 1.4).toDouble(),
      HalftoneKind.tileHighlight => _falloff(
        _hypot(px, py),
        size.height * 0.85,
        peak ?? size.height / 32,
        exponent ?? 1,
      ),
    };
  }

  /// A falloff of `peak` at distance 0 down to 0 at [extent].
  double _falloff(double distance, double extent, double peak, double exp) {
    if (extent <= 0) return 0;
    return peak * math.pow(math.max(0, 1 - distance / extent), exp).toDouble();
  }

  double _hypot(double a, double b) => math.sqrt(a * a + b * b);

  double _pos(double value) => value <= 0 ? 0 : value;

  /// True when (px, py) clears the field edge by the dot's own radius, so dots
  /// are never cut in half by the frame (the design's `in_rr` inset).
  bool _inside(
    double px,
    double py,
    double d,
    double left,
    double top,
    double width,
    double height,
  ) {
    if (px < left + d || px > left + width - d) return false;
    if (py < top + d || py > top + height - d) return false;
    if (clipRadius <= 0) return true;
    final r = math.max(0.0, clipRadius - d);
    final cx = px.clamp(left + d + r, left + width - d - r);
    final cy = py.clamp(top + d + r, top + height - d - r);
    return (px - cx) * (px - cx) + (py - cy) * (py - cy) <= r * r;
  }

  @override
  bool shouldRepaint(covariant HalftonePainter oldDelegate) {
    return oldDelegate.kind != kind ||
        oldDelegate.color != color ||
        oldDelegate.opacity != opacity ||
        oldDelegate.step != step ||
        oldDelegate.peak != peak ||
        oldDelegate.exponent != exponent ||
        oldDelegate.angle != angle ||
        oldDelegate.center != center ||
        oldDelegate.radius != radius ||
        oldDelegate.clipRadius != clipRadius ||
        oldDelegate.expand != expand ||
        oldDelegate.excludeCenter != excludeCenter;
  }
}

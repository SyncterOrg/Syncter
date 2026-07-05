import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

// ---------------------------------------------------------------------------
// Google Drive icon – lightweight widget-based approximation
// ---------------------------------------------------------------------------

/// An approximation of the Google Drive brand icon, built from Flutter
/// primitives.  Accepts a [tint] color so it can be themed to match the
/// surrounding UI.
class GoogleDriveIcon extends StatelessWidget {
  const GoogleDriveIcon({super.key, this.size = 24, this.tint});

  final double size;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final effectiveTint = tint ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GoogleDrivePainter(tint: effectiveTint)),
    );
  }
}

class _GoogleDrivePainter extends CustomPainter {
  _GoogleDrivePainter({required this.tint});

  final Color tint;

  // Google Drive brand palette (tinted for OLED)
  Color _yellow(Color base) => Color.lerp(base, AppBrandColors.googleDriveYellow, 0.2)!;
  Color _green(Color base) => Color.lerp(base, AppBrandColors.googleDriveAlt, 0.2)!;
  Color _blue(Color base) => Color.lerp(base, AppBrandColors.googleDrive, 0.2)!;

  @override
  void paint(Canvas canvas, Size s) {
    final y = _yellow(tint);
    final g = _green(tint);
    final b = _blue(tint);

    final half = s.width / 2;

    // We draw a simplified 6-sided Google Drive shape.
    // The original is essentially a coloured hexagon with 3 coloured panels
    // separated by white lines.  We approximate it with three overlapping
    // triangles that form the classic Drive icon.

    final paint = Paint()
      ..style = PaintingStyle.fill
      ..strokeWidth = 0;

    // --- Blue panel (bottom-left trapezoid) ---
    final bluePath = Path()
      ..moveTo(s.width * 0.08, s.height * 0.94)
      ..lineTo(half, s.height * 0.94)
      ..lineTo(half, s.height * 0.42)
      ..lineTo(s.width * 0.08, s.height * 0.42)
      ..close();
    paint.color = b.withValues(alpha: 0.55);
    canvas.drawPath(bluePath, paint);

    // --- Green panel (bottom-right trapezoid) ---
    final greenPath = Path()
      ..moveTo(half, s.height * 0.94)
      ..lineTo(s.width * 0.92, s.height * 0.94)
      ..lineTo(s.width * 0.92, s.height * 0.42)
      ..lineTo(half, s.height * 0.42)
      ..close();
    paint.color = g.withValues(alpha: 0.55);
    canvas.drawPath(greenPath, paint);

    // --- Yellow panel (top triangle / top half) ---
    final yellowPath = Path()
      ..moveTo(s.width * 0.08, s.height * 0.42)
      ..lineTo(half, s.height * 0.06)
      ..lineTo(s.width * 0.92, s.height * 0.42)
      ..close();
    paint.color = y.withValues(alpha: 0.55);
    canvas.drawPath(yellowPath, paint);

    // White divider lines
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, s.width * 0.035)
      ..color = tint.withValues(alpha: 0.20)
      ..strokeCap = StrokeCap.round;

    // Horizontal divider (between yellow and green/blue)
    canvas.drawLine(
      Offset(s.width * 0.08, s.height * 0.42),
      Offset(s.width * 0.92, s.height * 0.42),
      linePaint,
    );

    // Vertical divider (between blue and green)
    canvas.drawLine(
      Offset(half, s.height * 0.06),
      Offset(half, s.height * 0.94),
      linePaint,
    );

    // Thin outline
    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, s.width * 0.025)
      ..color = tint.withValues(alpha: 0.15);

    final outline = Path()
      ..moveTo(s.width * 0.08, s.height * 0.42)
      ..lineTo(half, s.height * 0.06)
      ..lineTo(s.width * 0.92, s.height * 0.42)
      ..lineTo(s.width * 0.92, s.height * 0.94)
      ..lineTo(s.width * 0.08, s.height * 0.94)
      ..close();
    canvas.drawPath(outline, outlinePaint);
  }

  @override
  bool shouldRepaint(_GoogleDrivePainter old) => old.tint != tint;
}

// ---------------------------------------------------------------------------
// Microsoft OneDrive icon – lightweight widget-based approximation
// ---------------------------------------------------------------------------

/// An approximation of the Microsoft OneDrive brand icon, built from Flutter
/// primitives.  Accepts a [tint] color so it can be themed.
class OneDriveIcon extends StatelessWidget {
  const OneDriveIcon({super.key, this.size = 24, this.tint});

  final double size;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final effectiveTint = tint ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _OneDrivePainter(tint: effectiveTint)),
    );
  }
}

class _OneDrivePainter extends CustomPainter {
  _OneDrivePainter({required this.tint});

  final Color tint;

  // OneDrive brand blue (tinted)
  Color _brandBlue(Color base) =>
      Color.lerp(base, AppBrandColors.oneDrive, 0.25)!;

  @override
  void paint(Canvas canvas, Size s) {
    final blue = _brandBlue(tint);

    final w = s.width;
    final h = s.height;

    // The OneDrive logo is a stylised layered cloud with a small square in
    // the bottom-right.  We approximate it with overlapping cloud-like
    // rounded shapes.

    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = blue.withValues(alpha: 0.50);

    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, w * 0.025)
      ..color = tint.withValues(alpha: 0.18)
      ..strokeCap = StrokeCap.round;

    // --- Lower layer (larger cloud body) ---
    final lowerCloud = Path()
      ..moveTo(w * 0.10, h * 0.72)
      ..cubicTo(w * 0.10, h * 0.58, w * 0.20, h * 0.48, w * 0.34, h * 0.48)
      ..cubicTo(w * 0.34, h * 0.32, w * 0.52, h * 0.24, w * 0.68, h * 0.32)
      ..cubicTo(w * 0.82, h * 0.24, w * 0.94, h * 0.34, w * 0.94, h * 0.48)
      ..cubicTo(w * 0.96, h * 0.52, w * 0.95, h * 0.56, w * 0.92, h * 0.72)
      ..close();
    canvas.drawPath(lowerCloud, fillPaint);
    canvas.drawPath(lowerCloud, strokePaint);

    // --- Upper layer (smaller cloud on top, slightly offset) ---
    final upperFill = Paint()
      ..style = PaintingStyle.fill
      ..color = blue.withValues(alpha: 0.30);

    final upperCloud = Path()
      ..moveTo(w * 0.20, h * 0.62)
      ..cubicTo(w * 0.20, h * 0.52, w * 0.28, h * 0.44, w * 0.40, h * 0.44)
      ..cubicTo(w * 0.40, h * 0.34, w * 0.52, h * 0.30, w * 0.64, h * 0.36)
      ..cubicTo(w * 0.74, h * 0.30, w * 0.86, h * 0.38, w * 0.86, h * 0.48)
      ..cubicTo(w * 0.88, h * 0.52, w * 0.87, h * 0.56, w * 0.84, h * 0.62)
      ..close();
    canvas.drawPath(upperCloud, upperFill);
    canvas.drawPath(upperCloud, strokePaint);

    // --- Bottom-right square (OneDrive "document" block) ---
    final blockSize = w * 0.18;
    final blockX = w * 0.72;
    final blockY = h * 0.62;

    final blockFill = Paint()
      ..style = PaintingStyle.fill
      ..color = blue.withValues(alpha: 0.40);

    final blockPath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(blockX, blockY, blockSize, blockSize * 0.85),
          const Radius.circular(2),
        ),
      );
    canvas.drawPath(blockPath, blockFill);

    // Tiny horizontal lines inside the block to suggest text
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, w * 0.015)
      ..color = tint.withValues(alpha: 0.15)
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < 3; i++) {
      final ly = blockY + blockSize * 0.25 + i * (blockSize * 0.20);
      canvas.drawLine(
        Offset(blockX + blockSize * 0.15, ly),
        Offset(blockX + blockSize * 0.75, ly),
        linePaint,
      );
    }

    // Block outline
    canvas.drawPath(blockPath, strokePaint);
  }

  @override
  bool shouldRepaint(_OneDrivePainter old) => old.tint != tint;
}

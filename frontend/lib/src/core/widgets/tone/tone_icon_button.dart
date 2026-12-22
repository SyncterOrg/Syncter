import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'halftone_painter.dart';
import 'tone_tap_target.dart';

/// Round hairline icon button (design `icon_button`, 32 px): `surface` fill,
/// 1 px line rim, round shape, a 16 px glyph and the B7e faint dot halo that
/// reaches 14 px beyond the circle.
class ToneIconButton extends StatelessWidget {
  const ToneIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.semanticLabel,
    this.size = 32,
    this.iconSize = 16,
    this.background,
  });

  final String icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final String? semanticLabel;
  final double size;
  final double iconSize;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final label = semanticLabel ?? tooltip;
    final enabled = onPressed != null;
    final hitSize = math.max(size, 44.0);
    final visual = CustomPaint(
      painter: HalftonePainter(
        kind: HalftoneKind.buttonHalo,
        color: mono.faint,
        opacity: 0.7,
        expand: 14,
      ),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: background ?? mono.surface,
          shape: BoxShape.circle,
          border: Border.all(color: mono.line),
        ),
        alignment: Alignment.center,
        child: QuietGlyph(
          icon,
          size: iconSize,
          color: enabled ? mono.muted : mono.faint,
        ),
      ),
    );
    Widget button = Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: hitSize,
          height: hitSize,
          child: Center(child: visual),
        ),
      ),
    );
    if (tooltip != null) {
      button = Tooltip(
        message: tooltip!,
        excludeFromSemantics: true,
        child: button,
      );
    }
    return ToneTapTarget(
      minSize: 44,
      layoutWidth: size,
      layoutHeight: size,
      child: button,
    );
  }
}

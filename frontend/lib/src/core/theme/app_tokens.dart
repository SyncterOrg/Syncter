import 'package:flutter/material.dart';

/// Mode-aware edge tokens.
///
/// DESIGN.md defines edges as translucent hairlines on top of the canvas:
///
/// * dark:  white at 8% over `#000000` → opaque `#141414`
/// * light: black at 32% over `#FFFFFF` → opaque `#A3A3A3`
/// * dividers: white at 3% (dark) / black at 6% (light)
///
/// [ColorScheme.outlineVariant] and `MonoTokens.edge` expose the two opaque
/// hairline values directly. Use them as-is; multiplying them by another alpha
/// produces a softer edge than the design system specifies.
abstract final class AppEdge {
  /// 8% white pre-blended over the pure-black canvas.
  static const Color dark = Color(0xFF141414);

  /// 32% black pre-blended over the pure-white canvas.
  static const Color light = Color(0xFFA3A3A3);

  /// 3% white on a dark canvas (alpha baked in). Use for dividers.
  static const Color darkSoft = Color(0x08FFFFFF);

  /// 6% black on a light canvas (alpha baked in). Use for dividers.
  static const Color lightSoft = Color(0x0F000000);

  /// Source alpha of the dark hairline over the canvas.
  static const double darkAlpha = 0.08;

  /// Source alpha of the light hairline over the canvas.
  static const double lightAlpha = 0.32;

  /// Source alpha of the dark divider.
  static const double darkSoftAlpha = 0.03;

  /// Source alpha of the light divider.
  static const double lightSoftAlpha = 0.06;

  /// Hover border step for dark surfaces: 8% → 16%.
  static const double hoverDarkAlpha = 0.16;

  /// Hover border step for light surfaces. The resting light edge is 32%, so
  /// the equivalent visible step is 40%; 16% would make the border *softer*
  /// than its resting state.
  static const double hoverLightAlpha = 0.40;
}

/// Shared motion tokens.
///
/// One curve and three durations keep component transitions coherent.
/// Hover/focus surfaces use [standard]; sheets, toasts and larger reveals use
/// [slow]; pushed pages and card-to-detail moves use [page].
abstract final class AppMotion {
  /// 90 ms — micro feedback such as icon tint changes.
  static const Duration fast = Duration(milliseconds: 90);

  /// 160 ms — hover/focus surfaces, tooltips, small state changes.
  static const Duration standard = Duration(milliseconds: 160);

  /// 240 ms — sheets, toasts and larger reveals.
  static const Duration slow = Duration(milliseconds: 240);

  /// 280 ms — pushed pages and the card-to-detail container transform.
  static const Duration page = Duration(milliseconds: 280);

  /// Standard decelerating curve (≈ easeOutCubic).
  static const Curve standardCurve = Curves.easeOutCubic;
}

/// Elevation shadows that are deliberately *not* part of the default card
/// language. Only dialogs / custom modal surfaces may use [dialog].
abstract final class AppShadows {
  /// DESIGN.md dialog shadow: solid black, 80 px blur, 32 px y-offset.
  static const List<BoxShadow> dialog = <BoxShadow>[
    BoxShadow(color: Color(0xFF000000), blurRadius: 80, offset: Offset(0, 32)),
  ];
}

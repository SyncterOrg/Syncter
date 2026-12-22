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

/// DESIGN.md typography, resolved from the active [ThemeData].
///
/// The getters alias the existing Material text roles so new code can opt in
/// without a screen-wide refactor:
///
/// ```dart
/// Text('Repositories', style: context.displaySm);
/// Text('Last backup 2 hours ago', style: context.bodySm);
/// ```
///
/// The fallback values mirror `AppTypographyProfile.buildTextTheme` and are
/// only used when a caller has substituted a plain Material theme.
extension AppText on BuildContext {
  TextTheme get _textTheme => Theme.of(this).textTheme;

  /// 32 px / 700 / 36 px line height / −1.0 tracking.
  TextStyle get displayXl =>
      _textTheme.displayLarge ??
      const TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.0,
        height: 36 / 32,
      );

  /// 28 px / 700 / 32 px / −0.85.
  TextStyle get displayLg =>
      _textTheme.displayMedium ??
      const TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.85,
        height: 32 / 28,
      );

  /// 22 px / 700 / 28 px / −0.7.
  TextStyle get displayMd =>
      _textTheme.displaySmall ??
      const TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.7,
        height: 28 / 22,
      );

  /// 18 px / 700 / 24 px / −0.65.
  TextStyle get displaySm =>
      _textTheme.headlineLarge ??
      const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.65,
        height: 24 / 18,
      );

  /// 16 px / 700 / 22 px / −0.55.
  TextStyle get displayXs =>
      _textTheme.headlineMedium ??
      const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.55,
        height: 22 / 16,
      );

  /// 16 px / 500 / 1.43 line height.
  TextStyle get bodyLg =>
      _textTheme.bodyLarge ??
      const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.02,
        height: 1.43,
      );

  /// 14 px / 500 / 1.43 line height.
  TextStyle get bodyMd =>
      _textTheme.bodyMedium ??
      const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.02,
        height: 1.43,
      );

  /// 13 px / 500 / 1.43 line height.
  TextStyle get bodySm =>
      _textTheme.bodySmall ??
      const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.02,
        height: 1.43,
      );

  /// 14 px / 700 / 20 px / +0.1.
  TextStyle get labelLg =>
      _textTheme.labelLarge ??
      const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.1,
        height: 20 / 14,
      );

  /// 12 px / 700 / 16 px / +0.12.
  TextStyle get labelMd =>
      _textTheme.labelMedium ??
      const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.12,
        height: 16 / 12,
      );

  /// 11 px / 700 / 14 px / +0.16.
  TextStyle get labelSm =>
      _textTheme.labelSmall ??
      const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.16,
        height: 14 / 11,
      );

  /// 13.5 px / 500 JetBrains Mono / 18 px / +0.14.
  ///
  /// The family is the preset's code font. It is intentionally hard-coded
  /// here to keep `app_tokens.dart` independent of `app_theme.dart` (which
  /// imports this file); the preset is `syncterMono` everywhere today.
  TextStyle get captionMono {
    final theme = Theme.of(this);
    return (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
      fontFamily: 'JetBrains Mono',
      fontSize: 13.5,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.14,
      height: 18 / 13.5,
      color: theme.colorScheme.onSurface,
    );
  }
}

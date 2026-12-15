import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'app_tokens.dart';

enum AppThemePresetId { syncterMono }

enum AppStatusTone { accent, success, warning, info, danger }

@immutable
class AppTypographyProfile {
  final String displayFontFamily;
  final String bodyFontFamily;
  final String codeFontFamily;
  final bool brandingUppercaseTracking;

  const AppTypographyProfile({
    required this.displayFontFamily,
    required this.bodyFontFamily,
    required this.codeFontFamily,
    this.brandingUppercaseTracking = false,
  });

  TextTheme buildTextTheme(Brightness brightness) {
    final base = brightness == Brightness.dark
        ? ThemeData.dark(useMaterial3: true).textTheme
        : ThemeData.light(useMaterial3: true).textTheme;

    // DESIGN.md v3 body weight is 400 for body copy in both themes.
    final bodyWeight = FontWeight.w400;

    // The branding profile is a legacy opt-in variant. The default preset
    // (syncterMono) always takes the 700-weight, negative-tracking branch.
    final displayWeight = brandingUppercaseTracking
        ? FontWeight.w500
        : FontWeight.w700;

    double displayTracking(double tight) =>
        brandingUppercaseTracking ? tight.abs() * 2.4 : tight;

    TextStyle style(
      TextStyle? base, {
      required String fontFamily,
      required double fontSize,
      required FontWeight fontWeight,
      required double letterSpacing,
      required double height,
    }) {
      return (base ?? const TextStyle()).copyWith(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        letterSpacing: letterSpacing,
        height: height,
      );
    }

    TextStyle display(
      TextStyle? base, {
      required double fontSize,
      required double lineHeight,
      required double tracking,
    }) {
      return style(
        base,
        fontFamily: displayFontFamily,
        fontSize: fontSize,
        fontWeight: displayWeight,
        letterSpacing: displayTracking(tracking),
        height: lineHeight / fontSize,
      );
    }

    TextStyle body(
      TextStyle? base, {
      required double fontSize,
      required double lineHeight,
    }) {
      return style(
        base,
        fontFamily: bodyFontFamily,
        fontSize: fontSize,
        fontWeight: bodyWeight,
        letterSpacing: 0.02,
        height: lineHeight / fontSize,
      );
    }

    TextStyle label(
      TextStyle? base, {
      required double fontSize,
      required double lineHeight,
      required double tracking,
    }) {
      return style(
        base,
        fontFamily: bodyFontFamily,
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        letterSpacing: tracking,
        height: lineHeight / fontSize,
      );
    }

    TextStyle title(
      TextStyle? base, {
      required double fontSize,
      required double lineHeight,
      required double tracking,
      FontWeight fontWeight = FontWeight.w600,
    }) {
      return style(
        base,
        fontFamily: displayFontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        letterSpacing: tracking,
        height: lineHeight / fontSize,
      );
    }

    return base.copyWith(
      // DESIGN.md display ladder: 32 / 28 / 22 / 18 / 16.
      displayLarge: display(
        base.displayLarge,
        fontSize: 32,
        lineHeight: 36,
        tracking: -1.0,
      ),
      displayMedium: display(
        base.displayMedium,
        fontSize: 28,
        lineHeight: 32,
        tracking: -0.85,
      ),
      displaySmall: display(
        base.displaySmall,
        fontSize: 22,
        lineHeight: 28,
        tracking: -0.7,
      ),
      headlineLarge: display(
        base.headlineLarge,
        fontSize: 18,
        lineHeight: 24,
        tracking: -0.65,
      ),
      headlineMedium: display(
        base.headlineMedium,
        fontSize: 16,
        lineHeight: 22,
        tracking: -0.55,
      ),
      // Existing screens consume the title/headline names heavily. Keep them
      // on the same ladder instead of leaving Material's 24/22/20 defaults.
      headlineSmall: display(
        base.headlineSmall,
        fontSize: 16,
        lineHeight: 22,
        tracking: -0.55,
      ),
      titleLarge: title(
        base.titleLarge,
        fontSize: 18,
        lineHeight: 24,
        tracking: -0.5,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: title(
        base.titleMedium,
        fontSize: 16,
        lineHeight: 22,
        tracking: -0.3,
      ),
      titleSmall: title(
        base.titleSmall,
        fontSize: 14,
        lineHeight: 20,
        tracking: -0.1,
      ),
      // Body: 16 / 14 / 13 at the design's 1.43 line height.
      bodyLarge: body(base.bodyLarge, fontSize: 16, lineHeight: 16 * 1.43),
      bodyMedium: body(base.bodyMedium, fontSize: 14, lineHeight: 14 * 1.43),
      bodySmall: body(base.bodySmall, fontSize: 13, lineHeight: 13 * 1.43),
      // Labels: 14 / 12 / 11.
      labelLarge: label(
        base.labelLarge,
        fontSize: 14,
        lineHeight: 20,
        tracking: 0.1,
      ),
      labelMedium: label(
        base.labelMedium,
        fontSize: 12,
        lineHeight: 16,
        tracking: 0.12,
      ),
      labelSmall: label(
        base.labelSmall,
        fontSize: 11,
        lineHeight: 14,
        tracking: 0.16,
      ),
    );
  }
}

@immutable
class AppIconProfile {
  final double sizeScale;
  final double containerRadius;
  final double containerOpacity;
  final double emphasisOpacity;
  final double cardRadius;

  const AppIconProfile({
    required this.sizeScale,
    required this.containerRadius,
    required this.containerOpacity,
    required this.emphasisOpacity,
    this.cardRadius = 20,
  });
}

@immutable
class AppPaletteVariant {
  final Brightness brightness;
  final Color primary;
  final Color secondary;
  final Color tertiary;
  final Color surface;
  final Color surfaceContainerLow;
  final Color surfaceContainer;
  final Color surfaceContainerHigh;
  final Color surfaceContainerHighest;

  /// Opaque, pre-blended hairline: `#141414` on the dark canvas and `#A3A3A3`
  /// on the light canvas. Paint it directly; it is already at the DESIGN
  /// 8% / 32% edge, not a base color that needs an alpha multiplier.
  final Color outlineVariant;

  final Color error;

  const AppPaletteVariant({
    required this.brightness,
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.surface,
    required this.surfaceContainerLow,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.surfaceContainerHighest,
    required this.outlineVariant,
    required this.error,
  });

  ColorScheme toColorScheme() {
    final isDark = brightness == Brightness.dark;

    // Ink tokens — flip per mode so contrast stays high.
    // Dark: pure white ink (#F5F5F5), muted (#9A9A9A).
    // Light: near-black ink (#0A0A0A), muted (#5A5A5A).
    const onSurfaceDark = Color(0xFFF5F5F5);
    const onSurfaceLight = Color(0xFF0A0A0A);
    const onSurfaceVariantDark = Color(0xFF9A9A9A);
    const onSurfaceVariantLight = Color(0xFF5A5A5A);

    final onSurfaceValue = isDark ? onSurfaceDark : onSurfaceLight;
    final onSurfaceVariantValue = isDark
        ? onSurfaceVariantDark
        : onSurfaceVariantLight;

    // Control boundaries (inputs, outlined buttons) need 3:1 against the
    // canvas for WCAG 1.4.11. This is intentionally stronger than the
    // decorative 8% / 32% hairline in [outlineVariant].
    final controlEdge = Color.alphaBlend(
      onSurfaceValue.withValues(alpha: isDark ? 0.38 : 0.46),
      surface,
    );

    // Container backgrounds: minimal accent bleed.
    Color container(Color accent) =>
        Color.lerp(surface, accent, isDark ? 0.05 : 0.08)!;

    Color onContainer(Color accent) =>
        Color.lerp(accent, surface, isDark ? 0.30 : 0.18)!;

    // Seed from neutral gray so auto-generated properties stay gray.
    final base = ColorScheme.fromSeed(
      seedColor: isDark ? const Color(0xFF2A2A2E) : const Color(0xFF6E6E6E),
      brightness: brightness,
    );

    final onPrimaryValue = isDark
        ? const Color(0xFF000000)
        : const Color(0xFFFFFFFF);
    final onErrorValue = isDark
        ? const Color(0xFFFFFFFF)
        : const Color(0xFFFFFFFF);

    return base.copyWith(
      primary: primary,
      onPrimary: onPrimaryValue,
      primaryContainer: container(primary),
      onPrimaryContainer: onContainer(primary),
      secondary: secondary,
      onSecondary: onPrimaryValue,
      secondaryContainer: container(secondary),
      onSecondaryContainer: onContainer(secondary),
      tertiary: tertiary,
      onTertiary: onPrimaryValue,
      tertiaryContainer: container(tertiary),
      onTertiaryContainer: onContainer(tertiary),
      surface: surface,
      onSurface: onSurfaceValue,
      onSurfaceVariant: onSurfaceVariantValue,
      surfaceContainerLowest: isDark
          ? Color.lerp(surface, Colors.black, 0.5)!
          : const Color(0xFFFFFFFF),
      surfaceContainerLow: surfaceContainerLow,
      surfaceContainer: surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh,
      surfaceContainerHighest: surfaceContainerHighest,
      surfaceDim: isDark ? surface : Color.lerp(surface, Colors.black, 0.06)!,
      surfaceBright: isDark
          ? Color.lerp(surface, Colors.white, 0.06)!
          : surface,
      outlineVariant: outlineVariant,
      outline: controlEdge,
      error: error,
      onError: onErrorValue,
      errorContainer: isDark
          ? Color.lerp(error, Colors.black, 0.65)!
          : Color.lerp(error, Colors.white, 0.40)!,
      onErrorContainer: onSurfaceValue,
      shadow: isDark ? Colors.black : const Color(0xFF1A1A1A),
      surfaceTint: primary,
    );
  }
}

/// Monochrome-specific custom tokens.
///
/// [edge] and [edgeSoft] are ready to paint: [edge] is the opaque pre-blended
/// hairline and [edgeSoft] is the alpha-baked divider color. The remaining
/// fields are opaque bases; use `.withValues(alpha: ...)` only when a local
/// variant is genuinely needed.
@immutable
class MonoTokens extends ThemeExtension<MonoTokens> {
  /// Primary text color — pure white ink (#F5F5F5).
  final Color ink;

  /// Muted secondary text (#9A9A9A).
  final Color inkMuted;

  /// Subtle / disabled text (#555555).
  final Color inkSubtle;

  /// Opaque hairline edge (#141414 dark, #A3A3A3 light). Use directly on a
  /// card or input; do not multiply it by another alpha.
  final Color edge;

  /// Alpha-baked divider edge (white 3% dark / black 6% light).
  final Color edgeSoft;

  /// Emphatic accent — pure white (#FFFFFF).
  final Color accent;

  /// Accent at soft alpha (white at ~10% alpha).
  final Color accentSoft;

  /// Destructive / error foreground (#B94545).
  final Color danger;

  /// Destructive surface fill (danger at ~10% alpha).
  final Color dangerSurface;

  // ---------------------------------------------------------------------------
  // Screen tone (DESIGN.md revamp · the Screen tone design system)
  // ---------------------------------------------------------------------------
  //
  // The values below come from `design/figcraft/revamp_quiet.py` (DARK/LIGHT)
  // and are built per brightness in [AppThemeBuilder._buildMonoTokens]. They
  // extend, not replace, the monochrome tokens above: where a value already
  // exists one-to-one (`ink`, `danger`) the Screen tone reuses it.

  /// Page canvas (#000000 dark / #FFFFFF light). Same as `ColorScheme.surface`.
  final Color canvas;

  /// Card and control surface (#0A0A0A / #FAFAFA).
  final Color surface;

  /// Raised surface: hover fills, chips, skeletons (#151515 / #F2F2F2).
  final Color raised;

  /// Soft surface: wells and inert fills (#26262A / #EDEEF0).
  final Color soft;

  /// Secondary text (#939393 / #6C6C6C).
  final Color muted;

  /// Section-label and hint ink (#878787 / #787878).
  final Color subtle;

  /// Disabled and placeholder ink (#5D5D5D / #A2A2A2).
  final Color faint;

  /// Translucent hairline stroke (#FFFFFF1A / #0A0A0A17). Unlike [edge] this
  /// keeps its alpha, so it can sit on any surface.
  final Color line;

  /// Progress and slider track (#FFFFFF1F / #0A0A0A14).
  final Color track;

  /// Healthy / success ink (#7FB79A / #3F8F69).
  final Color ok;

  /// Sheet surface behind the scrim (#0C0C0C / #FFFFFF).
  final Color sheet;

  /// Modal scrim (#000000B8 / #0A0A0A47).
  final Color scrim;

  /// Floating bar fill: tab bar, toasts, pills (#0F0F0FE6 / #FFFFFFEB).
  final Color tab;

  /// Active-tab wash on the floating bar (#FFFFFF17 / #0A0A0A0D).
  final Color tabActive;

  /// Drop shadow for floating surfaces (black 60% / black 12%,
  /// offset 0/16, blur 40, spread −12).
  final List<BoxShadow> floatShadow;

  const MonoTokens({
    required this.ink,
    required this.inkMuted,
    required this.inkSubtle,
    required this.edge,
    required this.edgeSoft,
    required this.accent,
    required this.accentSoft,
    required this.danger,
    required this.dangerSurface,
    this.canvas = const Color(0xFF000000),
    this.surface = const Color(0xFF0A0A0A),
    this.raised = const Color(0xFF151515),
    this.soft = const Color(0xFF26262A),
    this.muted = const Color(0xFF939393),
    this.subtle = const Color(0xFF878787),
    this.faint = const Color(0xFF5D5D5D),
    this.line = const Color(0x1AFFFFFF),
    this.track = const Color(0x1FFFFFFF),
    this.ok = const Color(0xFF7FB79A),
    this.sheet = const Color(0xFF0C0C0C),
    this.scrim = const Color(0xB8000000),
    this.tab = const Color(0xE60F0F0F),
    this.tabActive = const Color(0x17FFFFFF),
    this.floatShadow = const [
      BoxShadow(
        color: Color(0x99000000),
        offset: Offset(0, 16),
        blurRadius: 40,
        spreadRadius: -12,
      ),
    ],
  });

  @override
  MonoTokens copyWith({
    Color? ink,
    Color? inkMuted,
    Color? inkSubtle,
    Color? edge,
    Color? edgeSoft,
    Color? accent,
    Color? accentSoft,
    Color? danger,
    Color? dangerSurface,
    Color? canvas,
    Color? surface,
    Color? raised,
    Color? soft,
    Color? muted,
    Color? subtle,
    Color? faint,
    Color? line,
    Color? track,
    Color? ok,
    Color? sheet,
    Color? scrim,
    Color? tab,
    Color? tabActive,
    List<BoxShadow>? floatShadow,
  }) {
    return MonoTokens(
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      inkSubtle: inkSubtle ?? this.inkSubtle,
      edge: edge ?? this.edge,
      edgeSoft: edgeSoft ?? this.edgeSoft,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      danger: danger ?? this.danger,
      dangerSurface: dangerSurface ?? this.dangerSurface,
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      raised: raised ?? this.raised,
      soft: soft ?? this.soft,
      muted: muted ?? this.muted,
      subtle: subtle ?? this.subtle,
      faint: faint ?? this.faint,
      line: line ?? this.line,
      track: track ?? this.track,
      ok: ok ?? this.ok,
      sheet: sheet ?? this.sheet,
      scrim: scrim ?? this.scrim,
      tab: tab ?? this.tab,
      tabActive: tabActive ?? this.tabActive,
      floatShadow: floatShadow ?? this.floatShadow,
    );
  }

  @override
  ThemeExtension<MonoTokens> lerp(
    covariant ThemeExtension<MonoTokens>? other,
    double t,
  ) {
    if (other is! MonoTokens) return this;
    return MonoTokens(
      ink: Color.lerp(ink, other.ink, t) ?? ink,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t) ?? inkMuted,
      inkSubtle: Color.lerp(inkSubtle, other.inkSubtle, t) ?? inkSubtle,
      edge: Color.lerp(edge, other.edge, t) ?? edge,
      edgeSoft: Color.lerp(edgeSoft, other.edgeSoft, t) ?? edgeSoft,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t) ?? accentSoft,
      danger: Color.lerp(danger, other.danger, t) ?? danger,
      dangerSurface:
          Color.lerp(dangerSurface, other.dangerSurface, t) ?? dangerSurface,
      canvas: Color.lerp(canvas, other.canvas, t) ?? canvas,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      raised: Color.lerp(raised, other.raised, t) ?? raised,
      soft: Color.lerp(soft, other.soft, t) ?? soft,
      muted: Color.lerp(muted, other.muted, t) ?? muted,
      subtle: Color.lerp(subtle, other.subtle, t) ?? subtle,
      faint: Color.lerp(faint, other.faint, t) ?? faint,
      line: Color.lerp(line, other.line, t) ?? line,
      track: Color.lerp(track, other.track, t) ?? track,
      ok: Color.lerp(ok, other.ok, t) ?? ok,
      sheet: Color.lerp(sheet, other.sheet, t) ?? sheet,
      scrim: Color.lerp(scrim, other.scrim, t) ?? scrim,
      tab: Color.lerp(tab, other.tab, t) ?? tab,
      tabActive: Color.lerp(tabActive, other.tabActive, t) ?? tabActive,
      floatShadow:
          BoxShadow.lerpList(floatShadow, other.floatShadow, t) ?? floatShadow,
    );
  }
}

@immutable
class AppBrandColors {
  const AppBrandColors._();

  // Monochrome equivalents — all brand colors are now grayscale / white.
  // These stubs exist for backward compat; consumers should migrate to
  // MonoTokens / colorScheme. Values will be removed in a future cleanup.

  static const Color googleDrive = Color(0xFFFFFFFF);
  static const Color googleDriveAlt = Color(0xFFFFFFFF);
  static const Color googleDriveYellow = Color(0xFFFFFFFF);

  static const Color oneDrive = Color(0xFFFFFFFF);
  static const Color oneDriveAlt = Color(0xFFFFFFFF);

  static const Color dropbox = Color(0xFFE0E0E0);
  static const Color dropboxAlt = Color(0xFFE0E0E0);

  static const Color cloudflareR2 = Color(0xFFFFFFFF);
  static const Color cloudflareR2Alt = Color(0xFFFFFFFF);

  static const Color backblazeB2 = Color(0xFFE0E0E0);
  static const Color backblazeB2Alt = Color(0xFFE0E0E0);

  static const Color s3Compatible = Color(0xFFFFFFFF);
  static const Color s3CompatibleAlt = Color(0xFFFFFFFF);

  static const Color sftp = Color(0xFFE0E0E0);
  static const Color sftpAlt = Color(0xFFE0E0E0);

  static const Color smb = Color(0xFFFFFFFF);
  static const Color smbAlt = Color(0xFFFFFFFF);

  static const Color webdav = Color(0xFFE0E0E0);
  static const Color webdavAlt = Color(0xFFE0E0E0);

  // Creation / positive action — white.
  static const Color createAction = Color(0xFFFFFFFF);

  // macOS traffic light chrome — now monochrome.
  static const Color trafficRedDark = Color(0xFFFFFFFF);
  static const Color trafficRedLight = Color(0xFFFFFFFF);
  static const Color trafficOrangeDark = Color(0xFFB0B0B0);
  static const Color trafficOrangeLight = Color(0xFFB0B0B0);
  static const Color trafficGreenDark = Color(0xFFFFFFFF);
  static const Color trafficGreenLight = Color(0xFFFFFFFF);

  // Brand mark tint — white on black canvas, black on white.
  static const Color brandMarkDark = Color(0xFFFFFFFF);
  static const Color brandMarkLight = Color(0xFF000000);
}

@immutable
class AppThemePreset {
  final AppThemePresetId id;
  final String label;
  final String description;
  final AppTypographyProfile typography;
  final AppIconProfile icons;
  final AppPaletteVariant light;
  final AppPaletteVariant dark;

  const AppThemePreset({
    required this.id,
    required this.label,
    required this.description,
    required this.typography,
    required this.icons,
    required this.light,
    required this.dark,
  });

  AppPaletteVariant paletteFor(Brightness brightness) {
    return brightness == Brightness.dark ? dark : light;
  }
}

@immutable
class AppThemeTokens extends ThemeExtension<AppThemeTokens> {
  final AppThemePresetId presetId;
  final String presetLabel;
  final String presetDescription;
  final String codeFontFamily;
  final LinearGradient heroGradient;
  final double mutedHigh;
  final double mutedMedium;
  final double mutedLow;

  /// Legacy multiplier for call sites that still write
  /// `outlineVariant.withValues(alpha: tokens.borderOpacity)`.
  ///
  /// Edges are now opaque pre-blended hairlines, so this is `1.0` and the
  /// expression above renders the correct 8% / 32% edge. New code should use
  /// `colorScheme.outlineVariant` directly.
  final double borderOpacity;

  /// Legacy counterpart to [borderOpacity]; likewise `1.0`.
  final double strongBorderOpacity;
  final double iconContainerRadius;
  final double iconContainerOpacity;
  final Color success;
  final Color successSurface;
  final Color warning;
  final Color warningSurface;
  final Color info;
  final Color infoSurface;
  final Color danger;
  final Color dangerSurface;
  final double glassBlurSigma;
  final LinearGradient glassBorderGradient;
  final double glassCardOpacity;
  final double cardRadius;

  const AppThemeTokens({
    required this.presetId,
    required this.presetLabel,
    required this.presetDescription,
    required this.codeFontFamily,
    required this.heroGradient,
    required this.mutedHigh,
    required this.mutedMedium,
    required this.mutedLow,
    required this.borderOpacity,
    required this.strongBorderOpacity,
    required this.iconContainerRadius,
    required this.iconContainerOpacity,
    required this.success,
    required this.successSurface,
    required this.warning,
    required this.warningSurface,
    required this.info,
    required this.infoSurface,
    required this.danger,
    required this.dangerSurface,
    this.glassBlurSigma = 0.0,
    this.glassBorderGradient = const LinearGradient(
      colors: [Colors.transparent, Colors.transparent],
    ),
    this.glassCardOpacity = 1.0,
    this.cardRadius = 20.0,
  });

  Color toneColor(AppStatusTone tone, ColorScheme colorScheme) {
    return switch (tone) {
      AppStatusTone.accent => colorScheme.primary,
      AppStatusTone.success => success,
      AppStatusTone.warning => warning,
      AppStatusTone.info => info,
      AppStatusTone.danger => danger,
    };
  }

  Color toneSurface(AppStatusTone tone, ColorScheme colorScheme) {
    return switch (tone) {
      AppStatusTone.accent => colorScheme.primary.withValues(alpha: 0.14),
      AppStatusTone.success => successSurface,
      AppStatusTone.warning => warningSurface,
      AppStatusTone.info => infoSurface,
      AppStatusTone.danger => dangerSurface,
    };
  }

  @override
  AppThemeTokens copyWith({
    AppThemePresetId? presetId,
    String? presetLabel,
    String? presetDescription,
    String? codeFontFamily,
    LinearGradient? heroGradient,
    double? mutedHigh,
    double? mutedMedium,
    double? mutedLow,
    double? borderOpacity,
    double? strongBorderOpacity,
    double? iconContainerRadius,
    double? iconContainerOpacity,
    Color? success,
    Color? successSurface,
    Color? warning,
    Color? warningSurface,
    Color? info,
    Color? infoSurface,
    Color? danger,
    Color? dangerSurface,
    double? glassBlurSigma,
    LinearGradient? glassBorderGradient,
    double? glassCardOpacity,
    double? cardRadius,
  }) {
    return AppThemeTokens(
      presetId: presetId ?? this.presetId,
      presetLabel: presetLabel ?? this.presetLabel,
      presetDescription: presetDescription ?? this.presetDescription,
      codeFontFamily: codeFontFamily ?? this.codeFontFamily,
      heroGradient: heroGradient ?? this.heroGradient,
      mutedHigh: mutedHigh ?? this.mutedHigh,
      mutedMedium: mutedMedium ?? this.mutedMedium,
      mutedLow: mutedLow ?? this.mutedLow,
      borderOpacity: borderOpacity ?? this.borderOpacity,
      strongBorderOpacity: strongBorderOpacity ?? this.strongBorderOpacity,
      iconContainerRadius: iconContainerRadius ?? this.iconContainerRadius,
      iconContainerOpacity: iconContainerOpacity ?? this.iconContainerOpacity,
      success: success ?? this.success,
      successSurface: successSurface ?? this.successSurface,
      warning: warning ?? this.warning,
      warningSurface: warningSurface ?? this.warningSurface,
      info: info ?? this.info,
      infoSurface: infoSurface ?? this.infoSurface,
      danger: danger ?? this.danger,
      dangerSurface: dangerSurface ?? this.dangerSurface,
      glassBlurSigma: glassBlurSigma ?? this.glassBlurSigma,
      glassBorderGradient: glassBorderGradient ?? this.glassBorderGradient,
      glassCardOpacity: glassCardOpacity ?? this.glassCardOpacity,
      cardRadius: cardRadius ?? this.cardRadius,
    );
  }

  @override
  ThemeExtension<AppThemeTokens> lerp(
    covariant ThemeExtension<AppThemeTokens>? other,
    double t,
  ) {
    if (other is! AppThemeTokens) return this;

    return AppThemeTokens(
      presetId: t < 0.5 ? presetId : other.presetId,
      presetLabel: t < 0.5 ? presetLabel : other.presetLabel,
      presetDescription: t < 0.5 ? presetDescription : other.presetDescription,
      codeFontFamily: t < 0.5 ? codeFontFamily : other.codeFontFamily,
      heroGradient:
          LinearGradient.lerp(heroGradient, other.heroGradient, t) ??
          heroGradient,
      mutedHigh: lerpDouble(mutedHigh, other.mutedHigh, t) ?? mutedHigh,
      mutedMedium: lerpDouble(mutedMedium, other.mutedMedium, t) ?? mutedMedium,
      mutedLow: lerpDouble(mutedLow, other.mutedLow, t) ?? mutedLow,
      borderOpacity:
          lerpDouble(borderOpacity, other.borderOpacity, t) ?? borderOpacity,
      strongBorderOpacity:
          lerpDouble(strongBorderOpacity, other.strongBorderOpacity, t) ??
          strongBorderOpacity,
      iconContainerRadius:
          lerpDouble(iconContainerRadius, other.iconContainerRadius, t) ??
          iconContainerRadius,
      iconContainerOpacity:
          lerpDouble(iconContainerOpacity, other.iconContainerOpacity, t) ??
          iconContainerOpacity,
      success: Color.lerp(success, other.success, t) ?? success,
      successSurface:
          Color.lerp(successSurface, other.successSurface, t) ?? successSurface,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      warningSurface:
          Color.lerp(warningSurface, other.warningSurface, t) ?? warningSurface,
      info: Color.lerp(info, other.info, t) ?? info,
      infoSurface: Color.lerp(infoSurface, other.infoSurface, t) ?? infoSurface,
      danger: Color.lerp(danger, other.danger, t) ?? danger,
      dangerSurface:
          Color.lerp(dangerSurface, other.dangerSurface, t) ?? dangerSurface,
      glassBlurSigma:
          lerpDouble(glassBlurSigma, other.glassBlurSigma, t) ?? glassBlurSigma,
      glassBorderGradient:
          LinearGradient.lerp(
            glassBorderGradient,
            other.glassBorderGradient,
            t,
          ) ??
          glassBorderGradient,
      glassCardOpacity:
          lerpDouble(glassCardOpacity, other.glassCardOpacity, t) ??
          glassCardOpacity,
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t) ?? cardRadius,
    );
  }
}

class AppThemeCatalog {
  static final List<AppThemePreset> presets = [
    AppThemePreset(
      id: AppThemePresetId.syncterMono,
      label: 'Syncter Mono',
      description:
          'Pure black monochrome canvas with white accent and near-black '
          'surface elevations. Inter for display + body, '
          'JetBrains Mono for code.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Inter',
        bodyFontFamily: 'Inter',
        codeFontFamily: 'JetBrains Mono',
      ),
      icons: const AppIconProfile(
        sizeScale: 1.0,
        containerRadius: 10,
        containerOpacity: 0.10,
        emphasisOpacity: 0.18,
        cardRadius: 12,
      ),
      // Light variant — monochrome noir inversion. White canvas, near-black
      // ink, pure-black accent. Same monochrome aesthetic as dark.
      light: AppPaletteVariant(
        brightness: Brightness.light,
        // Pure black accent — the only "color" in monochrome mode.
        primary: const Color(0xFF000000),
        // Neutral monochrome — secondary hierarchy.
        secondary: const Color(0xFF555555),
        // Black tertiary — same as primary, keeps downstream code working.
        tertiary: const Color(0xFF000000),
        // True white canvas — pixels on.
        surface: const Color(0xFFFFFFFF),
        // Inverted elevation steps — darker (toward black) as elevation rises.
        surfaceContainerLow: const Color(0xFFFAFAFA),
        surfaceContainer: const Color(0xFFF0F0F0),
        surfaceContainerHigh: const Color(0xFFE0E0E0),
        surfaceContainerHighest: const Color(0xFFCFCFCF),
        // Hairline edge — 32% black pre-blended over white (#A3A3A3). Paint it
        // directly; it is already the DESIGN edge, not a base needing alpha.
        outlineVariant: AppEdge.light,
        // Muted red — the one allowed color, for destructive actions.
        error: const Color(0xFFB94545),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        // Pure white accent — the only "color" in monochrome mode.
        primary: const Color(0xFFFFFFFF),
        // Neutral monochrome — secondary hierarchy.
        secondary: const Color(0xFFCCCCCC),
        // White tertiary — same as primary, keeps downstream code working.
        tertiary: const Color(0xFFFFFFFF),
        // True black canvas — pixels off.
        surface: const Color(0xFF000000),
        // Tight elevation steps: ~0.4% lightness per level.
        surfaceContainerLow: const Color(0xFF070707),
        surfaceContainer: const Color(0xFF070707),
        surfaceContainerHigh: const Color(0xFF0E0E0E),
        surfaceContainerHighest: const Color(0xFF1A1A1A),
        // Hairline edge — 8% white pre-blended over black (#141414). Paint it
        // directly; it is already the DESIGN edge, not a base needing alpha.
        outlineVariant: AppEdge.dark,
        // Muted red — the one allowed color, for destructive actions.
        // Dark variant lifted to #C55454 so error/danger text clears the
        // 4.5:1 AA contrast floor on the pure-black canvas (product commits
        // to WCAG 2.2 AA). Light keeps #B94545 (5.2:1 on white).
        error: const Color(0xFFC55454),
      ),
    ),
  ];

  static AppThemePreset resolve(AppThemePresetId id) {
    return presets.firstWhere(
      (preset) => preset.id == id,
      orElse: () => presets.first,
    );
  }
}

/// One fade-through page transition for every platform.
///
/// Flutter ships a different stock transition per platform; Syncter uses this
/// single builder so routes feel identical on desktop, mobile, and web. When
/// the platform requests reduced motion the builder returns the child
/// unchanged — no fade, no slide, no delay.
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }

    final incoming = CurvedAnimation(
      parent: animation,
      curve: AppMotion.standardCurve,
      reverseCurve: AppMotion.standardCurve,
    );
    final outgoing = CurvedAnimation(
      parent: secondaryAnimation,
      curve: AppMotion.standardCurve,
    );

    return FadeTransition(
      opacity: incoming,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.012),
          end: Offset.zero,
        ).animate(incoming),
        // Fade the outgoing route under the incoming one.
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0).animate(outgoing),
          child: child,
        ),
      ),
    );
  }
}

const PageTransitionsTheme _appPageTransitions = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: AppPageTransitionsBuilder(),
    TargetPlatform.iOS: AppPageTransitionsBuilder(),
    TargetPlatform.macOS: AppPageTransitionsBuilder(),
    TargetPlatform.windows: AppPageTransitionsBuilder(),
    TargetPlatform.linux: AppPageTransitionsBuilder(),
    TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
  },
);

class AppThemeBuilder {
  static ThemeData build({
    required AppThemePreset preset,
    required Brightness brightness,
  }) {
    final palette = preset.paletteFor(brightness);
    final colorScheme = palette.toColorScheme();
    final textTheme = preset.typography.buildTextTheme(brightness);
    final tokens = _buildTokens(preset, palette, colorScheme);
    final mono = _buildMonoTokens(palette, colorScheme);
    final radius = BorderRadius.circular(preset.icons.cardRadius);

    // Focus: 45% onSurface clears the 3:1 WCAG 2.4.11 floor on both canvases.
    // Filled buttons use onPrimary because their fill is the accent itself.
    final focusOverlay = colorScheme.onSurface.withValues(alpha: 0.45);
    final filledFocusOverlay = colorScheme.onPrimary.withValues(alpha: 0.45);

    // Dialog chrome: DESIGN.md calls for a 6% edge (not the 8% card edge),
    // pre-blended so the stock Dialog stays opaque / non-glassy.
    final dialogEdge = Color.alphaBlend(
      colorScheme.onSurface.withValues(alpha: 0.06),
      colorScheme.surface,
    );

    final cardEdge = colorScheme.outlineVariant;

    WidgetStateProperty<Color?> overlayFor({
      required Color base,
      required Color focus,
    }) {
      return WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) return null;
        // 45% is the visible focus treatment; 10% is pressed, 4% hover.
        if (states.contains(WidgetState.focused)) return focus;
        if (states.contains(WidgetState.pressed)) {
          return base.withValues(alpha: 0.10);
        }
        if (states.contains(WidgetState.hovered)) {
          return base.withValues(alpha: 0.04);
        }
        return null;
      });
    }

    final surfaceOverlay = overlayFor(
      base: colorScheme.onSurface,
      focus: focusOverlay,
    );
    final filledOverlay = overlayFor(
      base: colorScheme.onPrimary,
      focus: filledFocusOverlay,
    );
    final borderRadius12 = BorderRadius.circular(12);

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      // Canvas locks to palette surface per mode:
      // dark = #000, light = #FFF. Mono spec forbids tinted scaffolds.
      scaffoldBackgroundColor: colorScheme.surface,
      canvasColor: colorScheme.surface,
      focusColor: focusOverlay,
      hoverColor: colorScheme.onSurface.withValues(alpha: 0.04),
      splashFactory: InkRipple.splashFactory,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      textTheme: textTheme,
      primaryTextTheme: textTheme.apply(
        bodyColor: colorScheme.onPrimary,
        displayColor: colorScheme.onPrimary,
      ),
      iconTheme: IconThemeData(
        color: colorScheme.onSurface,
        size: 20 * preset.icons.sizeScale,
      ),
      pageTransitionsTheme: _appPageTransitions,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: 56,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: colorScheme.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.35,
        ),
      ),
      cardTheme: CardThemeData(
        color: colorScheme.surface,
        margin: EdgeInsets.zero,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: cardEdge),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.transparent,
        disabledColor: Colors.transparent,
        selectedColor: colorScheme.onSurface.withValues(alpha: 0.06),
        secondarySelectedColor: Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: cardEdge),
        ),
        labelStyle: textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        side: BorderSide(color: cardEdge),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 24,
        shadowColor: Colors.black,
        iconColor: colorScheme.onSurface,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: colorScheme.onSurface,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: dialogEdge),
        ),
      ),
      // Monochrome switches (DESIGN.md: colour is for recognition only). Also
      // read by Switch.adaptive, so iOS doesn't fall back to system green.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colorScheme.surface
              : colorScheme.onSurface.withValues(alpha: 0.6),
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colorScheme.onSurface
              : colorScheme.onSurface.withValues(alpha: 0.12),
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colorScheme.onSurface
              : colorScheme.onSurface.withValues(alpha: 0.24),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cardEdge),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: colorScheme.onSurface),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colorScheme.surfaceContainerHigh,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurface,
        ),
        actionTextColor: colorScheme.primary,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: cardEdge),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.onSurface.withValues(alpha: 0.09),
        thickness: 1,
      ),
      dividerColor: colorScheme.onSurface.withValues(alpha: 0.09),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.surfaceContainerHighest,
        circularTrackColor: colorScheme.surfaceContainerHighest,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colorScheme.onSurface,
        shape: RoundedRectangleBorder(borderRadius: radius),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.transparent,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: borderRadius12,
          borderSide: BorderSide(color: colorScheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: borderRadius12,
          borderSide: BorderSide(color: colorScheme.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: borderRadius12,
          borderSide: BorderSide(color: colorScheme.primary, width: 1.2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: borderRadius12,
          borderSide: BorderSide(color: colorScheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: borderRadius12,
          borderSide: BorderSide(color: colorScheme.error, width: 1.2),
        ),
        labelStyle: textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurface.withValues(alpha: 0.6),
        ),
        hintStyle: textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurface.withValues(alpha: 0.38),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          minimumSize: const Size(48, 50),
          shape: RoundedRectangleBorder(borderRadius: borderRadius12),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ).copyWith(overlayColor: filledOverlay),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          side: BorderSide(color: cardEdge),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          minimumSize: const Size(48, 50),
          shape: RoundedRectangleBorder(borderRadius: borderRadius12),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ).copyWith(overlayColor: surfaceOverlay),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: colorScheme.onSurface.withValues(alpha: 0.7),
          backgroundColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ).copyWith(overlayColor: surfaceOverlay),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colorScheme.onSurface.withValues(alpha: 0.78),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: borderRadius12),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ).copyWith(overlayColor: surfaceOverlay),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      extensions: [tokens, mono],
    );
  }

  static AppThemeTokens _buildTokens(
    AppThemePreset preset,
    AppPaletteVariant palette,
    ColorScheme colorScheme,
  ) {
    final isDark = palette.brightness == Brightness.dark;
    return AppThemeTokens(
      presetId: preset.id,
      presetLabel: preset.label,
      presetDescription: preset.description,
      codeFontFamily: preset.typography.codeFontFamily,
      // Hero gradient: solid surface per monochrome spec — no decorative gradient.
      heroGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [colorScheme.surface, colorScheme.surface],
      ),
      mutedHigh: isDark ? 0.78 : 0.88,
      mutedMedium: isDark ? 0.52 : 0.62,
      mutedLow: isDark ? 0.48 : 0.58,
      borderOpacity: 1.0,
      strongBorderOpacity: 1.0,
      iconContainerRadius: preset.icons.containerRadius,
      iconContainerOpacity: preset.icons.containerOpacity,
      // Status tones — monochrome neutral grays + muted red danger.
      // Dark side uses brighter values; light side uses darker values to read
      // against the white canvas.
      success: isDark ? const Color(0xFF9A9A9A) : const Color(0xFF5A5A5A),
      successSurface:
          (isDark ? const Color(0xFF9A9A9A) : const Color(0xFF5A5A5A))
              .withValues(alpha: 0.10),
      warning: isDark ? const Color(0xFFCCCCCC) : const Color(0xFF444444),
      warningSurface:
          (isDark ? const Color(0xFFCCCCCC) : const Color(0xFF444444))
              .withValues(alpha: 0.10),
      // info: accent in monochrome (white in dark, black in light).
      info: colorScheme.primary,
      infoSurface: colorScheme.primary.withValues(alpha: 0.10),
      // danger: muted red — the one chromatic color, same on both modes.
      danger: colorScheme.error,
      dangerSurface: colorScheme.error.withValues(alpha: 0.10),
      // Glassmorphism disallowed per monochrome spec.
      glassBlurSigma: 0.0,
      glassBorderGradient: const LinearGradient(
        colors: [Colors.transparent, Colors.transparent],
      ),
      glassCardOpacity: 1.0,
      cardRadius: preset.icons.cardRadius,
    );
  }

  static MonoTokens _buildMonoTokens(
    AppPaletteVariant palette,
    ColorScheme colorScheme,
  ) {
    final isDark = palette.brightness == Brightness.dark;
    // Screen tone values, verbatim from design/figcraft/revamp_quiet.py
    // (DARK / LIGHT). Each mode carries its own set; only `ink` and `danger`
    // already match the palette one-to-one and come from the scheme.
    return MonoTokens(
      ink: colorScheme.onSurface,
      inkMuted: colorScheme.onSurfaceVariant,
      inkSubtle: isDark ? const Color(0xFF555555) : const Color(0xFFA8A8A8),
      edge: palette.outlineVariant,
      // Divider edge, mode-aware: white 3% dark / black 6% light.
      edgeSoft: isDark ? AppEdge.darkSoft : AppEdge.lightSoft,
      accent: colorScheme.primary,
      // accent-soft: 10% accent over canvas (white@10% on black, black@10% on white).
      accentSoft: colorScheme.primary.withValues(alpha: 0.10),
      danger: colorScheme.error,
      dangerSurface: colorScheme.error.withValues(alpha: 0.10),
      // Screen tone additions (revamp_quiet.DARK / LIGHT).
      canvas: isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      surface: isDark ? const Color(0xFF0A0A0A) : const Color(0xFFFAFAFA),
      raised: isDark ? const Color(0xFF151515) : const Color(0xFFF2F2F2),
      soft: isDark ? const Color(0xFF26262A) : const Color(0xFFEDEEF0),
      muted: isDark ? const Color(0xFF939393) : const Color(0xFF6C6C6C),
      subtle: isDark ? const Color(0xFF878787) : const Color(0xFF787878),
      faint: isDark ? const Color(0xFF5D5D5D) : const Color(0xFFA2A2A2),
      line: isDark ? const Color(0x1AFFFFFF) : const Color(0x170A0A0A),
      track: isDark ? const Color(0x1FFFFFFF) : const Color(0x140A0A0A),
      ok: isDark ? const Color(0xFF7FB79A) : const Color(0xFF3F8F69),
      sheet: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFFFFFFF),
      scrim: isDark ? const Color(0xB8000000) : const Color(0x470A0A0A),
      tab: isDark ? const Color(0xE60F0F0F) : const Color(0xEBFFFFFF),
      tabActive: isDark ? const Color(0x17FFFFFF) : const Color(0x0D0A0A0A),
      floatShadow: [
        BoxShadow(
          color: isDark ? const Color(0x99000000) : const Color(0x1F0A0A0A),
          offset: const Offset(0, 16),
          blurRadius: 40,
          spreadRadius: -12,
        ),
      ],
    );
  }
}

extension AppThemeContextX on BuildContext {
  ThemeData get appThemeData => Theme.of(this);

  AppThemeTokens get appTheme =>
      Theme.of(this).extension<AppThemeTokens>() ??
      const AppThemeTokens(
        presetId: AppThemePresetId.syncterMono,
        presetLabel: 'Syncter Mono',
        presetDescription: 'Default appearance tokens.',
        codeFontFamily: 'JetBrains Mono',
        heroGradient: LinearGradient(
          colors: [Color(0xFF000000), Color(0xFF000000)],
        ),
        mutedHigh: 0.78,
        mutedMedium: 0.52,
        mutedLow: 0.48,
        borderOpacity: 1.0,
        strongBorderOpacity: 1.0,
        iconContainerRadius: 10,
        iconContainerOpacity: 0.10,
        success: Color(0xFF9A9A9A),
        successSurface: Color(0x1A9A9A9A),
        warning: Color(0xFFCCCCCC),
        warningSurface: Color(0x1ACCCCCC),
        info: Color(0xFFFFFFFF),
        infoSurface: Color(0x1AFFFFFF),
        danger: Color(0xFFC55454),
        dangerSurface: Color(0x1AC55454),
        cardRadius: 12,
      );

  MonoTokens get mono {
    final tokens = Theme.of(this).extension<MonoTokens>();
    if (tokens != null) return tokens;
    // No extension (plain Material theme): fall back to the Screen tone set for
    // the ambient brightness so light apps do not get dark ink.
    return Theme.of(this).brightness == Brightness.light
        ? _monoLightFallback
        : _monoDarkFallback;
  }

  static const _monoDarkFallback = MonoTokens(
    ink: Color(0xFFF5F5F5),
    inkMuted: Color(0xFF9A9A9A),
    inkSubtle: Color(0xFF555555),
    edge: AppEdge.dark,
    edgeSoft: AppEdge.darkSoft,
    accent: Color(0xFFFFFFFF),
    accentSoft: Color(0x1AFFFFFF),
    danger: Color(0xFFC55454),
    dangerSurface: Color(0x1AC55454),
  );

  static const _monoLightFallback = MonoTokens(
    ink: Color(0xFF0A0A0A),
    inkMuted: Color(0xFF5A5A5A),
    inkSubtle: Color(0xFFA8A8A8),
    edge: AppEdge.light,
    edgeSoft: AppEdge.lightSoft,
    accent: Color(0xFF0A0A0A),
    accentSoft: Color(0x1A0A0A0A),
    danger: Color(0xFFB94545),
    dangerSurface: Color(0x1AB94545),
    canvas: Color(0xFFFFFFFF),
    surface: Color(0xFFFAFAFA),
    raised: Color(0xFFF2F2F2),
    soft: Color(0xFFEDEEF0),
    muted: Color(0xFF6C6C6C),
    subtle: Color(0xFF787878),
    faint: Color(0xFFA2A2A2),
    line: Color(0x170A0A0A),
    track: Color(0x140A0A0A),
    ok: Color(0xFF3F8F69),
    sheet: Color(0xFFFFFFFF),
    scrim: Color(0x470A0A0A),
    tab: Color(0xEBFFFFFF),
    tabActive: Color(0x0D0A0A0A),
    floatShadow: [
      BoxShadow(
        color: Color(0x1F0A0A0A),
        offset: Offset(0, 16),
        blurRadius: 40,
        spreadRadius: -12,
      ),
    ],
  );

  TextStyle? codeTextStyle(
    TextStyle? base, {
    Color? color,
    FontWeight? fontWeight,
  }) {
    return base?.copyWith(
      fontFamily: appTheme.codeFontFamily,
      color: color,
      fontWeight: fontWeight,
      letterSpacing: 0.12,
      height: 1.15,
    );
  }
}

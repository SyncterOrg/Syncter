import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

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

    TextStyle? body(TextStyle? style, FontWeight weight, double spacing) {
      if (style == null) return null;
      return style.copyWith(
        fontFamily: bodyFontFamily,
        fontWeight: weight,
        letterSpacing: spacing,
        height: 1.18,
      );
    }

    final dW = brandingUppercaseTracking ? FontWeight.w500 : FontWeight.w700;

    // Dark mode compensation: light type on dark reads thinner and brighter.
    // Bump body weight and add a touch of letter-spacing.
    final isDark = brightness == Brightness.dark;
    final bodyWeight = isDark ? FontWeight.w600 : FontWeight.w500;
    final bodySpacing = isDark ? 0.02 : -0.1;

    // Inter at display sizes — clean geometric sans for headings.
    // Tracked tight: -0.5 to -1.0 px per monochrome spec.
    TextStyle? display(TextStyle? style, FontWeight weight, double spacing) {
      if (style == null) return null;
      return style.copyWith(
        fontFamily: displayFontFamily,
        fontWeight: weight,
        letterSpacing: spacing,
        height: 1.08,
      );
    }

    return base.copyWith(
      displayLarge: display(
        base.displayLarge,
        dW,
        brandingUppercaseTracking ? 2.4 : -1.0,
      ),
      displayMedium: display(
        base.displayMedium,
        dW,
        brandingUppercaseTracking ? 2.0 : -0.85,
      ),
      displaySmall: display(
        base.displaySmall,
        dW,
        brandingUppercaseTracking ? 1.6 : -0.7,
      ),
      headlineLarge: display(
        base.headlineLarge,
        dW,
        brandingUppercaseTracking ? 1.4 : -0.65,
      ),
      headlineMedium: display(
        base.headlineMedium,
        dW,
        brandingUppercaseTracking ? 1.2 : -0.55,
      ),
      headlineSmall: display(
        base.headlineSmall,
        dW,
        brandingUppercaseTracking ? 1.0 : -0.5,
      ),
      // Title sizes — Inter for all heading/title hierarchy.
      // Body sizes stay Inter for readability at small sizes.
      titleLarge: display(base.titleLarge, FontWeight.w700, -0.3),
      titleMedium: display(base.titleMedium, FontWeight.w700, -0.2),
      titleSmall: display(base.titleSmall, FontWeight.w700, 0.0),
      bodyLarge: body(base.bodyLarge, bodyWeight, bodySpacing),
      bodyMedium: body(base.bodyMedium, bodyWeight, bodySpacing),
      bodySmall: body(base.bodySmall, bodyWeight, bodySpacing),
      labelLarge: body(base.labelLarge, FontWeight.w700, 0.1),
      labelMedium: body(base.labelMedium, FontWeight.w700, 0.12),
      labelSmall: body(base.labelSmall, FontWeight.w700, 0.16),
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
      outline: isDark
          ? Color.lerp(outlineVariant, Colors.white, 0.15)!
          : Color.lerp(outlineVariant, Colors.black, 0.30)!,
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
/// Opaque base colors — callers apply `.withValues(alpha: ...)` for variants.
/// Alpha-baked convenience variants (edgeSoft, accentSoft, dangerSurface) are
/// pre-multiplied for direct use at their most common opacity.
@immutable
class MonoTokens extends ThemeExtension<MonoTokens> {
  /// Primary text color — pure white ink (#F5F5F5).
  final Color ink;

  /// Muted secondary text (#9A9A9A).
  final Color inkMuted;

  /// Subtle / disabled text (#555555).
  final Color inkSubtle;

  /// Hairline border base (#1F1F1F). Apply alpha 0.08–0.03.
  final Color edge;

  /// Ultra-soft border variant (white at ~3% alpha — rgba(255,255,255,0.03)).
  final Color edgeSoft;

  /// Emphatic accent — pure white (#FFFFFF).
  final Color accent;

  /// Accent at soft alpha (white at ~10% alpha).
  final Color accentSoft;

  /// Destructive / error foreground (#B94545).
  final Color danger;

  /// Destructive surface fill (danger at ~10% alpha).
  final Color dangerSurface;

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
  final double borderOpacity;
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
        // Hairline border base — opaque (dark on light); components apply 0.08 alpha.
        outlineVariant: const Color(0xFF1A1A1A),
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
        // Hairline border base — opaque; components apply 0.08 alpha.
        outlineVariant: const Color(0xFF1F1F1F),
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
    final isDark = brightness == Brightness.dark;
    final decorativeEdge = colorScheme.onSurface.withValues(
      alpha: isDark ? 0.12 : 0.16,
    );
    final controlEdge = colorScheme.onSurface.withValues(
      alpha: isDark ? 0.38 : 0.46,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      // Canvas locks to palette surface per mode:
      // dark = #000, light = #FFF. Mono spec forbids tinted scaffolds.
      scaffoldBackgroundColor: colorScheme.surface,
      canvasColor: colorScheme.surface,
      focusColor: colorScheme.primary.withValues(alpha: 0.25),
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
        size: 22 * preset.icons.sizeScale,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: colorScheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
      ),
      cardTheme: CardThemeData(
        color: colorScheme.surface,
        margin: EdgeInsets.zero,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          side: BorderSide(color: decorativeEdge),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colorScheme.surfaceContainerHigh,
        disabledColor: colorScheme.surfaceContainerHigh,
        selectedColor: colorScheme.primary.withValues(alpha: 0.15),
        secondarySelectedColor: colorScheme.secondary.withValues(alpha: 0.18),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            (preset.icons.containerRadius - 4).clamp(6.0, 20.0),
          ),
          side: BorderSide.none,
        ),
        labelStyle: textTheme.labelSmall?.copyWith(
          color: colorScheme.onSurface,
        ),
        side: BorderSide.none,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 24,
        shadowColor: Colors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius + 4),
          side: BorderSide(color: decorativeEdge),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colorScheme.surfaceContainerHighest,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurface,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
        ),
      ),
      dividerTheme: DividerThemeData(color: decorativeEdge, thickness: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.surfaceContainerHighest,
        circularTrackColor: colorScheme.surfaceContainerHighest,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colorScheme.onSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          borderSide: BorderSide(color: controlEdge),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          borderSide: BorderSide(color: controlEdge),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          borderSide: BorderSide(color: colorScheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          borderSide: BorderSide(color: colorScheme.error, width: 1.4),
        ),
        labelStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurface.withValues(alpha: tokens.mutedMedium),
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurface.withValues(alpha: tokens.mutedLow),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.primary,
          side: BorderSide(color: controlEdge),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: colorScheme.onSurface,
          backgroundColor: colorScheme.surfaceContainerHigh,
          hoverColor: colorScheme.primary.withValues(alpha: 0.08),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(preset.icons.containerRadius),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          textStyle: textTheme.labelLarge,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
        ),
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
    return MonoTokens(
      ink: colorScheme.onSurface,
      inkMuted: colorScheme.onSurfaceVariant,
      inkSubtle: isDark ? const Color(0xFF555555) : const Color(0xFFA8A8A8),
      edge: palette.outlineVariant,
      // edge-soft: white at 3% on dark, black at 6% on light (low-alpha opposite).
      edgeSoft: isDark ? const Color(0x08FFFFFF) : const Color(0x0F000000),
      accent: colorScheme.primary,
      // accent-soft: 10% accent over canvas (white@10% on black, black@10% on white).
      accentSoft: colorScheme.primary.withValues(alpha: 0.10),
      danger: colorScheme.error,
      dangerSurface: colorScheme.error.withValues(alpha: 0.10),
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

  MonoTokens get mono =>
      Theme.of(this).extension<MonoTokens>() ??
      const MonoTokens(
        ink: Color(0xFFF5F5F5),
        inkMuted: Color(0xFF9A9A9A),
        inkSubtle: Color(0xFF555555),
        edge: Color(0xFF1F1F1F),
        edgeSoft: Color(0x08FFFFFF),
        accent: Color(0xFFFFFFFF),
        accentSoft: Color(0x1AFFFFFF),
        danger: Color(0xFFC55454),
        dangerSurface: Color(0x1AC55454),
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

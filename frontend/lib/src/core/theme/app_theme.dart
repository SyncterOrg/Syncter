import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

enum AppThemePresetId { syncterMidnight }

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
      return GoogleFonts.getFont(
        bodyFontFamily,
        textStyle: style.copyWith(
          fontWeight: weight,
          letterSpacing: spacing,
          height: 1.18,
        ),
      );
    }

    final dW = brandingUppercaseTracking ? FontWeight.w500 : FontWeight.w700;

    // Dark mode compensation: light type on dark reads thinner and brighter.
    // Bump body weight and add a touch of letter-spacing.
    final isDark = brightness == Brightness.dark;
    final bodyWeight = isDark ? FontWeight.w600 : FontWeight.w500;
    final bodySpacing = isDark ? 0.02 : -0.1;

    // Syne at display sizes — a geometric technical sans for headings.
    // Tracked tighter because Syne's default spacing is generous.
    TextStyle? display(TextStyle? style, FontWeight weight, double spacing) {
      if (style == null) return null;
      return GoogleFonts.getFont(
        displayFontFamily,
        textStyle: style.copyWith(
          fontWeight: weight,
          letterSpacing: spacing,
          height: 1.08,
        ),
      );
    }

    return base.copyWith(
      displayLarge: display(
        base.displayLarge,
        dW,
        brandingUppercaseTracking ? 2.4 : -1.8,
      ),
      displayMedium: display(
        base.displayMedium,
        dW,
        brandingUppercaseTracking ? 2.0 : -1.4,
      ),
      displaySmall: display(
        base.displaySmall,
        dW,
        brandingUppercaseTracking ? 1.6 : -1.0,
      ),
      headlineLarge: display(
        base.headlineLarge,
        dW,
        brandingUppercaseTracking ? 1.4 : -1.1,
      ),
      headlineMedium: display(
        base.headlineMedium,
        dW,
        brandingUppercaseTracking ? 1.2 : -0.8,
      ),
      headlineSmall: display(
        base.headlineSmall,
        dW,
        brandingUppercaseTracking ? 1.0 : -0.5,
      ),
      titleLarge: body(base.titleLarge, FontWeight.w700, -0.4),
      titleMedium: body(base.titleMedium, FontWeight.w700, -0.2),
      titleSmall: body(base.titleSmall, FontWeight.w700, -0.1),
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

    // Common high-contrast text colors (near black/white).
    const onSurfaceDark = Color(0xFFE8EDF2);
    const onSurfaceLight = Color(0xFF0B0F14);
    const onSurfaceVariantDark = Color(0xFF9AA4B2);
    const onSurfaceVariantLight = Color(0xFF4A5568);

    final onSurfaceValue = isDark ? onSurfaceDark : onSurfaceLight;
    final onSurfaceVariantValue = isDark
        ? onSurfaceVariantDark
        : onSurfaceVariantLight;

    // Container backgrounds: subtle tint of the surface, NOT saturated.
    Color container(Color accent) =>
        Color.lerp(surface, accent, isDark ? 0.18 : 0.10)!;

    Color onContainer(Color accent) =>
        Color.lerp(accent, surface, isDark ? 0.35 : 0.20)!;

    // Start from a pure desaturated seed to avoid fromSeed adding saturation.
    final base = ColorScheme.fromSeed(
      seedColor: isDark ? const Color(0xFF546E7A) : const Color(0xFF455A64),
      brightness: brightness,
    );

    return base.copyWith(
      primary: primary,
      onPrimary: isDark ? const Color(0xFF0B0F14) : const Color(0xFFFFFFFF),
      primaryContainer: container(primary),
      onPrimaryContainer: onContainer(primary),
      secondary: secondary,
      onSecondary: isDark ? const Color(0xFF0B0F14) : const Color(0xFFFFFFFF),
      secondaryContainer: container(secondary),
      onSecondaryContainer: onContainer(secondary),
      tertiary: tertiary,
      onTertiary: isDark ? const Color(0xFF0B0F14) : const Color(0xFFFFFFFF),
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
      surfaceDim: isDark ? surface : Color.lerp(surface, Colors.black, 0.12)!,
      surfaceBright: isDark
          ? Color.lerp(surface, Colors.white, 0.08)!
          : surface,
      outlineVariant: outlineVariant,
      outline: isDark
          ? Color.lerp(outlineVariant, Colors.white, 0.25)!
          : Color.lerp(outlineVariant, Colors.black, 0.30)!,
      error: error,
      onError: const Color(0xFFFFFFFF),
      errorContainer: isDark
          ? Color.lerp(error, Colors.black, 0.60)!
          : Color.lerp(error, Colors.white, 0.40)!,
      onErrorContainer: onSurfaceValue,
      shadow: Colors.black,
      surfaceTint: primary,
    );
  }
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
      id: AppThemePresetId.syncterMidnight,
      label: 'Syncter Midnight',
      description:
          'Near-black canvas with white-outline pill buttons and a deep-saturated '
          'accent palette. Syne for display, Inter for body, JetBrains Mono for code. '
          'See DESIGN.md for the full token reference.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Syne',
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
      light: AppPaletteVariant(
        brightness: Brightness.light,
        // Primary stays close to ink — the brand reads as monochrome on either canvas.
        primary: const Color(0xFF1A1A1A),
        // Secondary = cool slate supporting the monochrome base.
        secondary: const Color(0xFF475569),
        // Tertiary = sky/dawn — replaces the old "infra sky" but reads deeper.
        tertiary: const Color(0xFF1E40AF),
        // Warm off-white "engineering paper" surface — explicitly NOT pure white.
        // This is the "darker shades for light mode" choice: warmer, ink-tinted,
        // never washed-out.
        surface: const Color(0xFFEDEAE3),
        surfaceContainerLow: const Color(0xFFF6F4EF),
        surfaceContainer: const Color(0xFFE4E0D8),
        surfaceContainerHigh: const Color(0xFFDAD5CB),
        surfaceContainerHighest: const Color(0xFFCFC9BD),
        // Hairline = darker than containers so it still reads on the warm surface.
        outlineVariant: const Color(0xFF8A8478),
        // Deep red — saturated, not pastel.
        error: const Color(0xFF991B1B),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        // Pure white as the "primary" — the brand's signature surface flip.
        primary: const Color(0xFFFFFFFF),
        secondary: const Color(0xFFB8BCC2),
        tertiary: const Color(0xFF7DD3FC),
        // Near-black canvas with a hint of cool tint — the xAI #0a0a0a reference.
        surface: const Color(0xFF0A0A0A),
        surfaceContainerLow: const Color(0xFF131316),
        surfaceContainer: const Color(0xFF1A1C20),
        surfaceContainerHigh: const Color(0xFF23262B),
        surfaceContainerHighest: const Color(0xFF2D3138),
        outlineVariant: const Color(0xFF212327),
        error: const Color(0xFFF87171),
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

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surface,
      canvasColor: colorScheme.surface,
      focusColor: colorScheme.primary.withValues(alpha: 0.25),
      splashFactory: InkRipple.splashFactory,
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
        color: colorScheme.surfaceContainerLow,
        margin: EdgeInsets.zero,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colorScheme.surfaceContainer,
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
        backgroundColor: colorScheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius + 4),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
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
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant.withValues(alpha: 0.45),
        thickness: 1,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.surfaceContainerHighest,
        circularTrackColor: colorScheme.surfaceContainerHighest,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colorScheme.primary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          borderSide: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          borderSide: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.55),
          ),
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
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.75),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(preset.icons.cardRadius),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          backgroundColor: colorScheme.surfaceContainerLow,
          hoverColor: colorScheme.primary.withValues(alpha: 0.08),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(preset.icons.containerRadius),
          ),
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
      extensions: [tokens],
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
      // Hero gradient: a subtle vertical wash from primary-tinted surface to pure
      // surface. Replaces the old 3-color "diagonal" gradient with something that
      // reads as engineered restraint on either canvas.
      heroGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          colorScheme.primary.withValues(alpha: isDark ? 0.06 : 0.04),
          colorScheme.surface,
        ],
      ),
      mutedHigh: isDark ? 0.92 : 0.88,
      mutedMedium: isDark ? 0.72 : 0.66,
      mutedLow: isDark ? 0.46 : 0.42,
      borderOpacity: isDark ? 0.42 : 0.38,
      strongBorderOpacity: isDark ? 0.62 : 0.56,
      iconContainerRadius: preset.icons.containerRadius,
      iconContainerOpacity: preset.icons.containerOpacity,
      success: const Color(0xFF3ED38C),
      successSurface: const Color(
        0xFF3ED38C,
      ).withValues(alpha: isDark ? 0.18 : 0.12),
      warning: const Color(0xFFFFB454),
      warningSurface: const Color(
        0xFFFFB454,
      ).withValues(alpha: isDark ? 0.18 : 0.12),
      info: const Color(0xFF65C7FF),
      infoSurface: const Color(
        0xFF65C7FF,
      ).withValues(alpha: isDark ? 0.18 : 0.12),
      danger: colorScheme.error,
      dangerSurface: colorScheme.error.withValues(alpha: isDark ? 0.18 : 0.12),
      // Glassmorphism enabled by default — the xAI "engineered-cosmic" vibe carries
      // over even to a desktop app context. Disabling it would lose the surface
      // tension that makes the canvas feel inhabited.
      glassBlurSigma: 14.0,
      glassBorderGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          colorScheme.primary.withValues(alpha: isDark ? 0.30 : 0.22),
          colorScheme.primary.withValues(alpha: isDark ? 0.10 : 0.07),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ),
      glassCardOpacity: isDark ? 0.82 : 0.90,
      cardRadius: preset.icons.cardRadius,
    );
  }
}

extension AppThemeContextX on BuildContext {
  ThemeData get appThemeData => Theme.of(this);

  AppThemeTokens get appTheme =>
      Theme.of(this).extension<AppThemeTokens>() ??
      const AppThemeTokens(
        presetId: AppThemePresetId.syncterMidnight,
        presetLabel: 'Syncter Midnight',
        presetDescription: 'Default appearance tokens.',
        codeFontFamily: 'JetBrains Mono',
        heroGradient: LinearGradient(
          colors: [Color(0x33000000), Color(0x11000000)],
        ),
        mutedHigh: 0.82,
        mutedMedium: 0.62,
        mutedLow: 0.38,
        borderOpacity: 0.35,
        strongBorderOpacity: 0.5,
        iconContainerRadius: 18,
        iconContainerOpacity: 0.16,
        success: Color(0xFF3ED38C),
        successSurface: Color(0x1F3ED38C),
        warning: Color(0xFFFFB454),
        warningSurface: Color(0x1FFFB454),
        info: Color(0xFF65C7FF),
        infoSurface: Color(0x1F65C7FF),
        danger: Color(0xFFFF8B84),
        dangerSurface: Color(0x1FFF8B84),
        cardRadius: 12,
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

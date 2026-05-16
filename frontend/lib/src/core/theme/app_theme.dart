import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

enum AppThemePresetId {
  obsidianGraphite,
  carbonBlue,
  noirEmerald,
  slateCopper,
  onyxCyan,
  eclipseRose,
  infraMonochrome,
}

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

    TextStyle? display(TextStyle? style, FontWeight weight, double spacing) {
      if (style == null) return null;
      return GoogleFonts.getFont(
        displayFontFamily,
        textStyle: style.copyWith(
          fontWeight: weight,
          letterSpacing: spacing,
          height: 1.05,
        ),
      );
    }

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
      titleLarge: display(
        base.titleLarge,
        dW,
        brandingUppercaseTracking ? 0.9 : -0.4,
      ),
      titleMedium: body(base.titleMedium, FontWeight.w700, -0.2),
      titleSmall: body(base.titleSmall, FontWeight.w700, -0.1),
      bodyLarge: body(base.bodyLarge, FontWeight.w500, -0.1),
      bodyMedium: body(base.bodyMedium, FontWeight.w500, -0.05),
      bodySmall: body(base.bodySmall, FontWeight.w500, 0.0),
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
      id: AppThemePresetId.obsidianGraphite,
      label: 'Obsidian Graphite',
      description: 'Minimal black glass with steel-blue highlights.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Manrope',
        bodyFontFamily: 'Plus Jakarta Sans',
        codeFontFamily: 'JetBrains Mono',
      ),
      icons: const AppIconProfile(
        sizeScale: 1.0,
        containerRadius: 18,
        containerOpacity: 0.22,
        emphasisOpacity: 0.30,
        cardRadius: 22,
      ),
      light: AppPaletteVariant(
        brightness: Brightness.light,
        primary: const Color(0xFF1F4ACB),
        secondary: const Color(0xFF0F766E),
        tertiary: const Color(0xFFC46E24),
        surface: const Color(0xFFF4F6F8),
        surfaceContainerLow: const Color(0xFFFFFFFF),
        surfaceContainer: const Color(0xFFF0F3F6),
        surfaceContainerHigh: const Color(0xFFE7ECF1),
        surfaceContainerHighest: const Color(0xFFDCE4EC),
        outlineVariant: const Color(0xFFBCC8D5),
        error: const Color(0xFFB3261E),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        primary: const Color(0xFF8AB4FF),
        secondary: const Color(0xFF68D6C2),
        tertiary: const Color(0xFFFFB66E),
        surface: const Color(0xFF030405),
        surfaceContainerLow: const Color(0xFF0B0E12),
        surfaceContainer: const Color(0xFF101418),
        surfaceContainerHigh: const Color(0xFF181E24),
        surfaceContainerHighest: const Color(0xFF212A32),
        outlineVariant: const Color(0xFF2A3542),
        error: const Color(0xFFFF6B6B),
      ),
    ),
    AppThemePreset(
      id: AppThemePresetId.carbonBlue,
      label: 'Carbon Blue',
      description: 'Cold graphite surfaces with electric blue emphasis.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Sora',
        bodyFontFamily: 'Inter',
        codeFontFamily: 'JetBrains Mono',
      ),
      icons: const AppIconProfile(
        sizeScale: 1.02,
        containerRadius: 16,
        containerOpacity: 0.24,
        emphasisOpacity: 0.32,
        cardRadius: 20,
      ),
      light: AppPaletteVariant(
        brightness: Brightness.light,
        primary: const Color(0xFF0057FF),
        secondary: const Color(0xFF2F6CB3),
        tertiary: const Color(0xFF3A95C9),
        surface: const Color(0xFFF5F7FB),
        surfaceContainerLow: const Color(0xFFFFFFFF),
        surfaceContainer: const Color(0xFFEEF2F8),
        surfaceContainerHigh: const Color(0xFFE4EAF3),
        surfaceContainerHighest: const Color(0xFFD7E0EC),
        outlineVariant: const Color(0xFFB8C5D7),
        error: const Color(0xFFBA1A1A),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        primary: const Color(0xFF77A4FF),
        secondary: const Color(0xFF5B87D6),
        tertiary: const Color(0xFF64D5FF),
        surface: const Color(0xFF030509),
        surfaceContainerLow: const Color(0xFF0B0F1A),
        surfaceContainer: const Color(0xFF101523),
        surfaceContainerHigh: const Color(0xFF181E2E),
        surfaceContainerHighest: const Color(0xFF212A3E),
        outlineVariant: const Color(0xFF2A354F),
        error: const Color(0xFFFF6B6B),
      ),
    ),
    AppThemePreset(
      id: AppThemePresetId.noirEmerald,
      label: 'Noir Emerald',
      description: 'Black stone with restrained emerald signal colors.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Outfit',
        bodyFontFamily: 'DM Sans',
        codeFontFamily: 'IBM Plex Mono',
      ),
      icons: const AppIconProfile(
        sizeScale: 1.0,
        containerRadius: 20,
        containerOpacity: 0.22,
        emphasisOpacity: 0.28,
        cardRadius: 24,
      ),
      light: AppPaletteVariant(
        brightness: Brightness.light,
        primary: const Color(0xFF0F8F6B),
        secondary: const Color(0xFF0A6B70),
        tertiary: const Color(0xFF4B7E2B),
        surface: const Color(0xFFF6F8F6),
        surfaceContainerLow: const Color(0xFFFFFFFF),
        surfaceContainer: const Color(0xFFEEF4F0),
        surfaceContainerHigh: const Color(0xFFE4ECE7),
        surfaceContainerHighest: const Color(0xFFD9E4DC),
        outlineVariant: const Color(0xFFB8C9C0),
        error: const Color(0xFFBA1A1A),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        primary: const Color(0xFF4EE0B4),
        secondary: const Color(0xFF57C8C1),
        tertiary: const Color(0xFF9BD76A),
        surface: const Color(0xFF030504),
        surfaceContainerLow: const Color(0xFF0A100E),
        surfaceContainer: const Color(0xFF0F1614),
        surfaceContainerHigh: const Color(0xFF16201C),
        surfaceContainerHighest: const Color(0xFF1E2B26),
        outlineVariant: const Color(0xFF283833),
        error: const Color(0xFFFF6B6B),
      ),
    ),
    AppThemePreset(
      id: AppThemePresetId.slateCopper,
      label: 'Slate Copper',
      description: 'Matte charcoal with warm copper edges and accents.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Space Grotesk',
        bodyFontFamily: 'Manrope',
        codeFontFamily: 'Fira Code',
      ),
      icons: const AppIconProfile(
        sizeScale: 0.98,
        containerRadius: 14,
        containerOpacity: 0.22,
        emphasisOpacity: 0.30,
        cardRadius: 18,
      ),
      light: AppPaletteVariant(
        brightness: Brightness.light,
        primary: const Color(0xFF9C572A),
        secondary: const Color(0xFF7C4B39),
        tertiary: const Color(0xFFB88432),
        surface: const Color(0xFFF7F4F1),
        surfaceContainerLow: const Color(0xFFFFFFFF),
        surfaceContainer: const Color(0xFFF1EBE5),
        surfaceContainerHigh: const Color(0xFFE7DDD5),
        surfaceContainerHighest: const Color(0xFFDACCBF),
        outlineVariant: const Color(0xFFC8B7AA),
        error: const Color(0xFFBA1A1A),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        primary: const Color(0xFFFFB680),
        secondary: const Color(0xFFD69E84),
        tertiary: const Color(0xFFF3CB75),
        surface: const Color(0xFF050302),
        surfaceContainerLow: const Color(0xFF0D0906),
        surfaceContainer: const Color(0xFF120E0A),
        surfaceContainerHigh: const Color(0xFF1A1510),
        surfaceContainerHighest: const Color(0xFF241D17),
        outlineVariant: const Color(0xFF342923),
        error: const Color(0xFFFF6B6B),
      ),
    ),
    AppThemePreset(
      id: AppThemePresetId.onyxCyan,
      label: 'Onyx Cyan',
      description: 'Deep onyx with bright cyan technical accents.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Urbanist',
        bodyFontFamily: 'Plus Jakarta Sans',
        codeFontFamily: 'JetBrains Mono',
      ),
      icons: const AppIconProfile(
        sizeScale: 1.04,
        containerRadius: 18,
        containerOpacity: 0.24,
        emphasisOpacity: 0.34,
        cardRadius: 22,
      ),
      light: AppPaletteVariant(
        brightness: Brightness.light,
        primary: const Color(0xFF007A86),
        secondary: const Color(0xFF226A88),
        tertiary: const Color(0xFF00A5C4),
        surface: const Color(0xFFF3F8FA),
        surfaceContainerLow: const Color(0xFFFFFFFF),
        surfaceContainer: const Color(0xFFECF3F7),
        surfaceContainerHigh: const Color(0xFFE2EDF2),
        surfaceContainerHighest: const Color(0xFFD6E5EB),
        outlineVariant: const Color(0xFFB5C8D0),
        error: const Color(0xFFBA1A1A),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        primary: const Color(0xFF52D8E6),
        secondary: const Color(0xFF5AAED7),
        tertiary: const Color(0xFF86F4FF),
        surface: const Color(0xFF020506),
        surfaceContainerLow: const Color(0xFF080F11),
        surfaceContainer: const Color(0xFF0D1618),
        surfaceContainerHigh: const Color(0xFF141F23),
        surfaceContainerHighest: const Color(0xFF1C2A2F),
        outlineVariant: const Color(0xFF25373D),
        error: const Color(0xFFFF6B6B),
      ),
    ),
    AppThemePreset(
      id: AppThemePresetId.eclipseRose,
      label: 'Eclipse Rose',
      description: 'Dark lunar surfaces with restrained rose and plum accents.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Playfair Display',
        bodyFontFamily: 'Inter',
        codeFontFamily: 'Space Mono',
      ),
      icons: const AppIconProfile(
        sizeScale: 0.96,
        containerRadius: 22,
        containerOpacity: 0.20,
        emphasisOpacity: 0.28,
        cardRadius: 26,
      ),
      light: AppPaletteVariant(
        brightness: Brightness.light,
        primary: const Color(0xFFA14673),
        secondary: const Color(0xFF7B4A8B),
        tertiary: const Color(0xFFCB5F7E),
        surface: const Color(0xFFF9F4F7),
        surfaceContainerLow: const Color(0xFFFFFFFF),
        surfaceContainer: const Color(0xFFF4EBF1),
        surfaceContainerHigh: const Color(0xFFEBDDE6),
        surfaceContainerHighest: const Color(0xFFE0CEDA),
        outlineVariant: const Color(0xFFD1B8C8),
        error: const Color(0xFFBA1A1A),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        primary: const Color(0xFFFF9BC1),
        secondary: const Color(0xFFC38BFF),
        tertiary: const Color(0xFFFF7FAD),
        surface: const Color(0xFF050306),
        surfaceContainerLow: const Color(0xFF0C0912),
        surfaceContainer: const Color(0xFF120E18),
        surfaceContainerHigh: const Color(0xFF191423),
        surfaceContainerHighest: const Color(0xFF221B2E),
        outlineVariant: const Color(0xFF322840),
        error: const Color(0xFFFF6B6B),
      ),
    ),
    AppThemePreset(
      id: AppThemePresetId.infraMonochrome,
      label: 'Infra Monochrome',
      description:
          'Dark monochrome infrastructure aesthetic with sky-blue accent.',
      typography: const AppTypographyProfile(
        displayFontFamily: 'Orbitron',
        bodyFontFamily: 'Inter',
        codeFontFamily: 'JetBrains Mono',
        brandingUppercaseTracking: true,
      ),
      icons: const AppIconProfile(
        sizeScale: 1.0,
        containerRadius: 10,
        containerOpacity: 0.14,
        emphasisOpacity: 0.22,
        cardRadius: 12,
      ),
      light: AppPaletteVariant(
        brightness: Brightness.light,
        primary: const Color(0xFF0369A1),
        secondary: const Color(0xFF64748B),
        tertiary: const Color(0xFF0EA5E9),
        surface: const Color(0xFFF1F5F9),
        surfaceContainerLow: const Color(0xFFFFFFFF),
        surfaceContainer: const Color(0xFFE8EDF2),
        surfaceContainerHigh: const Color(0xFFDDE3EA),
        surfaceContainerHighest: const Color(0xFFCDD5DF),
        outlineVariant: const Color(0xFF9AA4B2),
        error: const Color(0xFFB91C1C),
      ),
      dark: AppPaletteVariant(
        brightness: Brightness.dark,
        primary: const Color(0xFF7DD3FC),
        secondary: const Color(0xFF9AA4B2),
        tertiary: const Color(0xFFBAE6FD),
        surface: const Color(0xFF030509),
        surfaceContainerLow: const Color(0xFF0A0D14),
        surfaceContainer: const Color(0xFF0E121A),
        surfaceContainerHigh: const Color(0xFF151A24),
        surfaceContainerHighest: const Color(0xFF1D2430),
        outlineVariant: const Color(0xFF1E2738),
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
    final isInfra = preset.id == AppThemePresetId.infraMonochrome;
    return AppThemeTokens(
      presetId: preset.id,
      presetLabel: preset.label,
      presetDescription: preset.description,
      codeFontFamily: preset.typography.codeFontFamily,
      heroGradient: isInfra
          ? LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                colorScheme.primary.withValues(alpha: isDark ? 0.14 : 0.10),
                colorScheme.surface,
              ],
            )
          : LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colorScheme.primary.withValues(alpha: isDark ? 0.34 : 0.18),
                colorScheme.secondary.withValues(alpha: isDark ? 0.16 : 0.10),
                colorScheme.tertiary.withValues(alpha: isDark ? 0.28 : 0.12),
              ],
            ),
      mutedHigh: isDark ? 0.92 : 0.85,
      mutedMedium: isDark ? 0.76 : 0.68,
      mutedLow: isDark ? 0.52 : 0.46,
      borderOpacity: isDark ? 0.42 : 0.35,
      strongBorderOpacity: isDark ? 0.62 : 0.52,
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
      glassBlurSigma: isInfra ? 14.0 : 0.0,
      glassBorderGradient: isInfra
          ? LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colorScheme.primary.withValues(alpha: isDark ? 0.30 : 0.22),
                colorScheme.primary.withValues(alpha: isDark ? 0.10 : 0.07),
                Colors.transparent,
              ],
              stops: const [0.0, 0.45, 1.0],
            )
          : const LinearGradient(
              colors: [Colors.transparent, Colors.transparent],
            ),
      glassCardOpacity: isInfra ? (isDark ? 0.82 : 0.90) : 1.0,
      cardRadius: preset.icons.cardRadius,
    );
  }
}

extension AppThemeContextX on BuildContext {
  ThemeData get appThemeData => Theme.of(this);

  AppThemeTokens get appTheme =>
      Theme.of(this).extension<AppThemeTokens>() ??
      const AppThemeTokens(
        presetId: AppThemePresetId.infraMonochrome,
        presetLabel: 'Infra Monochrome',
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

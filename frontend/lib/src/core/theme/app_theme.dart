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
}

enum AppStatusTone { accent, success, warning, info, danger }

@immutable
class AppTypographyProfile {
  final String displayFontFamily;
  final String bodyFontFamily;
  final String codeFontFamily;

  const AppTypographyProfile({
    required this.displayFontFamily,
    required this.bodyFontFamily,
    required this.codeFontFamily,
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

    return base.copyWith(
      displayLarge: display(base.displayLarge, FontWeight.w700, -1.8),
      displayMedium: display(base.displayMedium, FontWeight.w700, -1.4),
      displaySmall: display(base.displaySmall, FontWeight.w700, -1.0),
      headlineLarge: display(base.headlineLarge, FontWeight.w700, -1.1),
      headlineMedium: display(base.headlineMedium, FontWeight.w700, -0.8),
      headlineSmall: display(base.headlineSmall, FontWeight.w700, -0.5),
      titleLarge: display(base.titleLarge, FontWeight.w700, -0.4),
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

  const AppIconProfile({
    required this.sizeScale,
    required this.containerRadius,
    required this.containerOpacity,
    required this.emphasisOpacity,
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
    final base = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: brightness,
    );

    return base.copyWith(
      primary: primary,
      secondary: secondary,
      tertiary: tertiary,
      surface: surface,
      surfaceContainerLowest: surface,
      surfaceContainerLow: surfaceContainerLow,
      surfaceContainer: surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh,
      surfaceContainerHighest: surfaceContainerHighest,
      outlineVariant: outlineVariant,
      error: error,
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
        containerOpacity: 0.16,
        emphasisOpacity: 0.22,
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
        surface: const Color(0xFF090B0E),
        surfaceContainerLow: const Color(0xFF12161A),
        surfaceContainer: const Color(0xFF161B20),
        surfaceContainerHigh: const Color(0xFF1E242C),
        surfaceContainerHighest: const Color(0xFF27303A),
        outlineVariant: const Color(0xFF36414D),
        error: const Color(0xFFFF8B84),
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
        containerOpacity: 0.18,
        emphasisOpacity: 0.24,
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
        surface: const Color(0xFF070A12),
        surfaceContainerLow: const Color(0xFF101523),
        surfaceContainer: const Color(0xFF151B2B),
        surfaceContainerHigh: const Color(0xFF1C2436),
        surfaceContainerHighest: const Color(0xFF243047),
        outlineVariant: const Color(0xFF34415B),
        error: const Color(0xFFFF8B8B),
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
        containerOpacity: 0.15,
        emphasisOpacity: 0.2,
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
        surface: const Color(0xFF080C0B),
        surfaceContainerLow: const Color(0xFF101715),
        surfaceContainer: const Color(0xFF151D1A),
        surfaceContainerHigh: const Color(0xFF1B2622),
        surfaceContainerHighest: const Color(0xFF24322D),
        outlineVariant: const Color(0xFF33413C),
        error: const Color(0xFFFF8F87),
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
        containerOpacity: 0.16,
        emphasisOpacity: 0.22,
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
        surface: const Color(0xFF0C0907),
        surfaceContainerLow: const Color(0xFF16110E),
        surfaceContainer: const Color(0xFF1D1612),
        surfaceContainerHigh: const Color(0xFF261E19),
        surfaceContainerHighest: const Color(0xFF312721),
        outlineVariant: const Color(0xFF45362D),
        error: const Color(0xFFFF8D88),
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
        containerOpacity: 0.17,
        emphasisOpacity: 0.26,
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
        surface: const Color(0xFF060C0D),
        surfaceContainerLow: const Color(0xFF0E1719),
        surfaceContainer: const Color(0xFF131D20),
        surfaceContainerHigh: const Color(0xFF1A262B),
        surfaceContainerHighest: const Color(0xFF223338),
        outlineVariant: const Color(0xFF304449),
        error: const Color(0xFFFF8D88),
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
        containerOpacity: 0.14,
        emphasisOpacity: 0.2,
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
        surface: const Color(0xFF0B090D),
        surfaceContainerLow: const Color(0xFF15111A),
        surfaceContainer: const Color(0xFF1B1520),
        surfaceContainerHigh: const Color(0xFF241C2B),
        surfaceContainerHighest: const Color(0xFF2E2437),
        outlineVariant: const Color(0xFF40324A),
        error: const Color(0xFFFF8F8F),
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
          borderRadius: BorderRadius.circular(22),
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
          borderRadius: BorderRadius.circular(14),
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
          borderRadius: BorderRadius.circular(24),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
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
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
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
            borderRadius: BorderRadius.circular(18),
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
            borderRadius: BorderRadius.circular(18),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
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
      heroGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          colorScheme.primary.withValues(alpha: isDark ? 0.34 : 0.18),
          colorScheme.secondary.withValues(alpha: isDark ? 0.16 : 0.10),
          colorScheme.tertiary.withValues(alpha: isDark ? 0.28 : 0.12),
        ],
      ),
      mutedHigh: isDark ? 0.84 : 0.78,
      mutedMedium: isDark ? 0.66 : 0.60,
      mutedLow: isDark ? 0.42 : 0.38,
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
    );
  }
}

extension AppThemeContextX on BuildContext {
  ThemeData get appThemeData => Theme.of(this);

  AppThemeTokens get appTheme =>
      Theme.of(this).extension<AppThemeTokens>() ??
      const AppThemeTokens(
        presetId: AppThemePresetId.obsidianGraphite,
        presetLabel: 'Obsidian Graphite',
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

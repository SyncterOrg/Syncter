import 'dart:ui';

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// A frosted-glass card that applies backdrop blur and a thin gradient border
/// when the active theme has glassmorphism enabled (glassBlurSigma > 0).
///
/// Falls back to a standard opaque surface card when blur is disabled, so all
/// existing presets continue to look correct without change.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius,
    this.blurSigmaOverride,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// Explicit corner radius. Defaults to the preset's card radius token.
  final BorderRadius? borderRadius;

  /// Override the blur sigma from the theme. Useful for dialogs / overlays.
  final double? blurSigmaOverride;

  @override
  Widget build(BuildContext context) {
    final appTheme = context.appTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final radius =
        borderRadius ??
        BorderRadius.circular(
          Theme.of(context).cardTheme.shape is RoundedRectangleBorder
              ? (Theme.of(context).cardTheme.shape as RoundedRectangleBorder)
                    .borderRadius
                    .resolve(Directionality.of(context))
                    .topLeft
                    .x
              : 12,
        );
    final sigma = blurSigmaOverride ?? appTheme.glassBlurSigma;
    final useGlass = sigma > 0;

    final Widget cardBody = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: colorScheme.surfaceContainerLow.withValues(
          alpha: appTheme.glassCardOpacity,
        ),
      ),
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );

    final Widget innerCard = useGlass
        ? ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: cardBody,
            ),
          )
        : ClipRRect(borderRadius: radius, child: cardBody);

    if (!useGlass) {
      return Container(
        margin: margin,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: innerCard,
      );
    }

    // Gradient border: 1 logical-pixel inset using nested containers.
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: appTheme.glassBorderGradient,
      ),
      child: Padding(padding: const EdgeInsets.all(1), child: innerCard),
    );
  }
}

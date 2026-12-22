import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'halftone_painter.dart';
import 'tone_tokens.dart';

/// An icon over a tight dot spot in its role colour (design dot-spot style).
///
/// The spot sits just under the glyph — a pool of dots, not a shadow. Use it
/// for standalone icons: empty states, menus, list headers.
class ToneIcon extends StatelessWidget {
  const ToneIcon(
    this.name, {
    super.key,
    this.size = 28,
    this.role = ToneRole.device,
    this.color,
    this.glowOpacity = 1,
    this.semanticLabel,
  });

  /// Glyph name in `assets/icons/ui/`.
  final String name;

  /// Box size in px; the glyph fills 80% of it.
  final double size;

  /// Role whose accent colours the dot spot.
  final ToneRole role;

  /// Glyph colour; defaults to the tone ink.
  final Color? color;

  /// Opacity of the dot spot.
  final double glowOpacity;

  /// Screen-reader label; null keeps the icon decorative.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final glyph = size * 0.8;
    // The design's spot reaches 0.85 * glyph from the icon centre, which can
    // be a few pixels past the box edge on small icons; let the dots paint
    // into that margin instead of cropping them at the box.
    final bleed = math.max(0.0, glyph * 0.85 - size / 2);
    final icon = QuietGlyph(name, size: glyph, color: color ?? mono.ink);
    final visual = SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: HalftonePainter(
                  kind: HalftoneKind.iconSpot,
                  color: role.accent(Theme.of(context).brightness),
                  opacity: glowOpacity,
                  radius: glyph,
                  expand: bleed,
                ),
              ),
            ),
          ),
          icon,
        ],
      ),
    );
    if (semanticLabel == null) return ExcludeSemantics(child: visual);
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(child: visual),
    );
  }
}

/// A role tile: the role gradient with a white dot highlight and a white
/// glyph (design style R1). Providers sit on a neutral hairline tile instead
/// and are never recoloured.
class ToneTile extends StatelessWidget {
  const ToneTile({
    super.key,
    this.icon,
    this.provider,
    this.role = ToneRole.device,
    this.size = 40,
    this.semanticLabel,
  }) : assert(icon != null || provider != null);

  /// Glyph name in `assets/icons/ui/` for a role tile.
  final String? icon;

  /// File name in `assets/icons/providers/` for a provider mark.
  final String? provider;

  /// Role gradient (ignored when [provider] is set).
  final ToneRole role;

  /// Tile edge in px; the radius follows at 28% of it.
  final double size;

  /// Screen-reader label; null keeps the tile decorative.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final radius = BorderRadius.circular(ToneRadius.tile(size));
    final Widget tile;

    if (provider != null) {
      final neutral = Theme.of(context).brightness == Brightness.dark
          ? mono.raised
          : const Color(0xFFFFFFFF);
      tile = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: neutral,
          border: Border.all(color: mono.line),
          borderRadius: radius,
        ),
        alignment: Alignment.center,
        child: ProviderBrand(provider!, size: size * 0.48),
      );
    } else {
      tile = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: role.gradient,
          borderRadius: radius,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: HalftonePainter(
                    kind: HalftoneKind.tileHighlight,
                    color: Colors.white,
                    opacity: 0.5,
                    clipRadius: ToneRadius.tile(size),
                  ),
                ),
              ),
            ),
            QuietGlyph(icon!, size: size * 0.5, color: Colors.white),
          ],
        ),
      );
    }

    if (semanticLabel == null) return ExcludeSemantics(child: tile);
    return Semantics(label: semanticLabel, excludeSemantics: true, child: tile);
  }
}

/// The count badge: an ink disc notched by a canvas-coloured ring, so it
/// reads on top of any tile or row.
class ToneBadge extends StatelessWidget {
  const ToneBadge(
    this.value, {
    super.key,
    this.size = 20,
    this.background,
    this.foreground,
    this.borderColor,
  });

  /// The number to show.
  final String value;

  /// Disc diameter in px.
  final double size;

  /// Disc fill; defaults to the tone ink.
  final Color? background;

  /// Digit colour; defaults to the tone canvas.
  final Color? foreground;

  /// Ring colour; defaults to the tone canvas (2 px).
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Semantics(
      label: value,
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: background ?? mono.ink,
          shape: BoxShape.circle,
          border: Border.all(color: borderColor ?? mono.canvas, width: 2),
        ),
        child: Text(
          value,
          style: TextStyle(
            fontSize: size * 0.55,
            height: 1,
            fontWeight: FontWeight.w700,
            color: foreground ?? mono.canvas,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'halftone_painter.dart';
import 'tone_tokens.dart';

/// The G1 status card: a hairline card on the tone surface whose background
/// carries a role-coloured halftone glow.
///
/// The glow is a field of dots on a 45° lattice whose radius falls off from
/// [glowAlignment] over [glowRadius] (the design's G1 formula, 0.42 opacity in
/// dark and 0.32 in light). The card clips the dots to its 16 px corner radius.
/// Put the status glyph, title and illustration in [child].
class ToneGlowCard extends StatelessWidget {
  const ToneGlowCard({
    super.key,
    required this.role,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.glowAlignment = const Alignment(0.5, 0),
    this.glowRadius = 150,
    this.radius = ToneRadius.card,
  });

  /// Role whose accent colours the dot glow (cloud for backups, green for
  /// healthy, rose for failed, …).
  final ToneRole role;

  /// Card contents, laid out over the glow.
  final Widget child;

  /// Inner padding.
  final EdgeInsetsGeometry padding;

  /// Where the glow's centre sits inside the card, as an [Alignment]; default
  /// is the right-hand art side of the status card.
  final Alignment glowAlignment;

  /// Radius of the dot glow in px (the design's `R`).
  final double glowRadius;

  /// Corner radius; defaults to the card token (16).
  final double radius;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = role.accent(brightness);

    final shape = BorderRadius.circular(radius);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: mono.surface, borderRadius: shape),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: mono.line),
        borderRadius: shape,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: HalftonePainter(
                  kind: HalftoneKind.radialGlow,
                  color: accent,
                  opacity: brightness == Brightness.dark ? 0.42 : 0.32,
                  radius: glowRadius,
                  center: glowAlignment,
                ),
              ),
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

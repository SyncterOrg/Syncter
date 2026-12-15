import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';

/// Round hairline icon button (design `icon_button`, 32 px): `surface` fill,
/// 1 px line rim, round shape and a 16 px glyph.
class ToneIconButton extends StatelessWidget {
  const ToneIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.semanticLabel,
    this.size = 32,
    this.iconSize = 16,
    this.background,
  });

  final String icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final String? semanticLabel;
  final double size;
  final double iconSize;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final label = semanticLabel ?? tooltip;
    final enabled = onPressed != null;
    final button = Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: background ?? mono.surface,
            shape: BoxShape.circle,
            border: Border.all(color: mono.line),
          ),
          alignment: Alignment.center,
          child: QuietGlyph(
            icon,
            size: iconSize,
            color: enabled ? mono.muted : mono.faint,
          ),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(
      message: tooltip!,
      excludeFromSemantics: true,
      child: button,
    );
  }
}

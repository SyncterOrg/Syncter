import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_tap_target.dart';
import 'tone_tokens.dart';

/// Inline text action (the design's accent/muted link).
///
/// Covers the "Manage", "Change version", "Select all", "Revoke", "Cancel"
/// and "New pair" links across the tone screens.
class ToneLink extends StatelessWidget {
  const ToneLink({
    super.key,
    required this.label,
    this.onTap,
    this.color,
    this.fontSize = 13.5,
    this.fontWeight,
    this.padding = const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
    this.chevron = false,
    this.alignEnd = false,
    this.muted = false,
    this.centered = false,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final double fontSize;
  final FontWeight? fontWeight;
  final EdgeInsetsGeometry padding;
  final bool chevron;
  final bool alignEnd;

  /// Use muted ink even when [color] is unset.
  final bool muted;

  /// Centre the label in its available width (gate links under a button).
  final bool centered;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onTap != null;
    final base = muted ? mono.muted : (color ?? mono.muted);
    final weight =
        fontWeight ?? (base == mono.muted ? FontWeight.w500 : FontWeight.w600);
    final text = Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: centered ? TextAlign.center : null,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: fontSize,
        height: centered ? 20 / 13.5 : 20 / fontSize,
        fontWeight: weight,
        color: enabled ? base : mono.faint,
      ),
    );
    final row = chevron || alignEnd
        ? Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: alignEnd
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              Flexible(child: text),
              if (chevron) ...[
                const SizedBox(width: 6),
                QuietGlyph('chevron-right', size: 15, color: mono.faint),
              ],
            ],
          )
        : text;
    return ToneTapTarget(
      minSize: 44,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: semanticLabel ?? label,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(padding: padding, child: row),
        ),
      ),
    );
  }
}

/// The device-accent primary link (design "Manage", "Delete N", "Other backup").
class ToneAccentLink extends StatelessWidget {
  const ToneAccentLink({
    super.key,
    required this.label,
    this.onTap,
    this.role = ToneRole.device,
  });

  final String label;
  final VoidCallback? onTap;
  final ToneRole role;

  @override
  Widget build(BuildContext context) {
    final accent = role.accent(Theme.of(context).brightness);
    return ToneLink(
      label: label,
      onTap: onTap,
      color: accent,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
    );
  }
}

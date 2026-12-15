import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_tokens.dart';

/// Filter / suggestion chip (design `chip`): 32 px high, hairline capsule
/// with an optional leading glyph, intrinsic width.
class ToneChoiceChip extends StatelessWidget {
  const ToneChoiceChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = ToneRole.device.accent(brightness);
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: 32,
          padding: EdgeInsets.only(left: icon == null ? 12 : 10, right: 12),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(
                    alpha: brightness == Brightness.dark ? 0.18 : 0.10,
                  )
                : mono.surface,
            border: Border.all(
              color: selected ? accent.withValues(alpha: 0.5) : mono.line,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                QuietGlyph(
                  icon!,
                  size: 14,
                  color: selected ? accent : mono.muted,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  height: 16 / 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? mono.ink : mono.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

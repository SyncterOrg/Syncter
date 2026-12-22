import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_tap_target.dart';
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
    // Design chip width: 7.2 px per label character, plus the glyph column and
    // outer inset. Grows past it when the label needs more room (text scale).
    final boardWidth = label.length * 7.2 + (icon == null ? 24 : 46);
    final visual = ConstrainedBox(
      constraints: BoxConstraints(minWidth: boardWidth, minHeight: 44),
      child: SizedBox(
        height: 44,
        child: Center(
          widthFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: boardWidth),
            child: SizedBox(
              height: 32,
              child: DecoratedBox(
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
                    if (icon == null)
                      const SizedBox(width: 12)
                    else
                      SizedBox(
                        width: 34,
                        height: 32,
                        child: Stack(
                          children: [
                            Positioned(
                              left: 13,
                              top: 9,
                              child: QuietGlyph(
                                icon!,
                                size: 14,
                                color: selected ? accent : mono.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    Text(
                      label,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12.5,
                        height: 16 / 12.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected ? mono.ink : mono.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return ToneTapTarget(
      minSize: 44,
      layoutHeight: 32,
      child: Semantics(
        button: true,
        selected: selected,
        enabled: onTap != null,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: visual,
        ),
      ),
    );
  }
}

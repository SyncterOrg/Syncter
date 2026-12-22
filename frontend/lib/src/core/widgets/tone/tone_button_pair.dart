import 'package:flutter/material.dart';

import 'tone_button.dart';
import 'tone_tokens.dart';

/// Two actions side by side that stack vertically when they do not fit
/// When stretched, side-by-side buttons share the width
/// equally; once either label would not fit in its half at the current text
/// scale, they stack full-width with the primary action first (as the designs
/// stack). Set [stretch] to false for natural-width text buttons.
class ToneButtonPair extends StatelessWidget {
  const ToneButtonPair({
    super.key,
    required this.first,
    required this.second,
    this.spacing = 12,
    this.stretch = true,
  });

  final Widget first;
  final Widget second;
  final double spacing;

  /// Share the row width equally when side by side. Set false for natural
  /// width text buttons that sit next to each other.
  final bool stretch;

  double _naturalWidth(BuildContext context, Widget child) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final button = child is ToneButton ? child : null;
    if (button == null) return 150 * scale;
    final painter = TextPainter(
      text: TextSpan(
        text: button.label.toUpperCase(),
        style: context.toneButtonLabel,
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final labelWidth = painter.width;
    painter.dispose();
    final horizontalPadding = button.compact ? 6.0 : 20.0;
    return labelWidth +
        2 * horizontalPadding +
        (button.icon == null ? 0 : 16 + 8) +
        (button.loading ? 26 : 0);
  }

  /// Stack order: the primary action first (top), then the secondary action,
  /// as the designs stack them. Equal ranks keep the caller's order.
  List<Widget> _stackedOrder() {
    final firstRank = _rank(first);
    final secondRank = _rank(second);
    if (secondRank > firstRank) return [second, first];
    return [first, second];
  }

  static int _rank(Widget child) {
    if (child is! ToneButton) return 0;
    return switch (child.kind) {
      ToneButtonKind.primary => 3,
      ToneButtonKind.danger => 2,
      ToneButtonKind.secondary => 1,
      ToneButtonKind.quiet => 0,
    };
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final firstWidth = _naturalWidth(context, first);
        final secondWidth = _naturalWidth(context, second);
        final fits = stretch
            ? 2 * (firstWidth > secondWidth ? firstWidth : secondWidth) +
                      spacing <=
                  available
            : firstWidth + spacing + secondWidth <= available;
        if (!fits) {
          final ordered = _stackedOrder();
          return Column(
            crossAxisAlignment: stretch
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ordered[0],
              SizedBox(height: spacing),
              ordered[1],
            ],
          );
        }
        if (!stretch) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              first,
              SizedBox(width: spacing),
              second,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: first),
            SizedBox(width: spacing),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}

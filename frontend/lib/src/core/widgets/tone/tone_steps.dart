import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_tokens.dart';

/// Onboarding / setup step indicator: done and current are role dots, the
/// current one a 22 px bar, the rest track colour.
class ToneStepDots extends StatelessWidget {
  const ToneStepDots({
    super.key,
    required this.count,
    required this.active,
    this.role = ToneRole.device,
    this.semanticLabel = true,
  });

  final int count;
  final int active;
  final ToneRole role;

  /// Expose one "Step N of M" node instead of decorative shapes.
  final bool semanticLabel;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Container(
            width: i == active ? 22 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: i <= active ? role.accent(brightness) : context.mono.track,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ],
    );
    if (semanticLabel) {
      return Semantics(
        label: 'Step ${active + 1} of $count',
        excludeSemantics: true,
        child: row,
      );
    }
    return ExcludeSemantics(child: row);
  }
}

/// Setup progress bars, without the screen-reader label.
class ToneSteps extends StatelessWidget {
  const ToneSteps({
    super.key,
    required this.count,
    required this.active,
    this.role = ToneRole.device,
  });

  final int count;
  final int active;
  final ToneRole role;

  @override
  Widget build(BuildContext context) {
    return ToneStepDots(
      count: count,
      active: active,
      role: role,
      semanticLabel: false,
    );
  }
}

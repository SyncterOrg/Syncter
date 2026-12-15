import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// Disposes a sheet-local [TextEditingController] when the sheet route is
/// actually unmounted, after its closing animation finishes.
class ToneSheetControllerOwner extends StatefulWidget {
  const ToneSheetControllerOwner({
    super.key,
    required this.controller,
    required this.child,
  });

  final TextEditingController controller;
  final Widget child;

  @override
  State<ToneSheetControllerOwner> createState() =>
      _ToneSheetControllerOwnerState();
}

class _ToneSheetControllerOwnerState extends State<ToneSheetControllerOwner> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// D-46 stage timeline: done check, current filled dot, upcoming open dot.
class ToneStageTimeline extends StatelessWidget {
  const ToneStageTimeline({
    super.key,
    required this.stages,
    required this.current,
    this.role = ToneRole.cloud,
  });

  final List<String> stages;

  /// One-based current stage.
  final int current;
  final ToneRole role;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = role.accent(brightness);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < stages.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == stages.length - 1 ? 0 : 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: Center(
                    child: i + 1 < current
                        ? QuietGlyph('circle-check', size: 16, color: accent)
                        : Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: i + 1 == current ? accent : mono.canvas,
                              shape: BoxShape.circle,
                              border: i + 1 == current
                                  ? null
                                  : Border.all(color: mono.line, width: 1.2),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stages[i],
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      height: 16 / 12,
                      fontWeight: i + 1 == current
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: i + 1 <= current ? mono.ink : mono.faint,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

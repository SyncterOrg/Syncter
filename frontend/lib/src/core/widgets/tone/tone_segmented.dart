import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_select_field.dart' show ToneSelectOption;
import 'tone_tap_target.dart';

/// Segmented control (design `segmented`).
class ToneSegmented<T> extends StatelessWidget {
  const ToneSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.height = 36,
  });

  final List<ToneSelectOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final double height;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final radius = BorderRadius.circular((height - 6) / 2);
    final visual = SizedBox(
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: (44 - height) / 2,
            bottom: (44 - height) / 2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: mono.raised,
                borderRadius: BorderRadius.circular(height / 2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Row(
              children: [
                for (final option in options)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: option.value == selected,
                      label: option.label,
                      onTap: () => onSelected(option.value),
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: () => onSelected(option.value),
                        borderRadius: radius,
                        child: SizedBox(
                          height: 44,
                          child: Center(
                            child: Container(
                              height: height - 6,
                              alignment: Alignment.center,
                              decoration: option.value == selected
                                  ? BoxDecoration(
                                      color: mono.canvas,
                                      border: Border.all(color: mono.line),
                                      borderRadius: radius,
                                    )
                                  : null,
                              child: Text(
                                option.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 13,
                                  height: 18 / 13,
                                  fontWeight: option.value == selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: option.value == selected
                                      ? mono.ink
                                      : mono.muted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return ToneTapTarget(minSize: 44, layoutHeight: height, child: visual);
  }
}

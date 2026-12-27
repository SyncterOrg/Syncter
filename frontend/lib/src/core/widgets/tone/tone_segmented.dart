import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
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
    final index = options.indexWhere((option) => option.value == selected);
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
            child: Stack(
              children: [
                if (index >= 0) _marker(context, index, radius),
                Row(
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
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return ToneTapTarget(minSize: 44, layoutHeight: height, child: visual);
  }

  /// The pill behind the selected label. It slides to a new choice.
  Widget _marker(BuildContext context, int index, BorderRadius radius) {
    final mono = context.mono;
    return Positioned.fill(
      child: AnimatedAlign(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.standard,
        curve: AppMotion.standardCurve,
        alignment: AlignmentDirectional(
          options.length < 2 ? 0 : index / (options.length - 1) * 2 - 1,
          0,
        ),
        child: FractionallySizedBox(
          widthFactor: 1 / options.length,
          child: Container(
            height: height - 6,
            decoration: BoxDecoration(
              color: mono.canvas,
              border: Border.all(color: mono.line),
              borderRadius: radius,
            ),
          ),
        ),
      ),
    );
  }
}

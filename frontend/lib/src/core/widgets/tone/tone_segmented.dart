import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_select_field.dart' show ToneSelectOption;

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
    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: mono.raised,
        borderRadius: BorderRadius.circular(height / 2),
      ),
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
                  borderRadius: BorderRadius.circular((height - 6) / 2),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: option.value == selected
                        ? BoxDecoration(
                            color: mono.canvas,
                            border: Border.all(color: mono.line),
                            borderRadius: BorderRadius.circular(
                              (height - 6) / 2,
                            ),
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
                        color: option.value == selected ? mono.ink : mono.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

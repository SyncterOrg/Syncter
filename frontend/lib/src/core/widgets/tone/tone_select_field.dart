import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_tokens.dart';

/// One option of a [ToneSelectField] or [ToneSegmented].
class ToneSelectOption<T> {
  const ToneSelectOption({required this.value, required this.label});

  final T value;
  final String label;
}

/// Select field with the Screen tone label above, 52 px hairline box, current
/// value and a chevron.
class ToneSelectField<T> extends StatelessWidget {
  const ToneSelectField({
    super.key,
    this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.onTap,
    this.fieldKey,
  });

  final String? label;
  final T? value;
  final List<ToneSelectOption<T>> options;
  final ValueChanged<T?>? onChanged;
  final VoidCallback? onTap;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onChanged != null;
    final field = Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.control),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: fieldKey,
          value: options.any((option) => option.value == value) ? value : null,
          isExpanded: true,
          isDense: true,
          icon: QuietGlyph('chevron-down', size: 18, color: mono.muted),
          dropdownColor: mono.sheet,
          borderRadius: BorderRadius.circular(ToneRadius.control),
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            height: 20 / 15,
            fontWeight: FontWeight.w400,
            color: enabled ? mono.ink : mono.muted,
          ),
          onTap: onTap,
          items: [
            for (final option in options)
              DropdownMenuItem<T>(
                value: option.value,
                child: Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 15,
                    height: 20 / 15,
                    fontWeight: FontWeight.w400,
                    color: mono.ink,
                  ),
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
    if (label == null) return field;
    return Opacity(
      opacity: enabled || onTap != null ? 1 : 0.5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label!,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12.5,
              height: 16 / 12.5,
              fontWeight: FontWeight.w600,
              color: mono.ink,
            ),
          ),
          const SizedBox(height: 6),
          field,
        ],
      ),
    );
  }
}

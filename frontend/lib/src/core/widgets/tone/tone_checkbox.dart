import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_tokens.dart';

/// Design checkbox: 22 px box, radius 6, role gradient with a check when on.
class ToneCheckbox extends StatelessWidget {
  const ToneCheckbox({
    super.key,
    required this.value,
    this.onChanged,
    this.semanticLabel,
    this.role = ToneRole.device,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;
  final ToneRole role;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onChanged != null;
    final box = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? () => onChanged!(!value) : null,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          gradient: value ? role.gradient : null,
          color: value ? null : mono.surface,
          border: value ? null : Border.all(color: mono.faint, width: 1.2),
          borderRadius: BorderRadius.circular(6),
        ),
        alignment: Alignment.center,
        child: value
            ? const QuietGlyph('check', size: 14, color: Colors.white)
            : null,
      ),
    );
    return Semantics(
      checked: value,
      enabled: enabled,
      button: true,
      label: semanticLabel,
      onTap: enabled ? () => onChanged!(!value) : null,
      excludeSemantics: true,
      child: Opacity(opacity: enabled ? 1 : 0.45, child: box),
    );
  }
}

/// 22 px tone checkbox with a wrapping label and optional helper line.
class ToneCheckboxRow extends StatelessWidget {
  const ToneCheckboxRow({
    super.key,
    required this.value,
    required this.label,
    required this.onChanged,
    this.subtitle,
    this.checkedKey,
    this.checkboxKey,
  });

  final bool value;
  final String label;
  final String? subtitle;
  final ValueChanged<bool> onChanged;

  /// Key on the tappable row (legacy consent row seam).
  final Key? checkedKey;

  /// Key on the checkbox control itself (vault flows).
  final Key? checkboxKey;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = ToneRole.device.accent(brightness);
    final box = Checkbox(
      key: checkboxKey,
      value: value,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      checkColor: Colors.white,
      activeColor: accent,
      side: BorderSide(color: mono.faint, width: 1.2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      onChanged: (next) => onChanged(next ?? false),
    );
    return MergeSemantics(
      child: Semantics(
        checked: value,
        button: true,
        label: label,
        onTap: () => onChanged(!value),
        excludeSemantics: true,
        child: InkWell(
          key: checkedKey,
          onTap: () => onChanged(!value),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 32,
                  height: 24,
                  child: Align(alignment: Alignment.centerLeft, child: box),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 14.5,
                          height: 20 / 14.5,
                          fontWeight: FontWeight.w400,
                          color: mono.ink,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: context.toneCaption.copyWith(
                            fontSize: 12,
                            height: 17 / 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

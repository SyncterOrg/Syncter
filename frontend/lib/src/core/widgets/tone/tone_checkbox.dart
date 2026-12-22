import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import '../surface_card.dart';
import 'tone_tap_target.dart';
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
    final visual = Container(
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
    );
    final box = FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => onChanged?.call(!value),
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Opacity(
              opacity: enabled ? 1 : 0.45,
              child: AppFocusRing(radius: 6, child: visual),
            ),
          ),
        ),
      ),
    );
    return ToneTapTarget(
      minSize: 44,
      layoutWidth: 22,
      layoutHeight: 22,
      child: Semantics(
        checked: value,
        enabled: enabled,
        button: true,
        label: semanticLabel,
        onTap: enabled ? () => onChanged!(!value) : null,
        excludeSemantics: true,
        child: box,
      ),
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
    // The whole row takes the focus, so the box in it does not.
    final box = ExcludeFocus(
      child: ToneCheckbox(
        key: checkboxKey,
        value: value,
        onChanged: (next) => onChanged(next),
      ),
    );
    final rowHeight = subtitle != null ? 44.0 : 30.0;
    return MergeSemantics(
      child: Semantics(
        checked: value,
        button: true,
        label: subtitle == null ? label : '$label. $subtitle',
        onTap: () => onChanged(!value),
        excludeSemantics: true,
        child: ToneTapTarget(
          minSize: 44,
          layoutHeight: rowHeight,
          child: InkWell(
            key: checkedKey,
            onTap: () => onChanged(!value),
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: rowHeight),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 34,
                    child: Align(alignment: Alignment.topLeft, child: box),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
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
                            const SizedBox(height: 1),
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
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

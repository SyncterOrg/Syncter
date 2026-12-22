import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_tokens.dart';

/// 44 × 26 Screen tone toggle: role gradient when on, track when off.
class ToneToggle extends StatelessWidget {
  const ToneToggle({
    super.key,
    required this.value,
    this.onChanged,
    this.role = ToneRole.device,
    this.visualOnly = false,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final ToneRole role;

  /// Draw the switch without interaction or the disabled veil; the containing
  /// row owns the tap target and semantics.
  final bool visualOnly;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onChanged != null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final body = AnimatedContainer(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      width: 44,
      height: 26,
      decoration: BoxDecoration(
        color: value ? null : mono.track,
        gradient: value ? role.gradient : null,
        borderRadius: BorderRadius.circular(13),
      ),
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Container(
        width: 20,
        height: 20,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
      ),
    );
    if (visualOnly) return ExcludeSemantics(child: body);
    final toggle = enabled
        ? InkWell(
            onTap: () => onChanged!(!value),
            borderRadius: BorderRadius.circular(13),
            child: body,
          )
        : body;
    return Semantics(
      toggled: value,
      button: true,
      enabled: enabled,
      onTap: enabled ? () => onChanged!(!value) : null,
      excludeSemantics: true,
      child: toggle,
    );
  }
}

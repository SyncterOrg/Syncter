import 'package:flutter/material.dart';

import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';

/// A labelled password field with the Quiet eye affordance.
///
/// The key lives on the inner [TextFormField] so tests and accessibility tools
/// target the editable element, not the label wrapper.
class VaultPasswordField extends StatefulWidget {
  const VaultPasswordField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.validator,
    this.label = 'Password',
    this.helper,
    this.enabled = true,
    this.autofocus = false,
    this.textInputAction = TextInputAction.next,
    this.autofillHints,
    this.onFieldSubmitted,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final FormFieldValidator<String> validator;
  final String label;
  final String? helper;
  final bool enabled;
  final bool autofocus;
  final TextInputAction textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onFieldSubmitted;

  @override
  State<VaultPasswordField> createState() => _VaultPasswordFieldState();
}

class _VaultPasswordFieldState extends State<VaultPasswordField> {
  bool _obscured = true;

  void _toggleVisibility() {
    setState(() => _obscured = !_obscured);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QuietFieldLabel(widget.label),
        const SizedBox(height: 8),
        TextFormField(
          key: widget.fieldKey,
          controller: widget.controller,
          enabled: widget.enabled,
          autofocus: widget.autofocus,
          obscureText: _obscured,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: widget.autofillHints,
          style: context.quietBody.copyWith(
            fontSize: 14,
            color: context.quietInk,
          ),
          decoration: InputDecoration(
            suffixIcon: IconButton(
              tooltip: _obscured ? 'Show password' : 'Hide password',
              icon: QuietGlyph(
                'eye',
                size: 18,
                color: _obscured ? context.quietFaint : context.quietMuted,
              ),
              onPressed: widget.enabled ? _toggleVisibility : null,
            ),
          ),
          textInputAction: widget.textInputAction,
          onFieldSubmitted: widget.onFieldSubmitted,
          validator: widget.validator,
        ),
        if (widget.helper != null) ...[
          const SizedBox(height: 6),
          Text(widget.helper!, style: context.quietHint),
        ],
      ],
    );
  }
}

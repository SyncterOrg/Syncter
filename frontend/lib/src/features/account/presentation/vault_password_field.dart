import 'package:flutter/material.dart';

import '../../../core/widgets/tone/tone_field.dart';

/// A labelled password field with the Screen tone eye affordance.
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
    this.errorText,
    this.enabled = true,
    this.autofocus = false,
    this.textInputAction = TextInputAction.next,
    this.autofillHints,
    this.onFieldSubmitted,
    this.height = 52,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final FormFieldValidator<String> validator;
  final String label;
  final String? helper;
  final String? errorText;
  final bool enabled;
  final bool autofocus;
  final TextInputAction textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onFieldSubmitted;
  final double height;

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
    return ToneField(
      fieldKey: widget.fieldKey,
      controller: widget.controller,
      label: widget.label,
      note: widget.helper,
      errorText: widget.errorText,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      obscureText: _obscured,
      validator: widget.validator,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      onFieldSubmitted: widget.onFieldSubmitted,
      height: widget.height,
      autocorrect: false,
      trailing: ToneEyeButton(
        obscured: _obscured,
        onPressed: widget.enabled ? _toggleVisibility : null,
      ),
    );
  }
}

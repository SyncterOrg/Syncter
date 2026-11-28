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
  String? _error;

  void _toggleVisibility() {
    setState(() => _obscured = !_obscured);
  }

  /// Runs the caller's validator and keeps the message so it can replace
  /// the helper line, aligned with the label. The field's own error text is
  /// hidden (it would be indented by the content padding and stack above
  /// the helper); the red border still marks the field.
  String? _validate(String? value) {
    final error = widget.validator(value);
    if (error != _error) {
      _error = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    // Non-null keeps the field invalid (red border, Form.validate() false);
    // empty so the message exists once, in the line below the field.
    return error == null ? null : '';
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
            errorStyle: const TextStyle(height: 0, fontSize: 0),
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
          validator: _validate,
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: context.quietHint.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ] else if (widget.helper != null) ...[
          const SizedBox(height: 6),
          Text(widget.helper!, style: context.quietHint),
        ],
      ],
    );
  }
}

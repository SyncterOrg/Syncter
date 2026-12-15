import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_tokens.dart';

/// The Screen tone text field: 12.5 / 600 label above, 52 px surface field
/// with a 12 px radius, optional glyph/trailing widget, focus halo and a
/// 12 px note below (rose in error, muted as a helper).
class ToneField extends StatefulWidget {
  const ToneField({
    super.key,
    required this.controller,
    this.fieldKey,
    this.label,
    this.hint,
    this.note,
    this.errorText,
    this.validator,
    this.obscureText = false,
    this.enabled = true,
    this.autofocus = false,
    this.readOnly = false,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.textCapitalization = TextCapitalization.none,
    this.autocorrect = true,
    this.inputFormatters,
    this.maxLength,
    this.onFieldSubmitted,
    this.onChanged,
    this.onTap,
    this.trailing,
    this.trailingTooltip,
    this.onTrailingTap,
    this.prefixGlyph,
    this.maxLines = 1,
    this.minLines,
    this.height = 52,
    this.monospace = false,
    this.labelStyle,
    this.focusNode,
  });

  final TextEditingController controller;
  final Key? fieldKey;
  final String? label;
  final String? hint;
  final String? note;
  final String? errorText;
  final FormFieldValidator<String>? validator;
  final bool obscureText;
  final bool enabled;
  final bool autofocus;
  final bool readOnly;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final TextCapitalization textCapitalization;
  final bool autocorrect;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final ValueChanged<String>? onFieldSubmitted;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final Widget? trailing;
  final String? trailingTooltip;
  final VoidCallback? onTrailingTap;
  final String? prefixGlyph;
  final int maxLines;
  final int? minLines;
  final double height;
  final bool monospace;
  final TextStyle? labelStyle;
  final FocusNode? focusNode;

  @override
  State<ToneField> createState() => _ToneFieldState();
}

class _ToneFieldState extends State<ToneField> {
  FocusNode? _ownedFocusNode;
  String? _error;
  bool _focused = false;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant ToneField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      final previous = oldWidget.focusNode ?? _ownedFocusNode;
      previous?.removeListener(_onFocusChanged);
      _focusNode.addListener(_onFocusChanged);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (_focused != focused) setState(() => _focused = focused);
  }

  String? _validate(String? value) {
    final validator = widget.validator;
    final error = validator?.call(value);
    if (error != _error) {
      _error = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    // Non-null keeps the field invalid (rose ring, Form.validate() false);
    // empty so the message exists once, in the note below the field.
    return error == null ? null : '';
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final focus = ToneRole.device.accent(brightness);
    final danger = mono.danger;
    final radius = BorderRadius.circular(ToneRadius.control);
    final error = _error ?? widget.errorText;
    final hasError = error != null && error.isNotEmpty;
    final ringColor = hasError ? danger : mono.line;
    final verticalPadding = widget.maxLines > 1
        ? 14.0
        : math.max(8.0, (widget.height - 20) / 2);
    final suffix =
        widget.trailing ??
        (widget.onTrailingTap != null
            ? IconButton(
                tooltip: widget.trailingTooltip,
                onPressed: widget.enabled ? widget.onTrailingTap : null,
                icon: QuietGlyph('eye', size: 18, color: mono.muted),
              )
            : null);

    final decoration = InputDecoration(
      counterText: '',
      filled: true,
      fillColor: widget.enabled
          ? mono.surface
          : mono.surface.withValues(alpha: 0.5),
      isDense: true,
      hintText: widget.hint,
      hintStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 15,
        height: 20 / 15,
        fontWeight: FontWeight.w400,
        color: mono.faint,
      ),
      contentPadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: verticalPadding,
      ),
      errorStyle: const TextStyle(height: 0, fontSize: 0),
      prefixIcon: widget.prefixGlyph == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(left: 16, right: 10),
              child: QuietGlyph(
                widget.prefixGlyph!,
                size: 18,
                color: mono.muted,
              ),
            ),
      prefixIconConstraints: widget.prefixGlyph == null
          ? const BoxConstraints(minWidth: 44, minHeight: 44)
          : const BoxConstraints(minWidth: 0, minHeight: 0),
      suffixIcon: suffix == null
          ? null
          : Padding(padding: const EdgeInsets.only(right: 6), child: suffix),
      suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: ringColor, width: hasError ? 1.5 : 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: ringColor, width: hasError ? 1.5 : 1),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: mono.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: hasError ? danger : focus, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: danger, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: danger, width: 1.5),
      ),
    );

    final textStyle = TextStyle(
      fontFamily: widget.monospace ? 'JetBrains Mono' : 'Inter',
      fontSize: widget.monospace ? 14 : 15,
      height: 20 / 15,
      fontWeight: FontWeight.w400,
      letterSpacing: widget.monospace ? 0.4 : 0,
      color: widget.enabled ? mono.ink : mono.muted,
    );

    Widget field = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: widget.maxLines > 1 ? 0 : widget.height,
      ),
      child: widget.validator != null
          ? TextFormField(
              key: widget.fieldKey,
              controller: widget.controller,
              focusNode: _focusNode,
              enabled: widget.enabled,
              autofocus: widget.autofocus,
              readOnly: widget.readOnly,
              obscureText: widget.obscureText,
              autocorrect: widget.autocorrect,
              enableSuggestions: widget.autocorrect,
              autofillHints: widget.autofillHints,
              keyboardType: widget.keyboardType,
              textInputAction: widget.textInputAction,
              textCapitalization: widget.textCapitalization,
              inputFormatters: widget.inputFormatters,
              maxLength: widget.maxLength,
              onFieldSubmitted: widget.onFieldSubmitted,
              onChanged: widget.onChanged,
              onTap: widget.onTap,
              minLines: widget.minLines,
              maxLines: widget.maxLines,
              validator: _validate,
              style: textStyle,
              cursorColor: focus,
              decoration: decoration,
            )
          : TextField(
              key: widget.fieldKey,
              controller: widget.controller,
              focusNode: _focusNode,
              enabled: widget.enabled,
              autofocus: widget.autofocus,
              readOnly: widget.readOnly,
              obscureText: widget.obscureText,
              autocorrect: widget.autocorrect,
              enableSuggestions: widget.autocorrect,
              autofillHints: widget.autofillHints,
              keyboardType: widget.keyboardType,
              textInputAction: widget.textInputAction,
              textCapitalization: widget.textCapitalization,
              inputFormatters: widget.inputFormatters,
              maxLength: widget.maxLength,
              onSubmitted: widget.onFieldSubmitted,
              onChanged: widget.onChanged,
              onTap: widget.onTap,
              minLines: widget.minLines,
              maxLines: widget.maxLines,
              style: textStyle,
              cursorColor: focus,
              decoration: decoration,
            ),
    );

    // The design's focus state: a dot spot under the field, painted behind it
    // so only the part below the box shows (tone.py `field()` halo, "c").
    // The Stack is always present: a structural change on focus would rebuild
    // the text field's element and drop the keyboard's text connection.
    field = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: widget.maxLines > 1 ? 0 : widget.height + 12,
          child: IgnorePointer(
            child: CustomPaint(
              painter: _FieldFocusSpotPainter(
                color: _focused && !hasError ? focus : null,
                fieldHeight: widget.height,
              ),
            ),
          ),
        ),
        field,
      ],
    );

    final noteText = hasError ? error : widget.note;
    final isError = hasError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null) ...[
          Text(
            widget.label!,
            style:
                widget.labelStyle ??
                TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  height: 16 / 12.5,
                  fontWeight: FontWeight.w600,
                  color: mono.ink,
                ),
          ),
          const SizedBox(height: 6),
        ],
        Opacity(opacity: widget.enabled ? 1 : 0.55, child: field),
        if (noteText != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: isError,
            child: Text(
              noteText,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                height: 17 / 12,
                fontWeight: FontWeight.w400,
                color: isError ? danger : mono.muted,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Label above a field (12.5 / 600).
class ToneFieldLabel extends StatelessWidget {
  const ToneFieldLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: TextStyle(
      fontFamily: 'Inter',
      fontSize: 12.5,
      height: 18 / 12.5,
      fontWeight: FontWeight.w600,
      color: context.mono.ink,
    ),
  );
}

/// Screen tone input decoration for raw TextField call sites: surface fill,
/// hairline ring, 12 px radius.
InputDecoration toneInputDecoration(
  BuildContext context, {
  String? hintText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  bool enabled = true,
  bool hasError = false,
  EdgeInsetsGeometry? contentPadding,
}) {
  final mono = context.mono;
  final brightness = Theme.of(context).brightness;
  final focused = ToneRole.device.accent(brightness);
  final error = ToneRole.rose.accent(brightness);
  final radius = BorderRadius.circular(ToneRadius.control);
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    filled: true,
    fillColor: mono.surface,
    isDense: true,
    hintText: hintText,
    hintStyle: TextStyle(
      fontFamily: 'Inter',
      fontSize: 15,
      height: 20 / 15,
      color: mono.faint,
    ),
    prefixIcon: prefixIcon,
    prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    suffixIcon: suffixIcon,
    suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
    contentPadding:
        contentPadding ??
        const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    border: border(mono.line),
    enabledBorder: border(hasError ? error : mono.line, hasError ? 1.5 : 1),
    disabledBorder: border(mono.line),
    focusedBorder: border(hasError ? error : focused, 1.5),
    errorBorder: border(error, 1.5),
    focusedErrorBorder: border(error, 1.5),
    errorStyle: TextStyle(
      fontFamily: 'Inter',
      fontSize: 12,
      height: 17 / 12,
      color: error,
    ),
  );
}

/// The trailing eye affordance for password fields.
class ToneEyeButton extends StatelessWidget {
  const ToneEyeButton({
    super.key,
    required this.obscured,
    required this.onPressed,
  });

  final bool obscured;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return IconButton(
      tooltip: obscured ? 'Show password' : 'Hide password',
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      icon: QuietGlyph(
        'eye',
        size: 18,
        color: obscured ? mono.faint : mono.muted,
      ),
    );
  }
}

/// Paints the dot spot the design puts under a focused field: a dotted band
/// about 60% of the field's width and 18 px tall, centred 1 px below it, on the
/// design's 45° lattice and at half opacity.
class _FieldFocusSpotPainter extends CustomPainter {
  const _FieldFocusSpotPainter({
    required this.color,
    required this.fieldHeight,
  });

  /// Null when the field is not focused: nothing is painted.
  final Color? color;
  final double fieldHeight;

  static const double _step = 2.6;

  @override
  void paint(Canvas canvas, Size size) {
    final spot = color;
    if (spot == null) return;
    final paint = Paint()..color = spot.withValues(alpha: 0.5);
    final centerX = size.width / 2;
    final centerY = fieldHeight + 1;
    final halfWidth = math.max(1.0, size.width * 0.3);
    final reach = math.max(size.width, size.height) + fieldHeight;
    // Walk a lattice rotated 45°, the way the design's dot screen does.
    for (var v = -reach; v <= reach; v += _step) {
      for (var u = -reach; u <= reach; u += _step) {
        final px = centerX + (u - v) * 0.7071;
        final py = centerY + (u + v) * 0.7071;
        if (px < -4 || px > size.width + 4 || py < 0 || py > size.height + 4) {
          continue;
        }
        final dx = (px - centerX) / halfWidth;
        final dy = (py - centerY) / 9;
        final falloff = 1 - math.sqrt(dx * dx + dy * dy);
        if (falloff <= 0) continue;
        final radius = 1.6 * math.pow(falloff, 0.8);
        if (radius < 0.15) continue;
        canvas.drawCircle(Offset(px, py), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FieldFocusSpotPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.fieldHeight != fieldHeight;
}

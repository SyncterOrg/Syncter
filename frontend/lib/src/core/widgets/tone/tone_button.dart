import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import '../surface_card.dart';
import 'halftone_painter.dart';
import 'tone_tokens.dart';

/// The four B7e button kinds.
enum ToneButtonKind {
  /// Role gradient, white caps label, dot glow underneath.
  primary,

  /// Hairline outline, ink label; the fill is whatever sits behind it.
  secondary,

  /// Muted danger gradient, white label, danger dot glow.
  danger,

  /// Text-only link in muted ink — no fill, no glow.
  quiet,
}

/// The Screen tone button (design style B7e, "calm glow screen").
///
/// 50 px high (40 with [compact]), 12 px radius, a caps mono label and an
/// optional leading glyph. Primary and danger buttons glow in their own
/// colour with a dotted halo that reaches 22 px beyond the button; the halo
/// is clipped out of the button's own body, so a [ToneButtonKind.secondary]
/// button reads the same on the canvas or on a card.
class ToneButton extends StatelessWidget {
  const ToneButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = ToneButtonKind.primary,
    this.icon,
    this.role = ToneRole.device,
    this.compact = false,
    this.loading = false,
    this.expand = false,
    this.semanticsLabel,
  });

  /// Sentence-case label; the button paints it as caps mono, and the label is
  /// what screen readers announce unless [semanticsLabel] overrides it.
  final String label;

  /// Fires on tap, Enter and Space. null disables the button.
  final VoidCallback? onPressed;

  /// Visual kind.
  final ToneButtonKind kind;

  /// Optional leading glyph name in `assets/icons/ui/`.
  final String? icon;

  /// Role gradient for [ToneButtonKind.primary] and its glow colour.
  final ToneRole role;

  /// 40 px instead of 50 px (compact rows and banners).
  final bool compact;

  /// Spins instead of the label and blocks [onPressed].
  final bool loading;

  /// Stretch to the incoming width constraint.
  final bool expand;

  /// Screen-reader label when it must differ from [label].
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final height = compact ? 40.0 : 50.0;
    final enabled = onPressed != null && !loading;
    // Disabled (no handler) draws flat: raised fill, faint label, no glow.
    // Busy keeps the full button and swaps the label for a spinner.
    final disabled = onPressed == null && !loading;
    final radius = BorderRadius.circular(ToneRadius.control);

    final (fill, gradient, border, labelColor) = switch (kind) {
      ToneButtonKind.primary || ToneButtonKind.danger when disabled => (
        mono.raised,
        null,
        null,
        mono.faint,
      ),
      ToneButtonKind.secondary when disabled => (
        Colors.transparent,
        null,
        mono.line,
        mono.faint,
      ),
      ToneButtonKind.quiet when disabled => (null, null, null, mono.faint),
      ToneButtonKind.primary => (null, role.gradient, null, Colors.white),
      ToneButtonKind.danger => (
        null,
        LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(mono.danger, Colors.white, 0.18)!,
            Color.lerp(mono.danger, Colors.black, 0.14)!,
          ],
        ),
        null,
        Colors.white,
      ),
      ToneButtonKind.secondary => (
        Colors.transparent,
        null,
        mono.line,
        mono.ink,
      ),
      ToneButtonKind.quiet => (null, null, null, mono.muted),
    };

    final glowColor = switch (kind) {
      _ when disabled => null,
      ToneButtonKind.primary => role.accent(brightness),
      ToneButtonKind.danger => mono.danger,
      ToneButtonKind.secondary => mono.faint,
      ToneButtonKind.quiet => null,
    };

    final labelText = Text(
      label.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.toneButtonLabel.copyWith(color: labelColor),
    );
    final content = loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: labelColor),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                QuietGlyph(icon!, size: 16, color: labelColor),
                const SizedBox(width: 8),
              ],
              if (expand) Flexible(child: labelText) else labelText,
            ],
          );

    Widget body = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: enabled ? onPressed : null,
        canRequestFocus: false,
        borderRadius: radius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: height,
          padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 20),
          constraints: expand
              ? const BoxConstraints(minWidth: double.infinity)
              : null,
          decoration: BoxDecoration(
            color: fill,
            gradient: gradient,
            border: border == null ? null : Border.all(color: border),
            borderRadius: radius,
          ),
          alignment: expand ? Alignment.center : null,
          child: content,
        ),
      ),
    );

    if (glowColor != null) {
      // The halo paints outside this widget's box (CustomPaint does not clip),
      // so the dots reach into the parent's padding instead of being cut off.
      body = CustomPaint(
        painter: HalftonePainter(
          kind: HalftoneKind.buttonHalo,
          color: glowColor,
          opacity: 0.7,
          clipRadius: ToneRadius.control,
          expand: 22,
          excludeCenter: true,
        ),
        child: body,
      );
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticsLabel ?? label,
      onTap: enabled ? onPressed : null,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        shortcuts: enabled
            ? const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
              }
            : null,
        actions: enabled
            ? <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    onPressed?.call();
                    return null;
                  },
                ),
              }
            : null,
        child: AppFocusRing(radius: ToneRadius.control, child: body),
      ),
    );
  }
}

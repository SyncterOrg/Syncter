import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import '../app_icons.dart';
import '../surface_card.dart';
import 'halftone_painter.dart';
import 'tone_progress.dart';
import 'tone_tap_target.dart';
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

/// The danger fill behind a white label.
LinearGradient toneDangerGradient(Color danger) => LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [
    Color.lerp(danger, Colors.black, 0.06)!,
    Color.lerp(danger, Colors.black, 0.28)!,
  ],
);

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
    this.height,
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

  /// Explicit drawn height from the design (32, 36, 44 or 48); overrides
  /// [compact] and the kind default.
  final double? height;

  /// Keeps the label, shows a small loader at the right edge and blocks
  /// [onPressed] until the work finishes.
  final bool loading;

  /// Stretch to the incoming width constraint.
  final bool expand;

  /// Screen-reader label when it must differ from [label].
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final height =
        this.height ??
        (compact ? 40.0 : (kind == ToneButtonKind.quiet ? 44.0 : 50.0));
    final enabled = onPressed != null && !loading;
    // Disabled (no handler) draws flat: raised fill, faint label, no glow.
    // Busy keeps the full button and its label, with a loader at the right.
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
      ToneButtonKind.primary => (null, role.buttonGradient, null, Colors.white),
      ToneButtonKind.danger => (
        null,
        toneDangerGradient(mono.danger),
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
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: context.toneButtonLabel.copyWith(color: labelColor),
    );
    final labelRow = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          QuietGlyph(icon!, size: 16, color: labelColor),
          const SizedBox(width: 8),
        ],
        Flexible(child: labelText),
      ],
    );
    // Busy keeps the label and draws a small loader at the right edge
    // with an 18 px glyph 34 px in from the right edge.
    final horizontalPadding = compact ? 6.0 : 20.0;
    final content = loading
        ? SizedBox(
            width: expand ? double.infinity : null,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Center(
                  widthFactor: expand ? null : 1,
                  heightFactor: 1,
                  child: expand
                      // Keep the label centred and clear of the loader at
                      // the right edge (18 px glyph at x + w - 34).
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: labelRow,
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: labelRow),
                            const SizedBox(width: 26),
                          ],
                        ),
                ),
                Positioned(
                  right: 16 - horizontalPadding,
                  child: ToneLoader(size: 18, color: labelColor),
                ),
              ],
            ),
          )
        : labelRow;

    final reduced = MediaQuery.disableAnimationsOf(context);
    Widget body = Material(
      type: MaterialType.transparency,
      child: _TonePressFeedback(
        enabled: enabled,
        builder: (pressed) => InkWell(
          onTap: enabled ? onPressed : null,
          canRequestFocus: false,
          borderRadius: radius,
          child: AnimatedScale(
            scale: pressed && !reduced ? 0.97 : 1,
            duration: pressed ? AppMotion.fast : AppMotion.standard,
            curve: AppMotion.standardCurve,
            child: AnimatedContainer(
              duration: pressed ? AppMotion.fast : AppMotion.standard,
              curve: AppMotion.standardCurve,
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 4,
              ),
              // At least the drawn height: large text over two lines makes the
              // button taller instead of cutting it.
              constraints: BoxConstraints(
                minWidth: expand ? double.infinity : 0,
                minHeight: height,
              ),
              decoration: BoxDecoration(
                color: fill,
                gradient: gradient,
                border: border == null ? null : Border.all(color: border),
                borderRadius: radius,
              ),
              child: content,
            ),
          ),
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
    Widget result = Semantics(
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
    // Short design buttons keep their drawn height but at least a 44 px tap
    // area on phones (Activity job buttons use 38x44 directly).
    if (MediaQuery.sizeOf(context).width < 760 && height < 44) {
      result = ToneTapTarget(minSize: 44, child: result);
    }
    return result;
  }
}

/// Press feedback for Screen tone buttons. The fill and scale change over
/// 90 ms on press and settle back over 160 ms on release.
class _TonePressFeedback extends StatefulWidget {
  const _TonePressFeedback({required this.enabled, required this.builder});

  final bool enabled;
  final Widget Function(bool pressed) builder;

  @override
  State<_TonePressFeedback> createState() => _TonePressFeedbackState();
}

class _TonePressFeedbackState extends State<_TonePressFeedback> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!widget.enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: widget.builder(_pressed),
    );
  }
}

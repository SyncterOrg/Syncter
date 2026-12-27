import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import '../app_icons.dart';
import '../surface_card.dart';
import 'halftone_painter.dart';
import 'tone_button.dart';
import 'tone_tokens.dart';

/// How long a [ToneHoldButton] is held before it confirms.
const Duration toneHoldDuration = Duration(milliseconds: 1500);

/// Hold to confirm (design A1), for a loss that no Undo toast can give back.
///
/// The danger fill grows while the pointer, Enter or Space is down, and drains
/// when it is let go early. A screen reader or voice control acts on a plain
/// tap: it announces [label] first, and it cannot hold.
class ToneHoldButton extends StatefulWidget {
  const ToneHoldButton({
    super.key,
    required this.label,
    required this.onConfirmed,
    this.icon,
  });

  /// The action in sentence case, such as `Delete account`. The button paints
  /// `Hold to delete account`.
  final String label;

  /// Fires once, when the button was held for [toneHoldDuration].
  final VoidCallback onConfirmed;

  /// Optional leading glyph name in `assets/icons/ui/`.
  final String? icon;

  @override
  State<ToneHoldButton> createState() => _ToneHoldButtonState();
}

class _ToneHoldButtonState extends State<ToneHoldButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hold =
      AnimationController(
        vsync: this,
        duration: toneHoldDuration,
        reverseDuration: AppMotion.standard,
        // Reduced motion runs a normal controller 20 times faster, which would
        // turn the hold into a tap.
        animationBehavior: AnimationBehavior.preserve,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onConfirmed();
      });

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  void _start() => _hold.forward(from: 0);

  void _stop() {
    if (_hold.status == AnimationStatus.forward) _hold.reverse();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    // A repeat is not a new press: a key still down from the page before must
    // not start the hold.
    if (event is KeyDownEvent) _start();
    if (event is KeyUpEvent) _stop();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onConfirmed,
      excludeSemantics: true,
      child: Focus(
        onKeyEvent: _onKey,
        onFocusChange: (focused) {
          if (!focused) _stop();
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => _start(),
            onTapUp: (_) => _stop(),
            onTapCancel: _stop,
            child: AppFocusRing(
              radius: ToneRadius.control,
              child: CustomPaint(
                painter: HalftonePainter(
                  kind: HalftoneKind.buttonHalo,
                  color: mono.danger,
                  opacity: 0.7,
                  clipRadius: ToneRadius.control,
                  expand: 22,
                  excludeCenter: true,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(ToneRadius.control),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ColoredBox(
                          color: mono.danger.withValues(
                            alpha: dark ? 0.24 : 0.14,
                          ),
                        ),
                      ),
                      _face(mono.ink),
                      Positioned.fill(
                        child: ClipRect(
                          clipper: _HeldPart(_hold),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: toneDangerGradient(mono.danger),
                            ),
                            child: _face(Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The label is drawn twice, in ink and in white over the fill, so it stays
  /// readable on both sides of the moving edge.
  Widget _face(Color color) {
    final label = widget.label;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.icon case final String icon) ...[
              QuietGlyph(icon, size: 16, color: color),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                'Hold to $label'.toUpperCase(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: context.toneButtonLabel.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The left part of the button that the hold has filled.
class _HeldPart extends CustomClipper<Rect> {
  _HeldPart(this.hold) : super(reclip: hold);

  final Animation<double> hold;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * hold.value, size.height);

  @override
  bool shouldReclip(_HeldPart oldClipper) => oldClipper.hold != hold;
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'tone/tone_tokens.dart';

/// A flat content card built from the Screen tone surface language.
///
/// 16 px radius, the tone surface fill and a 1 px translucent hairline edge,
/// no shadow. When [onTap] is provided the card becomes a keyboard- and
/// pointer-operable control:
///
/// * hover: 4% [ColorScheme.onSurface] fill and an edge shift from 8% → 16%
///   (dark) / 32% → 40% (light)
/// * keyboard focus: the same fill plus the shared 2 px [AppFocusRing]
/// * disabled: content dimmed to 45% and interaction removed
///
/// The card does not add a material or an ink ripple; the hairline and the
/// hover fill carry all state. [semanticLabel] is additive to the semantics of
/// [child], so screen readers still announce the card's contents.
class SurfaceCard extends StatefulWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
    this.onTap,
    this.enabled = true,
    this.semanticLabel,
  });

  /// Card contents.
  final Widget child;

  /// Inner padding. Defaults to the DESIGN.md `card-content` value of 24 px.
  final EdgeInsetsGeometry padding;

  /// Makes the card an interactive control. When null the card is static and
  /// never shows hover or focus chrome.
  final VoidCallback? onTap;

  /// Visual and semantic enabled state. A disabled card cannot be tapped or
  /// focused.
  final bool enabled;

  /// Optional accessibility label for the whole card.
  final String? semanticLabel;

  @override
  State<SurfaceCard> createState() => _SurfaceCardState();
}

class _SurfaceCardState extends State<SurfaceCard> {
  bool _hovered = false;
  bool _focused = false;

  bool get _interactive => widget.onTap != null && widget.enabled;

  void _activate() {
    if (!_interactive) return;
    widget.onTap!.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mono = context.mono;
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final highlighted = _interactive && (_hovered || _focused);
    final restingFill = mono.surface;
    final hoverFill = Color.alphaBlend(
      mono.ink.withValues(alpha: 0.04),
      restingFill,
    );
    final fill = highlighted ? hoverFill : restingFill;
    final hoverEdge = Color.alphaBlend(
      mono.ink.withValues(
        alpha: isDark ? AppEdge.hoverDarkAlpha : AppEdge.hoverLightAlpha,
      ),
      // Blend against the resting surface, not the hover fill, so the painted
      // edge lands on the exact 16% / 40% step.
      restingFill,
    );
    final edge = highlighted ? hoverEdge : mono.line;
    final duration = reduceMotion ? Duration.zero : AppMotion.standard;

    return Semantics(
      container: true,
      button: widget.onTap != null,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      onTap: _interactive ? _activate : null,
      child: FocusableActionDetector(
        enabled: _interactive,
        mouseCursor: _interactive
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        shortcuts: _interactive
            ? const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
              }
            : null,
        actions: _interactive
            ? <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    _activate();
                    return null;
                  },
                ),
              }
            : null,
        onShowHoverHighlight: (value) {
          if (_hovered == value) return;
          setState(() => _hovered = value);
        },
        onShowFocusHighlight: (value) {
          if (_focused == value) return;
          setState(() => _focused = value);
        },
        child: AppFocusRing(
          focused: _interactive && _focused,
          radius: ToneRadius.card,
          child: AnimatedOpacity(
            duration: duration,
            curve: AppMotion.standardCurve,
            opacity: widget.enabled ? 1 : 0.45,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: _interactive ? _activate : null,
              child: AnimatedContainer(
                duration: duration,
                curve: AppMotion.standardCurve,
                padding: widget.padding,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(ToneRadius.card),
                  border: Border.all(color: edge),
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A compact [SurfaceCard] for list rows and dense settings surfaces.
///
/// Uses the same 16 px radius, hairline edge, hover fill, focus ring and
/// disabled behavior as [SurfaceCard], with a default padding of
/// `horizontal: 16, vertical: 12` and a standard leading / title / subtitle /
/// trailing row.
class SurfaceTile extends StatelessWidget {
  const SurfaceTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.semanticLabel,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  });

  /// Primary line. Text widgets inherit the theme's `titleMedium` style.
  final Widget title;

  /// Optional secondary line, rendered with `bodySmall` and muted ink.
  final Widget? subtitle;

  /// Optional leading slot (usually an icon).
  final Widget? leading;

  /// Optional trailing slot (metadata, chevron, overflow button).
  final Widget? trailing;

  /// Makes the tile interactive. See [SurfaceCard.onTap].
  final VoidCallback? onTap;

  /// Visual and semantic enabled state.
  final bool enabled;

  /// Optional accessibility label for the whole tile.
  final String? semanticLabel;

  /// Inner padding. Defaults to a dense 16 × 12 row.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = (theme.textTheme.titleMedium ?? const TextStyle())
        .copyWith(color: theme.colorScheme.onSurface);
    final subtitleStyle = (theme.textTheme.bodySmall ?? const TextStyle())
        .copyWith(color: theme.colorScheme.onSurfaceVariant);

    return SurfaceCard(
      onTap: onTap,
      enabled: enabled,
      semanticLabel: semanticLabel,
      padding: padding,
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DefaultTextStyle.merge(style: titleStyle, child: title),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                    style: subtitleStyle,
                    child: subtitle!,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

/// The shared keyboard-focus ring: a 2 px stroke, 2 px outside the child, in
/// [ColorScheme.onSurface].
///
/// It is deliberately a passive painter. A [FocusableActionDetector] owner can
/// pass its highlight state through [focused]; when [focused] is null the ring
/// reads the nearest [Focus] node instead. The ring paints outside the child's
/// bounds, so give it a few pixels of breathing room in tightly clipped
/// parents (the standard 16 px page gutters are plenty).
class AppFocusRing extends StatelessWidget {
  const AppFocusRing({
    super.key,
    required this.child,
    this.focused,
    this.radius = 12,
    this.width = 2,
    this.offset = 2,
    this.color,
  }) : assert(width > 0),
       assert(offset >= 0),
       assert(radius >= 0);

  /// The surface being ringed.
  final Widget child;

  /// Explicit focus state. When null, the nearest [Focus] node is observed.
  final bool? focused;

  /// Corner radius of the child. The ring follows it with the same radius.
  final double radius;

  /// Ring stroke width. 2 px by default.
  final double width;

  /// Gap between the child's edge and the ring. 2 px by default.
  final double offset;

  /// Ring color. Defaults to [ColorScheme.onSurface] so the indicator clears
  /// WCAG 2.4.11 against both monochrome canvases.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final isFocused = focused ?? (Focus.maybeOf(context)?.hasFocus ?? false);
    final ringColor = color ?? Theme.of(context).colorScheme.onSurface;

    return CustomPaint(
      foregroundPainter: isFocused
          ? _AppFocusRingPainter(
              color: ringColor,
              radius: radius,
              width: width,
              offset: offset,
            )
          : null,
      child: child,
    );
  }
}

class _AppFocusRingPainter extends CustomPainter {
  const _AppFocusRingPainter({
    required this.color,
    required this.radius,
    required this.width,
    required this.offset,
  });

  final Color color;
  final double radius;
  final double width;
  final double offset;

  @override
  void paint(Canvas canvas, Size size) {
    // Inflate by the gap plus half the stroke so the visible gap is exactly
    // `offset` and the stroke lives outside the child.
    final inset = offset + width / 2;
    final rect = Rect.fromLTWH(
      -inset,
      -inset,
      size.width + inset * 2,
      size.height + inset * 2,
    );
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(radius + inset),
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _AppFocusRingPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.radius != radius ||
        oldDelegate.width != width ||
        oldDelegate.offset != offset;
  }
}

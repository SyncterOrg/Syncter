import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'halftone_painter.dart';
import 'tone_button.dart';
import 'tone_icon.dart';
import 'tone_illustration.dart';
import 'tone_tokens.dart';

/// Inline status line (design `banner`): a tinted hairline card with a dot-spot
/// icon, a title, an optional body and an optional action.
///
/// Banners never block: they sit in the page flow and are dismissed by the
/// condition they describe, not by the user.
class ToneBanner extends StatelessWidget {
  const ToneBanner({
    super.key,
    required this.role,
    required this.title,
    this.icon = 'triangle-alert',
    this.body,
    this.actionLabel,
    this.onAction,
    this.padding = EdgeInsets.zero,
  });

  /// Role whose accent tints the card and colours the icon.
  final ToneRole role;

  /// First line, 14 / 600.
  final String title;

  /// Icon name in `assets/icons/ui/`.
  final String icon;

  /// Optional second line, 12.5 muted.
  final String? body;

  /// Optional compact action button label.
  final String? actionLabel;

  /// Fires when [actionLabel] is pressed.
  final VoidCallback? onAction;

  /// Extra outer padding around the banner's content.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = role.accent(brightness);
    final tint = accent.withValues(
      alpha: brightness == Brightness.dark ? 0.12 : 0.072,
    );
    final radius = BorderRadius.circular(14);
    final hasBody = body != null;
    final hasAction = actionLabel != null;
    final minHeight = hasBody ? (hasAction ? 84.0 : 72.0) : 52.0;
    // Container's 1 px border adds 2 px around the padding; the design's
    // heights include that inside stroke.
    final vPad = hasBody ? 9.0 : 5.0;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: radius,
      ),
      child: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: tint)),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 90,
            child: IgnorePointer(
              child: CustomPaint(
                painter: HalftonePainter(
                  kind: HalftoneKind.edgeFade,
                  color: accent,
                  opacity: 0.35,
                ),
              ),
            ),
          ),
          Padding(
            padding: padding,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final innerWidth = constraints.maxWidth - 20;
                final available = innerWidth;
                final buttonStyle = context.toneButtonLabel;
                final painter = TextPainter(
                  text: TextSpan(
                    text: actionLabel?.toUpperCase() ?? '',
                    style: buttonStyle,
                  ),
                  textDirection: TextDirection.ltr,
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 1,
                )..layout();
                // 12 px compact padding + the 1 px hairline border each side.
                final naturalAction = painter.width + 14;
                final actionWidth = naturalAction > 88 ? naturalAction : 88.0;
                final stacked =
                    hasAction && actionWidth + 42 + 8 + 72 > available;

                final iconWidget = SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: ToneIcon(icon, size: 25, role: role, color: accent),
                  ),
                );
                final titleBlock = Padding(
                  padding: EdgeInsets.only(top: hasBody ? 5 : 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w600,
                          color: mono.ink,
                        ),
                      ),
                      if (body != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          body!,
                          style: context.toneBody.copyWith(
                            fontSize: 12.5,
                            height: 17 / 12.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
                final action = hasAction
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 88),
                        child: ToneButton(
                          label: actionLabel!,
                          onPressed: onAction,
                          kind: ToneButtonKind.secondary,
                          compact: true,
                          height: 32,
                        ),
                      )
                    : const SizedBox.shrink();

                // A bodyless banner whose title wraps beside its action uses
                // the 76 px design layout (title top 29, action centred).
                if (!hasBody && hasAction) {
                  final titleStyle = TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14,
                    height: 20 / 14,
                    fontWeight: FontWeight.w600,
                    color: mono.ink,
                  );
                  final titleMaxWidth = math.max(
                    0.0,
                    innerWidth - 42 - 8 - actionWidth,
                  );
                  final titlePainter = TextPainter(
                    text: TextSpan(text: title, style: titleStyle),
                    textDirection: TextDirection.ltr,
                    textScaler: MediaQuery.textScalerOf(context),
                  )..layout(maxWidth: titleMaxWidth);
                  final lines = titlePainter.computeLineMetrics().length;
                  if (lines > 1) {
                    final titleHeight = titlePainter.height;
                    final innerHeight = math.max(74.0, 28 + titleHeight + 6);
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(9, 0, 11, 0),
                      child: SizedBox(
                        height: innerHeight,
                        child: Stack(
                          children: [
                            Positioned(
                              left: 0,
                              top: (innerHeight - 36) / 2,
                              child: iconWidget,
                            ),
                            Positioned(
                              left: 42,
                              top: 28,
                              right: actionWidth + 8,
                              child: Text(title, style: titleStyle),
                            ),
                            Positioned(
                              right: 0,
                              top: (innerHeight - 32) / 2,
                              child: action,
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                }

                if (stacked) {
                  return Padding(
                    padding: EdgeInsets.fromLTRB(9, vPad, 11, vPad),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: minHeight - 2 - vPad * 2,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            crossAxisAlignment: hasBody
                                ? CrossAxisAlignment.start
                                : CrossAxisAlignment.center,
                            children: [
                              iconWidget,
                              const SizedBox(width: 6),
                              Expanded(
                                child: Align(
                                  alignment: hasBody
                                      ? Alignment.topLeft
                                      : Alignment.centerLeft,
                                  child: titleBlock,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: action,
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return Padding(
                  padding: EdgeInsets.fromLTRB(9, vPad, 11, vPad),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: minHeight - 2 - vPad * 2,
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: hasBody
                                ? Alignment.topCenter
                                : Alignment.center,
                            child: iconWidget,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Align(
                              alignment: hasBody
                                  ? Alignment.topLeft
                                  : Alignment.centerLeft,
                              child: titleBlock,
                            ),
                          ),
                          if (hasAction) ...[
                            const SizedBox(width: 8),
                            Align(alignment: Alignment.center, child: action),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The shared empty / error / success state (design `empty`): art, title,
/// body, then a primary action and an optional quiet secondary action.
class ToneEmptyState extends StatelessWidget {
  const ToneEmptyState({
    super.key,
    required this.subject,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.secondaryLabel,
    this.onSecondary,
    this.maxArtWidth = 220,
  });

  /// Which illustration scene to draw.
  final ToneIllustrationSubject subject;

  /// 20 / 600, centred.
  final String title;

  /// 13.5 muted, centred.
  final String body;

  /// Primary action label.
  final String? actionLabel;

  /// Fires when [actionLabel] is pressed.
  final VoidCallback? onAction;

  /// Optional leading glyph for the primary action.
  final String? actionIcon;

  /// Quiet text action under the primary one.
  final String? secondaryLabel;

  /// Fires when [secondaryLabel] is pressed.
  final VoidCallback? onSecondary;

  /// Art box width cap; the art shrinks with the column.
  final double maxArtWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : maxArtWidth;
        // Desktop Files-stack designs pass maxArtWidth 320 (desktop empty
        // layout: art 320, 24/600 title, 14 body, 240x48 button). The
        // Backup-stack designs use the phone empty() with art 220 and
        // 20/600 typography, even in a 760 px desktop column.
        final desktop = width >= 420 && maxArtWidth >= 320;
        final rawArtWidth = desktop
            ? 320.0
            : math.min(maxArtWidth.toDouble(), 220.0);
        final artWidth = math.min(rawArtWidth, math.max(0.0, width - 40));
        final titleStyle = desktop
            ? TextStyle(
                fontFamily: 'Inter',
                fontSize: 24,
                height: 30 / 24,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.5,
                color: context.mono.ink,
              )
            : context.toneSheetTitle;
        final bodyStyle = desktop
            ? context.toneBody.copyWith(fontSize: 14, height: 21 / 14)
            : context.toneBody;
        final lineHeight = desktop ? 21.0 : 20.0;
        final bodyWidth = desktop
            ? math.min(width - 240, 640.0).toDouble()
            : math.max(0.0, width - 24.0);
        final charsPerLine = desktop
            ? math.max(1, (bodyWidth / 7.3).floor())
            : math.max(1, (bodyWidth / 7).floor());
        final bodyLines = 1 + body.length ~/ charsPerLine;
        final bodyBlock = Padding(
          padding: desktop
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(
            width: desktop ? bodyWidth : null,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: bodyLines * lineHeight),
              child: Text(body, textAlign: TextAlign.center, style: bodyStyle),
            ),
          ),
        );

        return SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ToneIllustration(subject, size: artWidth),
              SizedBox(height: desktop ? 24 : 16),
              Text(title, textAlign: TextAlign.center, style: titleStyle),
              SizedBox(height: desktop ? 12 : 6),
              bodyBlock,
              if (actionLabel != null) ...[
                SizedBox(height: desktop ? 26 : 20),
                SizedBox(
                  width: desktop ? math.min(width, 240) : math.min(width, 220),
                  child: ToneButton(
                    label: actionLabel!,
                    onPressed: onAction,
                    icon: actionIcon,
                    height: 48,
                    expand: true,
                  ),
                ),
              ],
              if (secondaryLabel != null) ...[
                const SizedBox(height: 4),
                TextButton(
                  onPressed: onSecondary,
                  style: TextButton.styleFrom(
                    foregroundColor: context.mono.muted,
                    textStyle: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13.5,
                      height: 20 / 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                    minimumSize: const Size(48, 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(secondaryLabel!),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

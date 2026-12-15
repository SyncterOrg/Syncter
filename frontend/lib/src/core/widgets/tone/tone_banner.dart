import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'halftone_painter.dart';
import 'tone_button.dart';
import 'tone_icon.dart';
import 'tone_illustration.dart';
import 'tone_tokens.dart';

/// Inline status line (design `banner`): a tinted hairline card with an I3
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
                final available = constraints.maxWidth - 20;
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
                final stacked =
                    hasAction &&
                    (naturalAction > 88
                        ? naturalAction
                        : 88) +
                                42 +
                                8 +
                                72 >
                            available;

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
                        ),
                      )
                    : const SizedBox.shrink();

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
                            action,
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

/// The shared empty / error / success state (design `empty`): H3 art, title,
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
        final artWidth = math.min(maxArtWidth, math.max(0.0, width - 40));

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ToneIllustration(subject, size: artWidth),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: context.toneSheetTitle,
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                body,
                textAlign: TextAlign.center,
                style: context.toneBody,
              ),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 20),
              SizedBox(
                width: math.min(width, 220),
                child: ToneButton(
                  label: actionLabel!,
                  onPressed: onAction,
                  icon: actionIcon,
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
        );
      },
    );
  }
}

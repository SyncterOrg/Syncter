import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_tap_target.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// Files-area pieces that only the version browser and sharing screens use:
/// the created-link card, thumbnails, grid skeleton and the popover menu.

/// Created-link card: selectable URL with a copy affordance.
class ToneLinkBox extends StatelessWidget {
  const ToneLinkBox({super.key, required this.url});

  final String url;

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } on Object {
      if (!context.mounted) return;
      showToneToast(
        context,
        message: 'Could not copy. Select the code and copy it by hand.',
        type: ToneToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      height: 64,
      decoration: BoxDecoration(
        color: mono.surface,
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 16,
            right: 56,
            top: 14,
            bottom: 8,
            child: ClipRect(
              child: SelectableText(
                url,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  height: 18 / 12.5,
                  color: mono.ink,
                ),
              ),
            ),
          ),
          Positioned(
            right: 22,
            top: 22,
            child: ToneTapTarget(
              minSize: 44,
              layoutWidth: 20,
              layoutHeight: 20,
              child: Semantics(
                button: true,
                label: 'Copy link',
                onTap: () => _copy(context),
                excludeSemantics: true,
                child: Tooltip(
                  message: 'Copy link',
                  excludeFromSemantics: true,
                  child: InkWell(
                    onTap: () => _copy(context),
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: QuietGlyph('copy', size: 20, color: mono.muted),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Muted rounded thumbnail: raised fill, halftone dot field and one small
/// glyph (design `_thumb`). An extracted image may replace the glyph.
class ToneThumb extends StatelessWidget {
  const ToneThumb({
    super.key,
    required this.icon,
    this.width = 40,
    this.height = 40,
    this.radius = 10,
    this.image,
    this.glyphColor,
  });

  final String icon;
  final double width;
  final double height;
  final double radius;
  final Widget? image;
  final Color? glyphColor;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final side = math.min(width, height);
    final glyphSize = (side * 0.4).clamp(16.0, 36.0);
    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.raised,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: image != null
          ? image!
          : Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: _ThumbDotPainter(
                    color: mono.faint.withValues(alpha: 0.55),
                  ),
                ),
                Center(
                  child: QuietGlyph(
                    icon,
                    size: glyphSize,
                    color: glyphColor ?? mono.muted,
                  ),
                ),
              ],
            ),
    );
  }
}

class _ThumbDotPainter extends CustomPainter {
  const _ThumbDotPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = 6.0; y < size.height; y += 9) {
      for (var x = 6.0; x < size.width; x += 9) {
        canvas.drawCircle(Offset(x, y), 1.1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ThumbDotPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

/// Grid loading skeleton: raised blocks in a hairline rounded card.
class ToneSkeletonGrid extends StatelessWidget {
  const ToneSkeletonGrid({super.key, this.count = 8, this.aspectRatio = 1.45});

  final int count;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: aspectRatio,
      ),
      itemCount: count,
      itemBuilder: (_, _) => Container(
        decoration: BoxDecoration(
          color: mono.surface,
          border: Border.all(color: mono.line),
          borderRadius: BorderRadius.circular(ToneRadius.card),
        ),
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: mono.raised,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: 96,
              height: 10,
              decoration: BoxDecoration(
                color: mono.raised,
                borderRadius: BorderRadius.circular(5),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: 64,
              height: 8,
              decoration: BoxDecoration(
                color: mono.raised,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One item of the popover menu (design `menu`).
class ToneMenuAction<T> {
  const ToneMenuAction({
    required this.value,
    required this.icon,
    required this.label,
    this.danger = false,
  });

  final T value;
  final String icon;
  final String label;
  final bool danger;
}

/// Popover menu anchored under [anchorContext], no scrim, 240 px wide.
Future<T?> showToneMenu<T>(
  BuildContext context, {
  required BuildContext anchorContext,
  required List<ToneMenuAction<T>> actions,
  double width = 240,
}) async {
  final mono = context.mono;
  final brightness = Theme.of(context).brightness;
  final overlay =
      Overlay.of(context, rootOverlay: true).context.findRenderObject()
          as RenderBox?;
  final anchor = anchorContext.findRenderObject() as RenderBox?;
  final overlaySize = overlay?.size ?? MediaQuery.sizeOf(context);
  Rect rect;
  if (anchor != null && overlay != null && anchor.hasSize) {
    final offset = anchor.localToGlobal(Offset.zero, ancestor: overlay);
    rect = offset & anchor.size;
  } else {
    rect = Rect.fromLTWH(
      overlaySize.width - width - 16,
      overlaySize.height / 2,
      1,
      1,
    );
  }
  final left = (rect.right - width)
      .clamp(16.0, math.max(16.0, overlaySize.width - width - 16))
      .toDouble();
  final top = (rect.bottom + 4)
      .clamp(8.0, math.max(8.0, overlaySize.height - 240))
      .toDouble();
  final selected = await showMenu<T>(
    context: context,
    position: RelativeRect.fromLTRB(
      left,
      top,
      math.max(0.0, overlaySize.width - left - width),
      math.max(0.0, overlaySize.height - top),
    ),
    useRootNavigator: true,
    color: mono.tab,
    surfaceTintColor: Colors.transparent,
    elevation: 12,
    constraints: BoxConstraints.tightFor(width: width),
    menuPadding: const EdgeInsets.symmetric(vertical: 6),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: mono.line),
    ),
    items: [
      for (final action in actions)
        PopupMenuItem<T>(
          value: action.value,
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              QuietGlyph(
                action.icon,
                size: 18,
                color: action.danger
                    ? ToneRole.rose.accent(brightness)
                    : mono.ink,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14.5,
                    height: 20 / 14.5,
                    fontWeight: FontWeight.w400,
                    color: action.danger
                        ? ToneRole.rose.accent(brightness)
                        : mono.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
  return selected;
}

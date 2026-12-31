import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../quiet_ui.dart';
import 'tone_link.dart';
import 'tone_tokens.dart';

/// How far a header action may move past the 1200 px page: [outset], or less in
/// a window that ends before that. The page starts at 120 px and keeps 24 px free.
double toneEdgeOutset(BuildContext context, double outset) =>
    (MediaQuery.sizeOf(context).width - 1344).clamp(0.0, outset);

/// Pushed-screen header: right-aligned back affordance above the title, one
/// optional muted line, optional trailing actions.
class TonePushedHeader extends StatelessWidget {
  const TonePushedHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.trailing,
    this.wideEdgeOutset = 0,
    this.wideBackAbove = false,
    this.wideSubtitleGap = 10,
    this.wideTitleSize = 30,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final Widget? trailing;

  /// On desktop, push the trailing actions further right than the content
  /// column where the design draws them on the window edge, as far as the
  /// window has room.
  final double wideEdgeOutset;

  /// On desktop, draw the back arrow above the title (the Account/security
  /// designs) instead of inline with it.
  final bool wideBackAbove;

  /// Gap between the wide title line and its subtitle (designs use 10 for a
  /// 46 px title-top offset, and 4 for the 40 px Backup-stack headers).
  final double wideSubtitleGap;

  /// Desktop pushed title size: 30 on the Backup/Settings stack, 32 on the
  /// Files/sharing/connect designs.
  final double wideTitleSize;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final titleBlock = Semantics(
      header: true,
      child: Text(
        title,
        style: wide
            ? context.tonePushedTitle.copyWith(
                fontSize: wideTitleSize,
                height: 36 / wideTitleSize,
                letterSpacing: -1.0,
              )
            : context.tonePushedTitle,
      ),
    );
    final subtitleBlock = subtitle == null
        ? null
        : Padding(
            padding: EdgeInsets.only(top: wide ? wideSubtitleGap : 8),
            child: Text(
              subtitle!,
              style: context.toneBody.copyWith(
                // The desktop designs set the header line at 13 px, the phone
                // designs at 13.5 px.
                fontSize: wide ? 13 : 13.5,
                color: mono.muted,
              ),
            ),
          );
    if (wide) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final actions = <Widget>[
            if (trailing != null)
              Padding(
                padding: EdgeInsets.only(
                  left: 8,
                  top: trailing is ToneLink ? 4 : 0,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.max(0, constraints.maxWidth * 0.6),
                  ),
                  child: trailing!,
                ),
              ),
            if (onBack != null)
              Transform.translate(
                offset: Offset(0, wideBackAbove ? -44 : -8),
                child: QuietBackRow(onBack: onBack!),
              ),
          ];
          Widget right = Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: actions,
          );
          if (wideEdgeOutset != 0) {
            right = Transform.translate(
              offset: Offset(toneEdgeOutset(context, wideEdgeOutset), 0),
              child: right,
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleBlock,
                    if (subtitleBlock != null) subtitleBlock,
                  ],
                ),
              ),
              right,
            ],
          );
        },
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onBack != null)
          Row(
            children: [
              const Spacer(),
              // The phone designs (`nested_head`) draw the arrow box exactly
              // 48 px above the title; QuietBackRow centres its glyph in the
              // 48 px target, so lift the target to land the glyph on the
              // design's line. The layout size does not move: the title stays
              // 48 px below the row.
              Transform.translate(
                offset: const Offset(0, -16),
                child: QuietBackRow(onBack: onBack!),
              ),
            ],
          ),
        if (trailing != null)
          LayoutBuilder(
            builder: (context, constraints) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleBlock,
                      if (subtitleBlock != null) subtitleBlock,
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.max(0, constraints.maxWidth * 0.6),
                    ),
                    child: trailing!,
                  ),
                ),
              ],
            ),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [titleBlock, if (subtitleBlock != null) subtitleBlock],
          ),
      ],
    );
  }
}

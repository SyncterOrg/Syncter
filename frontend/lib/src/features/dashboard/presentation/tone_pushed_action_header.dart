import 'package:flutter/material.dart';

import '../../../core/widgets/tone/tone_pushed_header.dart';

/// Pushed header with an optional action (Manage, Delete N, Other backup).
///
/// On wide screens and normal phone widths the action sits inline at the
/// title's right edge, as the designs draw it. When the width or text scale
/// would squeeze the title, the action moves to a right-aligned row below the
/// title block so neither label is cut off.
class TonePushedActionHeader extends StatelessWidget {
  const TonePushedActionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.action,
    this.wideEdgeOutset = 0,
    this.wideSubtitleGap = 10,
    this.wideTitleSize = 30,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final Widget? action;
  final double wideEdgeOutset;
  final double wideSubtitleGap;
  final double wideTitleSize;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final inline = media.size.width >= 360 * scale;
    if (action == null || inline) {
      return TonePushedHeader(
        title: title,
        subtitle: subtitle,
        onBack: onBack,
        trailing: action,
        wideEdgeOutset: wideEdgeOutset,
        wideSubtitleGap: wideSubtitleGap,
        wideTitleSize: wideTitleSize,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TonePushedHeader(
          title: title,
          subtitle: subtitle,
          onBack: onBack,
          wideEdgeOutset: wideEdgeOutset,
          wideSubtitleGap: wideSubtitleGap,
          wideTitleSize: wideTitleSize,
        ),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerRight, child: action),
      ],
    );
  }
}

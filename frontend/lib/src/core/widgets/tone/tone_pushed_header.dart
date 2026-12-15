import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../quiet_ui.dart';
import 'tone_tokens.dart';

/// Pushed-screen header: right-aligned back affordance above the title, one
/// optional muted line, optional trailing actions.
class TonePushedHeader extends StatelessWidget {
  const TonePushedHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final titleBlock = Semantics(
      header: true,
      child: Text(title, style: context.tonePushedTitle),
    );
    final subtitleBlock = subtitle == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              subtitle!,
              style: context.toneBody.copyWith(
                fontSize: 13.5,
                color: mono.muted,
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onBack != null)
          Row(
            children: [
              const Spacer(),
              QuietBackRow(onBack: onBack!),
            ],
          ),
        if (trailing != null)
          Row(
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
                child: trailing!,
              ),
            ],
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

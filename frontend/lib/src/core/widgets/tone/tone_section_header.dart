import 'package:flutter/material.dart';

import 'tone_link.dart';
import 'tone_tokens.dart';

/// Section caption in the Screen tone style: uppercase mono 10.5 / 1.6,
/// optionally with a right-hand text action (design `section` / `cap`).
class ToneSectionHeader extends StatelessWidget {
  const ToneSectionHeader(
    this.label, {
    super.key,
    this.actionLabel,
    this.onAction,
    this.actionColor,
  });

  final String label;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Color? actionColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(label.toUpperCase(), style: context.toneSectionLabel),
          ),
        ),
        if (actionLabel != null)
          Transform.translate(
            offset: const Offset(0, -2),
            child: ToneLink(
              label: actionLabel!,
              onTap: onAction,
              color: actionColor,
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              padding: EdgeInsets.zero,
            ),
          ),
      ],
    );
  }
}

/// Caption with the 8 px gap below it that grouped forms use.
class ToneSectionLabel extends StatelessWidget {
  const ToneSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ToneSectionHeader(text),
    );
  }
}

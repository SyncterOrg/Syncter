import 'package:flutter/material.dart';

import 'tone_section_header.dart';

/// One desktop sidebar block: a caps mono section caption (with an optional
/// right-hand action), an 8 px gap, then the block's card or rows.
class ToneSidebarSection extends StatelessWidget {
  const ToneSidebarSection({
    super.key,
    required this.title,
    required this.child,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneSectionHeader(title, actionLabel: actionLabel, onAction: onAction),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

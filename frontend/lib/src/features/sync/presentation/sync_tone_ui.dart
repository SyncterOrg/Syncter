import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Compact fact row (38 px): quiet label left, value right. Local to the sync
/// detail panes; the shared label/value row is `ToneValueRow`.
class SyncFactRow extends StatelessWidget {
  const SyncFactRow({
    super.key,
    required this.label,
    required this.value,
    this.height = 38,
  });

  final String label;
  final String value;
  final double height;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      constraints: BoxConstraints(minHeight: height),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 134,
            child: Text(
              label,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12.5,
                height: 17 / 12.5,
                color: mono.muted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13,
                height: 18 / 13,
                color: mono.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

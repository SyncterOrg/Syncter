import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Compact fact row (38 px): quiet label left, value right. Local to the sync
/// detail panes; the shared label/value row is `ToneValueRow`.
class SyncFactRow extends StatelessWidget {
  const SyncFactRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      constraints: const BoxConstraints(minHeight: 38),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12.5,
              height: 17 / 12.5,
              color: mono.muted,
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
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

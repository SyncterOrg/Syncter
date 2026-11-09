import 'package:flutter/material.dart';

import '../../../core/widgets/quiet_ui.dart';

/// One inline status line for vault screens. Errors are announced to screen
/// readers; success notes stay quiet.
class VaultMessage extends StatelessWidget {
  const VaultMessage({super.key, required this.message, this.isError = false});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      message,
      style: context.quietBodySm.copyWith(
        color: isError
            ? Theme.of(context).colorScheme.error
            : context.quietMuted,
      ),
    );

    if (!isError) return text;

    return Semantics(liveRegion: true, container: true, child: text);
  }
}

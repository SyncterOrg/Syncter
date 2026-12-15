import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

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
      style: isError
          ? TextStyle(
              fontFamily: 'Inter',
              fontSize: 13.5,
              height: 19 / 13.5,
              fontWeight: FontWeight.w400,
              color: context.mono.danger,
            )
          : context.toneBody,
    );

    if (!isError) return text;

    return Semantics(liveRegion: true, container: true, child: text);
  }
}

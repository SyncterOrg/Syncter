import 'package:flutter/material.dart';

import '../widgets/tone/tone_button.dart';
import '../widgets/tone/tone_sheet.dart';
import '../widgets/tone/tone_tokens.dart';
import 'desktop_shell.dart';

/// "A backup is running" (BG-2). Quit anyway returns true; Keep running, or
/// dismissing the sheet, returns false.
Future<bool> showQuitQuestion(BuildContext context, RunningWork work) async {
  final result = await showToneSheet<bool>(
    context,
    title: work.headline,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(work.body, style: sheetContext.toneBody),
        const SizedBox(height: 24),
        ToneButton(
          label: 'Keep running',
          onPressed: () => Navigator.of(sheetContext).pop(false),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Quit anyway',
          kind: ToneButtonKind.secondary,
          onPressed: () => Navigator.of(sheetContext).pop(true),
        ),
      ],
    ),
  );
  return result ?? false;
}

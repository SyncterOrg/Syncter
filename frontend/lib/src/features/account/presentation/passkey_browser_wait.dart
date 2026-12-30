import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/passkey_platform_base.dart';

abstract final class PasskeyBrowserKeys {
  static const again = ValueKey('account.passkey.browser.again');
  static const cancel = ValueKey('account.passkey.browser.cancel');
}

/// Runs a passkey prompt. While it waits for the person's browser, a sheet says
/// so and has the Cancel that a browser cannot report.
Future<T> withPasskeyPrompt<T>(
  BuildContext context,
  Future<T> Function(PasskeyAbort abort) run,
) async {
  final abort = PasskeyAbort();
  var open = false;
  void show() {
    if (abort.reopenBrowser.value == null || open || !context.mounted) return;
    open = true;
    unawaited(
      showToneSheet<bool>(
        context,
        barrierDismissible: false,
        builder: (_) => _WaitSheet(abort),
      ).whenComplete(() => open = false),
    );
  }

  abort.reopenBrowser.addListener(show);
  try {
    return await run(abort);
  } finally {
    abort.reopenBrowser.removeListener(show);
  }
}

/// Closes itself when the browser answered.
class _WaitSheet extends StatefulWidget {
  const _WaitSheet(this.abort);

  final PasskeyAbort abort;

  @override
  State<_WaitSheet> createState() => _WaitSheetState();
}

class _WaitSheetState extends State<_WaitSheet> {
  @override
  void initState() {
    super.initState();
    widget.abort.reopenBrowser.addListener(_check);
    // The browser may have failed to open before this was built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    widget.abort.reopenBrowser.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (!mounted || widget.abort.reopenBrowser.value != null) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    // Another sheet can be on top, such as a sign-in to approve.
    if (route.isCurrent) {
      Navigator.of(context).pop(true);
    } else {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (_, answered) {
      if (answered == null) widget.abort.abort();
    },
    child: PasskeyBrowserWait(
      reopen: widget.abort.reopenBrowser.value,
      onCancel: () => Navigator.of(context).pop(),
    ),
  );
}

/// Says that the browser has the passkey prompt.
class PasskeyBrowserWait extends StatelessWidget {
  const PasskeyBrowserWait({
    super.key,
    required this.reopen,
    required this.onCancel,
  });

  final Future<bool> Function()? reopen;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Continue in your browser', style: context.toneSheetTitle),
        const SizedBox(height: 4),
        Text(
          'Use your passkey on the page that opened. Syncter goes on by itself.',
          style: context.toneBody,
        ),
        const SizedBox(height: 24),
        ToneButton(
          key: PasskeyBrowserKeys.again,
          label: 'Open the page again',
          kind: ToneButtonKind.secondary,
          expand: true,
          onPressed: reopen == null ? null : () => unawaited(reopen!()),
        ),
        const SizedBox(height: 16),
        Center(
          child: ToneLink(
            key: PasskeyBrowserKeys.cancel,
            label: 'Cancel',
            onTap: onCancel,
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

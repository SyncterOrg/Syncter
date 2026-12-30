import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/passkey_platform_base.dart';

abstract final class PasskeyWaitKeys {
  static const again = ValueKey('account.passkey.wait.again');
  static const pin = ValueKey('account.passkey.wait.pin');
  static const sendPin = ValueKey('account.passkey.wait.send-pin');
  static const cancel = ValueKey('account.passkey.wait.cancel');
}

/// Runs a passkey prompt. While it waits for something that the system does not
/// show, a sheet says what, and has a Cancel.
Future<T> withPasskeyPrompt<T>(
  BuildContext context,
  Future<T> Function(PasskeyAbort abort) run,
) async {
  final abort = PasskeyAbort();
  var open = false;
  void show() {
    if (abort.waiting.value == null || open || !context.mounted) return;
    open = true;
    unawaited(
      showToneSheet<bool>(
        context,
        barrierDismissible: false,
        builder: (_) => _WaitSheet(abort),
      ).whenComplete(() => open = false),
    );
  }

  abort.waiting.addListener(show);
  try {
    return await run(abort);
  } finally {
    abort.waiting.removeListener(show);
  }
}

/// Closes itself when the prompt ended.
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
    widget.abort.waiting.addListener(_check);
    // It may have ended before this was built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    widget.abort.waiting.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (!mounted || widget.abort.waiting.value != null) return;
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
    child: PasskeyWaitView(
      widget.abort,
      onCancel: () => Navigator.of(context).pop(),
    ),
  );
}

/// Says what the prompt of [abort] waits for.
class PasskeyWaitView extends StatelessWidget {
  const PasskeyWaitView(this.abort, {super.key, required this.onCancel});

  final PasskeyAbort abort;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: abort.waiting,
    builder: (context, wait, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...switch (wait) {
          BrowserWait(:final reopen) => [
            ..._words(
              context,
              'Continue in your browser',
              'Use your passkey on the page that opened. Syncter goes on by '
                  'itself.',
            ),
            const SizedBox(height: 24),
            ToneButton(
              key: PasskeyWaitKeys.again,
              label: 'Open the page again',
              kind: ToneButtonKind.secondary,
              expand: true,
              onPressed: () => unawaited(reopen()),
            ),
          ],
          PinWait() => [
            ..._words(
              context,
              'Enter the PIN of your security key',
              'It is the PIN you chose for this key.',
            ),
            const SizedBox(height: 24),
            // A new field for each try.
            _PinForm(wait, key: ObjectKey(wait)),
          ],
          TouchWait(:final again) => _words(
            context,
            again ? 'Touch it once more' : 'Touch your security key',
            again
                ? 'So this key can also open your backups.'
                : 'Its light blinks while it waits.',
          ),
          null => const <Widget>[],
        },
        const SizedBox(height: 16),
        Center(
          child: ToneLink(
            key: PasskeyWaitKeys.cancel,
            label: 'Cancel',
            onTap: onCancel,
          ),
        ),
        const SizedBox(height: 12),
      ],
    ),
  );

  List<Widget> _words(BuildContext context, String title, String text) => [
    Text(title, style: context.toneSheetTitle),
    const SizedBox(height: 4),
    Text(text, style: context.toneBody),
  ];
}

class _PinForm extends StatefulWidget {
  const _PinForm(this.wait, {super.key});

  final PinWait wait;

  @override
  State<_PinForm> createState() => _PinFormState();
}

class _PinFormState extends State<_PinForm> {
  final _pin = TextEditingController();

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _send() {
    if (_pin.text.isNotEmpty) widget.wait.answer(_pin.text);
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.wait.triesLeft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: PasskeyWaitKeys.pin,
          controller: _pin,
          label: 'PIN',
          obscureText: true,
          autofocus: true,
          errorText: switch (left) {
            null => null,
            1 => 'That PIN is wrong. One try left.',
            _ => 'That PIN is wrong. $left tries left.',
          },
          onFieldSubmitted: (_) => _send(),
        ),
        const SizedBox(height: 16),
        ToneButton(
          key: PasskeyWaitKeys.sendPin,
          label: 'Continue',
          expand: true,
          onPressed: _send,
        ),
      ],
    );
  }
}

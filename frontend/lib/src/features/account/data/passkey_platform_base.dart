import 'package:flutter/foundation.dart';

/// The platform's passkey prompt. The screens call this interface; the web
/// build answers through the browser's WebAuthn API, phones and the Mac through
/// their system prompt, and other computers through a page in the browser.
abstract interface class PasskeyPlatform {
  /// The prompt in the person's browser, when this one is another. A passkey
  /// that only the browser keeps works there.
  PasskeyPlatform? get browser;

  /// Shows the prompt that makes a passkey. Answers the WebAuthn credential as
  /// JSON for the engine, or null when [abort] fired or the person cancelled.
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  );

  /// Shows the prompt that uses a passkey. Same answer as [register].
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  );
}

/// What a prompt waits for, when the system does not show it.
sealed class PasskeyWait {
  const PasskeyWait();
}

/// The page in the person's browser. A browser does not say when somebody closes
/// its page. [reopen] opens it again.
final class BrowserWait extends PasskeyWait {
  const BrowserWait(this.reopen);

  final Future<bool> Function() reopen;
}

/// The PIN of a security key. [triesLeft] is set after a wrong one.
final class PinWait extends PasskeyWait {
  const PinWait(this.answer, {this.triesLeft});

  final void Function(String pin) answer;
  final int? triesLeft;
}

/// A touch of a security key. A new key needs it [again], to open backups too.
final class TouchWait extends PasskeyWait {
  const TouchWait({this.again = false});

  final bool again;
}

/// Lets a screen cancel a prompt that is open. The prompt listens with
/// [onAbort]; a listener added after the abort runs at once.
class PasskeyAbort {
  final List<void Function()> _listeners = [];
  bool _aborted = false;

  /// What the app's own screen must show while the prompt waits, with a way to
  /// cancel. Null while the system shows the prompt.
  final waiting = ValueNotifier<PasskeyWait?>(null);

  bool get aborted => _aborted;

  void abort() {
    if (_aborted) return;
    _aborted = true;
    for (final listener in _listeners) {
      listener();
    }
    _listeners.clear();
  }

  void onAbort(void Function() listener) {
    if (_aborted) {
      listener();
      return;
    }
    _listeners.add(listener);
  }
}

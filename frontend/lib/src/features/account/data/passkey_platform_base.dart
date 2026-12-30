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

/// Lets a screen cancel a prompt that is open. The prompt listens with
/// [onAbort]; a listener added after the abort runs at once.
class PasskeyAbort {
  final List<void Function()> _listeners = [];
  bool _aborted = false;

  /// Set while the prompt waits for the person's browser: opens the page again.
  /// A browser does not say that its page was closed, so the screen then shows a
  /// way to cancel.
  final reopenBrowser = ValueNotifier<Future<bool> Function()?>(null);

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

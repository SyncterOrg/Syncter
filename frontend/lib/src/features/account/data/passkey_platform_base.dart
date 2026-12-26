/// The platform's passkey prompt. The screens call this interface; the web
/// build answers through the browser's WebAuthn API and phones through their
/// system prompt. Computers have none yet.
abstract interface class PasskeyPlatform {
  /// Whether this build can show the prompt.
  bool get supported;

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

/// Used where no prompt exists. The screens hide the add and use actions there.
final class UnsupportedPasskeyPlatform implements PasskeyPlatform {
  const UnsupportedPasskeyPlatform();

  @override
  bool get supported => false;

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) {
    throw UnsupportedError('No passkey prompt on this platform.');
  }

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) {
    throw UnsupportedError('No passkey prompt on this platform.');
  }
}

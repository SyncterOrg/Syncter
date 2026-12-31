import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/platform/sign_in_sheet.dart';
import '../data/engine_account.dart';

/// How the browser's answer reaches the app and how the provider page opens.
/// Each platform supplies one; the controller holds the sign-in rules.
abstract interface class BrowserSignInTransport {
  /// Called in the tap, before any wait. The web opens its window here, so the
  /// browser allows it. The result goes to [open]; null means no window.
  Object? beginTap();

  /// Starts listening for the browser's answer and returns the return address
  /// the engine must use. [onAnswer] gets the address with `code` or `error`.
  Future<String> listen(void Function(Uri answer) onAnswer);

  /// Opens [url] in [handle] (web) or the system browser. False when the
  /// browser blocked the window. Throws [BrowserSignInClosed] when the person
  /// closed the page.
  Future<bool> open(String url, Object? handle);

  /// Stops listening and closes what [listen] and [open] started.
  Future<void> close();
}

/// The person closed the sign-in page, which counts as Cancel.
class BrowserSignInClosed implements Exception {
  const BrowserSignInClosed();
}

enum BrowserSignInPhase { idle, waiting, finishing }

/// A finished browser sign-in. [emailCodeNeeded] is set when the account keys
/// wait for the email code, as for a social address the provider did not
/// verify.
class BrowserSignInOutcome {
  const BrowserSignInOutcome({
    required this.step,
    this.emailCodeNeeded = false,
  });

  final AccountSignInStep step;
  final bool emailCodeNeeded;
}

/// Runs one browser sign-in at a time. [start] completes with the outcome, or
/// with null when the person cancelled or a newer start replaced it. A failed
/// start or finish completes with an [FfiException] carrying the text to show.
///
/// The browser answers only while a sign-in is waiting. An answer with no
/// sign-in in progress, or from an older attempt, is ignored.
class BrowserSignInController {
  BrowserSignInController({required this.account, required this.transport});

  final EngineAccount account;
  final BrowserSignInTransport transport;

  /// Text for a refused answer that keeps the sign-in open, so the person can
  /// try again in the browser. Null when there is nothing to show.
  final ValueNotifier<String?> notice = ValueNotifier<String?>(null);

  BrowserSignInPhase _phase = BrowserSignInPhase.idle;
  int _attempt = 0;
  Completer<BrowserSignInOutcome?>? _pending;

  BrowserSignInPhase get phase => _phase;

  /// Codes the engine answers with while its sign-in stays open.
  static const _keptOpen = {
    'sso_state_invalid',
    'social_state_invalid',
    'device_limit_reached',
    'web_app_blocked',
    'email_unconfirmed',
    'network_error',
    'provider_unavailable',
    'sso_provider_unavailable',
  };

  Future<BrowserSignInOutcome?> start({required String method, String? email}) {
    final address = email?.trim() ?? '';
    if (method == 'company' && address.isEmpty) {
      return Future.error(const FfiException('Enter your work email.'));
    }
    final attempt = ++_attempt;
    _finish(null);
    final pending = Completer<BrowserSignInOutcome?>();
    _pending = pending;
    _phase = BrowserSignInPhase.waiting;
    notice.value = null;
    // Before any await: the web opens its window inside the tap.
    final handle = transport.beginTap();
    unawaited(_begin(attempt, method, company: address, handle: handle));
    return pending.future;
  }

  Future<void> _begin(
    int attempt,
    String method, {
    required String company,
    required Object? handle,
  }) async {
    try {
      final returnTo = await transport.listen(
        (answer) => unawaited(_onAnswer(attempt, answer)),
      );
      final url = await account.browserSignInStart(
        method: method,
        email: method == 'company' ? company : null,
        returnTo: returnTo,
      );
      if (attempt != _attempt) return;
      final opened = await transport.open(url, handle);
      if (attempt != _attempt) return;
      if (!opened) {
        throw const FfiException(
          'Your browser blocked the sign-in window. Allow it and try again.',
        );
      }
    } on BrowserSignInClosed {
      if (attempt == _attempt) await cancel();
    } on Object catch (error) {
      debugPrint('[BrowserSignInController] start failed: $error');
      if (attempt != _attempt) return;
      await _forget();
      await _end();
      _fail(error);
    }
  }

  Future<void> _onAnswer(int attempt, Uri answer) async {
    if (attempt != _attempt || _phase != BrowserSignInPhase.waiting) {
      debugPrint('[BrowserSignInController] answer ignored');
      return;
    }
    final code = answer.queryParameters['code'];
    final error = answer.queryParameters['error'];
    if (code == null && error == null) return;
    _phase = BrowserSignInPhase.finishing;
    notice.value = null;
    try {
      final step = await account.browserSignInFinish(
        code: code,
        error: code == null ? error : null,
      );
      if (attempt != _attempt) return;
      final outcome = await _outcome(step);
      if (attempt != _attempt) return;
      await _end();
      _finish(outcome);
    } on Object catch (finishError) {
      debugPrint('[BrowserSignInController] finish failed: $finishError');
      if (attempt != _attempt) return;
      await _afterFailedFinish(attempt, finishError);
    }
  }

  /// A failed finish may still have signed the device in. The status decides,
  /// after one unlock.
  Future<void> _afterFailedFinish(int attempt, Object error) async {
    try {
      final status = await account.status();
      if (attempt != _attempt) return;
      if (status.signedIn) {
        final open = await account.unlock();
        final outcome = BrowserSignInOutcome(
          step: AccountSignInStep(
            mfaRequired: false,
            methods: const [],
            bundleOpen: open,
            backupsMoved: 0,
          ),
        );
        if (attempt != _attempt) return;
        await _end();
        _finish(outcome);
        return;
      }
    } on Object catch (statusError) {
      debugPrint('[BrowserSignInController] status failed: $statusError');
    }
    if (error is FfiException && _keptOpen.contains(error.code)) {
      if (!hasSignInSheet) {
        _phase = BrowserSignInPhase.waiting;
        notice.value = error.message;
        return;
      }
      // The sheet is gone, so no second answer can come.
      await _forget();
    }
    await _end();
    _fail(error);
  }

  /// Keys still to open decide the next step: an unverified address needs its
  /// email code, a verified one does not.
  Future<BrowserSignInOutcome> _outcome(AccountSignInStep step) async {
    if (step.mfaRequired || step.bundleOpen || step.recoveryKey != null) {
      return BrowserSignInOutcome(step: step);
    }
    final status = await account.status();
    return BrowserSignInOutcome(
      step: step,
      emailCodeNeeded: !status.emailVerified,
    );
  }

  /// The person pressed Cancel: the engine forgets the sign-in and its keys.
  Future<void> cancel() async {
    if (_phase == BrowserSignInPhase.idle) return;
    _attempt++;
    await _forget();
    await _end();
    _finish(null);
  }

  Future<void> _forget() async {
    try {
      await account.browserSignInCancel();
    } on Object catch (error) {
      debugPrint('[BrowserSignInController] cancel failed: $error');
    }
  }

  Future<void> _end() async {
    _phase = BrowserSignInPhase.idle;
    notice.value = null;
    await transport.close();
  }

  /// Completes the waiting [start] once and lets go of it, so a later try never
  /// meets the answer of an earlier one.
  void _finish(BrowserSignInOutcome? outcome) {
    final pending = _pending;
    _pending = null;
    pending?.complete(outcome);
  }

  void _fail(Object error) {
    final pending = _pending;
    _pending = null;
    pending?.completeError(error);
  }

  /// Ends the screen's sign-in: the browser flow is forgotten.
  Future<void> dispose() async {
    await cancel();
    notice.dispose();
  }
}

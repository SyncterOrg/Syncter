import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:nativeapi/nativeapi.dart' show WindowManager;

import '../../../core/ffi/repository.dart' show FfiException;
import 'passkey_platform_base.dart';
import 'windows_webauthn.dart';

/// The passkey prompt of Windows: Windows Hello, a phone or a security key. It
/// calls `webauthn.dll`, as browsers do, so it works with any server.
final class WindowsPasskeyPlatform implements PasskeyPlatform {
  WindowsPasskeyPlatform(this.browser);

  /// Takes over on a Windows that cannot give the output that opens keys.
  @override
  final PasskeyPlatform browser;

  /// The first version that says whether a new passkey can open keys.
  static const _neededVersion = 6;

  late final _hasPrompt = (WebAuthn.load()?.version ?? 0) >= _neededVersion;

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _hasPrompt
      ? _prompt(options, abort, create: true)
      : browser.register(options, abort);

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _hasPrompt
      ? _prompt(options, abort, create: false)
      : browser.authenticate(options, abort);

  Future<Map<String, dynamic>?> _prompt(
    Map<String, dynamic> options,
    PasskeyAbort abort, {
    required bool create,
  }) async {
    if (abort.aborted) return null;
    final webauthn = WebAuthn.load()!;
    final cancelId = calloc<Uint8>(16);
    var open = webauthn.newCancelId(cancelId) == 0;
    final answer =
        _show(
          options['publicKey'] as Map<String, dynamic>? ?? options,
          create,
          WindowManager.instance.getCurrent()?.nativeObject.address ?? 0,
          open ? cancelId.address : 0,
        ).whenComplete(() {
          open = false;
          calloc.free(cancelId);
        });
    // Windows can take long to close its prompt. The app does not wait for that.
    final aborted = Completer<Map<String, dynamic>?>();
    abort.onAbort(() {
      if (open) webauthn.cancel(cancelId);
      aborted.complete();
    });
    try {
      return await Future.any([answer, aborted.future]);
    } on WebAuthnError catch (error) {
      // Closed, or it took too long.
      if (abort.aborted || error.name == 'NotAllowedError') return null;
      debugPrint('[Passkey] $error');
      throw FfiException(
        'The passkey prompt failed.',
        code: error.name == 'InvalidStateError'
            ? 'passkey_exists'
            : 'passkey_prompt_failed',
      );
    }
  }

  /// The call blocks until the person answered, so it has its own isolate.
  /// Static, because a closure here must not take [WebAuthn] along.
  static Future<Map<String, dynamic>> _show(
    Map<String, dynamic> options,
    bool create,
    int window,
    int cancelId,
  ) => Isolate.run(() {
    final webauthn = WebAuthn.load()!;
    return (create ? webauthn.create : webauthn.get)(
      options,
      Pointer.fromAddress(window),
      Pointer.fromAddress(cancelId),
    );
  });
}

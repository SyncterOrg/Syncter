import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import 'linux_fido2.dart';
import 'passkey_platform_base.dart';

/// Linux has no passkey prompt. A USB security key that is plugged in works
/// inside the app; everything else is in the browser.
final class LinuxPasskeyPlatform implements PasskeyPlatform {
  LinuxPasskeyPlatform(this.browser, {SecurityKeys? keys})
    : _keys = keys ?? SecurityKeys();

  @override
  final PasskeyPlatform browser;
  final SecurityKeys _keys;

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) async {
    final request = options['publicKey'] as Map<String, dynamic>? ?? options;
    final selection = request['authenticatorSelection'] as Map?;
    final key = selection?['authenticatorAttachment'] == 'cross-platform'
        ? await _keys.find(request, create: true)
        : null;
    if (key == null) return browser.register(options, abort);
    return _prompt(abort, key, (pin) async {
      final made = await _keys.ask(key, request, pin, abort);
      final prf = (made['clientExtensionResults'] as Map)['prf'] as Map;
      if (prf['enabled'] != true || abort.aborted) return made;
      // A key gives the output that opens backups only when it is used. Doing
      // that here saves asking for the PIN again.
      abort.waiting.value = const TouchWait(again: true);
      try {
        final used = await _keys.ask(
          (path: key.path, hasPin: key.hasPin, id: made['id'] as String),
          {
            'rpId': (request['rp'] as Map)['id'],
            'challenge': request['challenge'],
            'extensions': request['extensions'],
          },
          pin,
          abort,
        );
        made['clientExtensionResults'] = used['clientExtensionResults'];
      } on SecurityKeyError catch (error) {
        // It stays a second step for signing in. The app says so.
        debugPrint('[Passkey] no key output: $error');
        made['clientExtensionResults'] = {
          'prf': {'enabled': false},
        };
      }
      return made;
    });
  }

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) async {
    final request = options['publicKey'] as Map<String, dynamic>? ?? options;
    final key = await _keys.find(request, create: false);
    if (key == null) return browser.authenticate(options, abort);
    return _prompt(abort, key, (pin) => _keys.ask(key, request, pin, abort));
  }

  /// Asks for the PIN when the key has one, then for a touch.
  Future<Map<String, dynamic>?> _prompt(
    PasskeyAbort abort,
    SecurityKey key,
    Future<Map<String, dynamic>> Function(String? pin) run,
  ) async {
    int? triesLeft;
    try {
      while (true) {
        // shortcut: a key with a fingerprint reader is asked for its PIN too.
        // Ask for the finger when somebody has such a key to test with.
        final pin = key.hasPin ? await _askPin(abort, triesLeft) : null;
        if (abort.aborted) return null;
        abort.waiting.value = const TouchWait();
        try {
          final answer = await run(pin);
          return abort.aborted ? null : answer;
        } on SecurityKeyError catch (error) {
          if (abort.aborted) return null;
          switch (error.code) {
            case SecurityKeyError.wrongPin:
              triesLeft = await _keys.triesLeft(key);
            case SecurityKeyError.cancelled ||
                SecurityKeyError.noTouch ||
                SecurityKeyError.timeout:
              return null;
            default:
              debugPrint('[Passkey] $error');
              throw FfiException(
                'The passkey prompt failed.',
                code: switch (error.code) {
                  SecurityKeyError.excluded => 'passkey_exists',
                  SecurityKeyError.pinPaused => 'security_key_paused',
                  SecurityKeyError.pinBlocked => 'security_key_blocked',
                  _ => 'passkey_prompt_failed',
                },
              );
          }
        }
      }
    } finally {
      abort.waiting.value = null;
    }
  }

  Future<String?> _askPin(PasskeyAbort abort, int? triesLeft) {
    final answer = Completer<String?>();
    void done(String? pin) {
      if (!answer.isCompleted) answer.complete(pin);
    }

    abort.onAbort(() => done(null));
    abort.waiting.value = PinWait(done, triesLeft: triesLeft);
    return answer.future;
  }
}

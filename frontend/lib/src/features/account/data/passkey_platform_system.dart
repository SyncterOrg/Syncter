import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import 'passkey_platform_base.dart';

/// The passkey prompt of Android, iOS and macOS. PasskeyChannel.kt and
/// PasskeyChannel.swift take and answer the same JSON as the server.
final class SystemPasskeyPlatform implements PasskeyPlatform {
  const SystemPasskeyPlatform({this.browser});

  /// Takes over where the system refuses this app or this server.
  @override
  final PasskeyPlatform? browser;

  static const _channel = MethodChannel('org.syncter/passkeys');

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _prompt('register', options, abort);

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _prompt('authenticate', options, abort);

  Future<Map<String, dynamic>?> _prompt(
    String method,
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) async {
    // Android says nothing more after a cancel, so the abort answers itself.
    final aborted = Completer<String?>();
    abort.onAbort(() {
      aborted.complete();
      unawaited(_channel.invokeMethod<void>('cancel').catchError((_) {}));
    });
    if (abort.aborted) return null;
    try {
      final json = await Future.any([
        _channel.invokeMethod<String>(
          method,
          jsonEncode(options['publicKey'] ?? options),
        ),
        aborted.future,
      ]);
      return json == null ? null : jsonDecode(json) as Map<String, dynamic>;
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return null;
      if (browser case final browser?
          when error.code == 'passkey_app_not_linked') {
        return method == 'register'
            ? browser.register(options, abort)
            : browser.authenticate(options, abort);
      }
      debugPrint('[Passkey] $method: ${error.code} ${error.message}');
      throw FfiException('The passkey prompt failed.', code: error.code);
    }
  }
}

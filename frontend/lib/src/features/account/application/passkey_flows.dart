import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/engine_account.dart';
import '../data/passkey_platform_base.dart';

/// Makes a passkey or security key from the [options] the engine started it
/// with: the platform prompt answers, and the engine finishes it. Answers null
/// when the person cancels.
Future<AccountPasskeyRegistered?> addPasskeyFlow({
  required EngineAccount engine,
  required PasskeyPlatform platform,
  required PasskeyAbort abort,
  required Map<String, dynamic> options,
}) async {
  final credential = await platform.register(options, abort);
  if (credential != null) {
    await _askForKeyOutput(platform, abort, options, credential);
  }
  // Cancel during the second prompt counts too.
  if (credential == null || abort.aborted) {
    await engine.passkeyCancel('AccountPasskeyRegisterFinish');
    return null;
  }
  return engine.passkeyRegisterFinish(credential);
}

/// Many phones and every security key only say, while they make a passkey, that
/// it can open keys. Using it once gives the output that the engine needs. The
/// answer to this second prompt stays here; without it the passkey is a second
/// step only.
Future<void> _askForKeyOutput(
  PasskeyPlatform platform,
  PasskeyAbort abort,
  Map<String, dynamic> options,
  Map<String, dynamic> credential,
) async {
  final results = credential['clientExtensionResults'];
  if (results is! Map) return;
  final prf = results['prf'];
  if (prf is Map && prf['results'] != null) return;
  // Samsung Pass says nothing at all, although it can.
  final canOpenKeys = prf is Map
      ? prf['enabled'] == true
      : defaultTargetPlatform == TargetPlatform.android;
  if (!canOpenKeys) return;
  final publicKey = (options['publicKey'] ?? options) as Map;
  final random = Random.secure();
  try {
    final used = await platform.authenticate({
      'publicKey': {
        'challenge': base64Url
            .encode(List.generate(32, (_) => random.nextInt(256)))
            .replaceAll('=', ''),
        'rpId': (publicKey['rp'] as Map)['id'],
        'allowCredentials': [
          {'type': 'public-key', 'id': credential['id']},
        ],
        'userVerification': 'preferred',
        'extensions': publicKey['extensions'],
      },
    }, abort);
    final output = used?['clientExtensionResults'];
    if (output is Map && output['prf'] is Map) {
      credential['clientExtensionResults'] = {...results, 'prf': output['prf']};
    }
  } on Object catch (error) {
    debugPrint('[Passkey] no key output: ${error.runtimeType}');
  }
}

/// Opens the account keys with a passkey that has a key copy. Answers whether
/// the keys opened on this device. A cancel answers `false`.
Future<bool> unlockWithPasskeyFlow({
  required EngineAccount engine,
  required PasskeyPlatform platform,
  required PasskeyAbort abort,
}) async {
  final options = await engine.passkeyUnlockBegin();
  final credential = await platform.authenticate(options, abort);
  if (credential == null) {
    await engine.passkeyCancel('AccountPasskeyUnlockFinish');
    return false;
  }
  return engine.passkeyUnlockFinish(credential);
}

/// The sign-in's second step with a passkey. Answers null when the person
/// cancels, so the caller returns to the other choices.
Future<AccountSignInStep?> signInWithPasskeyFlow({
  required EngineAccount engine,
  required PasskeyPlatform platform,
  required PasskeyAbort abort,
}) async {
  final options = await engine.signInPasskeyBegin();
  final credential = await platform.authenticate(options, abort);
  if (credential == null) {
    await engine.passkeyCancel('AccountSignInPasskeyFinish');
    return null;
  }
  return engine.signInPasskeyFinish(credential);
}

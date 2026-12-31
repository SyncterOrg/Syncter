import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'passkey_platform_base.dart';

/// The browser's WebAuthn API. Binary fields travel as base64url text, as the
/// engine sends and takes them; the browser needs them as bytes.
PasskeyPlatform createPasskeyPlatform(Future<String> Function() server) =>
    const _WebPasskeyPlatform();

final class _WebPasskeyPlatform implements PasskeyPlatform {
  const _WebPasskeyPlatform();

  @override
  PasskeyPlatform? get browser => null;

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _ceremony(options, abort, create: true);

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _ceremony(options, abort, create: false);

  Future<Map<String, dynamic>?> _ceremony(
    Map<String, dynamic> options,
    PasskeyAbort abort, {
    required bool create,
  }) async {
    final controller = (globalContext.getProperty<JSFunction>(
      'AbortController'.toJS,
    )).callAsConstructor<JSObject>();
    abort.onAbort(() => controller.callMethod<JSAny?>('abort'.toJS));
    final request = <String, Object?>{
      'publicKey': _publicKeyOf(options),
      'signal': controller.getProperty<JSAny?>('signal'.toJS),
    };
    final credentials = globalContext
        .getProperty<JSObject>('navigator'.toJS)
        .getProperty<JSObject>('credentials'.toJS);
    try {
      final result = await credentials
          .callMethod<JSPromise<JSAny?>>(
            (create ? 'create' : 'get').toJS,
            _toJS(request),
          )
          .toDart;
      if (result == null) return null;
      return _credentialJson(result as JSObject);
    } on Object catch (error) {
      // The browser names a closed or refused prompt NotAllowedError or
      // AbortError; both answer as a cancel.
      final text = error.toString();
      if (text.contains('NotAllowedError') || text.contains('AbortError')) {
        return null;
      }
      rethrow;
    }
  }

  /// Turns the base64url fields the options carry into bytes.
  Map<String, dynamic> _publicKeyOf(Map<String, dynamic> options) {
    final raw = options['publicKey'];
    final publicKey = Map<String, dynamic>.from(raw is Map ? raw : options);
    publicKey['challenge'] = _bytes(publicKey['challenge']);
    final user = publicKey['user'];
    if (user is Map) {
      publicKey['user'] = {...user, 'id': _bytes(user['id'])};
    }
    for (final key in const ['excludeCredentials', 'allowCredentials']) {
      final list = publicKey[key];
      if (list is List) {
        publicKey[key] = [
          for (final entry in list)
            if (entry is Map) {...entry, 'id': _bytes(entry['id'])} else entry,
        ];
      }
    }
    final extensions = publicKey['extensions'];
    if (extensions is Map && extensions['prf'] is Map) {
      final prf = extensions['prf'] as Map;
      publicKey['extensions'] = {
        ...extensions,
        'prf': {
          ...prf,
          if (prf['eval'] case final Map<Object?, Object?> salt)
            'eval': _salt(salt),
          // An unlock sends the salt of each passkey.
          if (prf['evalByCredential'] case final Map<Object?, Object?> salts)
            'evalByCredential': {
              for (final entry in salts.entries)
                entry.key: _salt(entry.value! as Map),
            },
        },
      };
    }
    return publicKey;
  }

  Map<Object?, Object?> _salt(Map<Object?, Object?> salt) => {
    for (final entry in salt.entries) entry.key: _bytes(entry.value),
  };

  /// The credential as the engine reads it: base64url for every binary field,
  /// and the PRF result beside the other extension results.
  Map<String, dynamic> _credentialJson(JSObject credential) {
    final response = credential.getProperty<JSObject>('response'.toJS);
    final out = <String, dynamic>{
      'id': credential.getProperty<JSString>('id'.toJS).toDart,
      'rawId': _encodeBuffer(credential.getProperty<JSAny?>('rawId'.toJS)),
      'type': credential.getProperty<JSString>('type'.toJS).toDart,
      'response': <String, dynamic>{},
      'clientExtensionResults': _extensionsJson(credential),
    };
    final responseOut = out['response'] as Map<String, dynamic>;
    for (final key in const [
      'clientDataJSON',
      'attestationObject',
      'authenticatorData',
      'signature',
      'userHandle',
    ]) {
      final value = response.getProperty<JSAny?>(key.toJS);
      if (value != null && value.isA<JSArrayBuffer>()) {
        responseOut[key] = _encodeBuffer(value);
      }
    }
    return out;
  }

  Map<String, dynamic> _extensionsJson(JSObject credential) {
    final results = credential.callMethod<JSObject>(
      'getClientExtensionResults'.toJS,
    );
    final prf = results.getProperty<JSAny?>('prf'.toJS);
    if (prf == null || !prf.isA<JSObject>()) return {};
    final prfObject = prf as JSObject;
    final prfOut = <String, dynamic>{
      'enabled':
          prfObject.getProperty<JSBoolean?>('enabled'.toJS)?.toDart ?? false,
    };
    final prfResults = prfObject.getProperty<JSAny?>('results'.toJS);
    if (prfResults != null && prfResults.isA<JSObject>()) {
      final first = (prfResults as JSObject).getProperty<JSAny?>('first'.toJS);
      if (first != null && first.isA<JSArrayBuffer>()) {
        prfOut['results'] = {'first': _encodeBuffer(first)};
      }
    }
    return {'prf': prfOut};
  }

  Object? _bytes(Object? value) =>
      value is String ? _decodeBase64Url(value) : value;

  String _encodeBuffer(JSAny? value) {
    final buffer = (value as JSArrayBuffer).toDart;
    return base64Url.encode(buffer.asUint8List()).replaceAll('=', '');
  }

  /// Converts the Dart values of a request to JavaScript values.
  JSAny? _toJS(Object? value) {
    if (value == null) return null;
    if (value is String) return value.toJS;
    if (value is bool) return value.toJS;
    if (value is num) return value.toJS;
    if (value is Uint8List) return value.toJS;
    if (value is Map) {
      final object = JSObject();
      for (final entry in value.entries) {
        object.setProperty(entry.key.toString().toJS, _toJS(entry.value));
      }
      return object;
    }
    if (value is List) {
      return [for (final item in value) _toJS(item)].toJS;
    }
    // Last: compiled to JavaScript this is true for every Dart object.
    if (value is JSAny) return value;
    throw ArgumentError('Unsupported passkey option: ${value.runtimeType}');
  }
}

Uint8List _decodeBase64Url(String value) {
  final padded = value.padRight((value.length + 3) ~/ 4 * 4, '=');
  return base64Url.decode(padded);
}

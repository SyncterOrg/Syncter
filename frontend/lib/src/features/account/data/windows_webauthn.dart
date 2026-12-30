import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// `webauthn.dll`, with the names and layouts of Microsoft's `webauthn.h`. Each
/// structure starts with its version. Windows reads only the fields of that
/// version, so the ones here end where this app stops using them.

final class WinRp extends Struct {
  @Uint32()
  external int version;
  external Pointer<Utf16> id;
  external Pointer<Utf16> name;
  external Pointer<Utf16> icon;
}

final class WinUser extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int idLength;
  external Pointer<Uint8> id;
  external Pointer<Utf16> name;
  external Pointer<Utf16> icon;
  external Pointer<Utf16> displayName;
}

final class WinClientData extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int jsonLength;
  external Pointer<Uint8> json;
  external Pointer<Utf16> hash;
}

final class WinParameter extends Struct {
  @Uint32()
  external int version;
  external Pointer<Utf16> type;
  @Int32()
  external int algorithm;
}

final class WinParameters extends Struct {
  @Uint32()
  external int count;
  external Pointer<WinParameter> list;
}

final class WinCredential extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int idLength;
  external Pointer<Uint8> id;
  external Pointer<Utf16> type;
}

final class WinCredentials extends Struct {
  @Uint32()
  external int count;
  external Pointer<WinCredential> list;
}

final class WinExtensions extends Struct {
  @Uint32()
  external int count;
  external Pointer<Void> list;
}

/// Salts on the way in, and the key output on the way out.
final class WinSalt extends Struct {
  @Uint32()
  external int firstLength;
  external Pointer<Uint8> first;
  @Uint32()
  external int secondLength;
  external Pointer<Uint8> second;
}

final class WinCredentialSalt extends Struct {
  @Uint32()
  external int idLength;
  external Pointer<Uint8> id;
  external Pointer<WinSalt> salt;
}

final class WinSalts extends Struct {
  external Pointer<WinSalt> all;
  @Uint32()
  external int count;
  external Pointer<WinCredentialSalt> byCredential;
}

/// Up to version 8.
final class WinCreateOptions extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int timeout;
  external WinCredentials exclude;
  external WinExtensions extensions;
  @Uint32()
  external int attachment;
  @Int32()
  external int requireResidentKey;
  @Uint32()
  external int userVerification;
  @Uint32()
  external int attestation;
  @Uint32()
  external int flags;
  external Pointer<Uint8> cancelId;
  external Pointer<Void> excludeWithTransports;
  @Uint32()
  external int enterpriseAttestation;
  @Uint32()
  external int largeBlob;
  @Int32()
  external int preferResidentKey;
  @Int32()
  external int privateMode;
  @Int32()
  external int enablePrf;
  external Pointer<Void> linkedDevice;
  @Uint32()
  external int jsonLength;
  external Pointer<Uint8> json;
  external Pointer<WinSalt> prf;
  @Uint32()
  external int hintCount;
  external Pointer<Void> hints;
  @Int32()
  external int payment;
}

/// Up to version 6.
final class WinGetOptions extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int timeout;
  external WinCredentials allow;
  external WinExtensions extensions;
  @Uint32()
  external int attachment;
  @Uint32()
  external int userVerification;
  @Uint32()
  external int flags;
  external Pointer<Utf16> u2fAppId;
  external Pointer<Int32> usedU2fAppId;
  external Pointer<Uint8> cancelId;
  external Pointer<Void> allowWithTransports;
  @Uint32()
  external int blobOperation;
  @Uint32()
  external int blobLength;
  external Pointer<Uint8> blob;
  external Pointer<WinSalts> salts;
  @Int32()
  external int privateMode;
}

/// Up to version 7.
final class WinCreated extends Struct {
  @Uint32()
  external int version;
  external Pointer<Utf16> format;
  @Uint32()
  external int authenticatorDataLength;
  external Pointer<Uint8> authenticatorData;
  @Uint32()
  external int attestationLength;
  external Pointer<Uint8> attestation;
  @Uint32()
  external int decodeType;
  external Pointer<Void> decoded;
  @Uint32()
  external int attestationObjectLength;
  external Pointer<Uint8> attestationObject;
  @Uint32()
  external int idLength;
  external Pointer<Uint8> id;
  external WinExtensions extensions;
  @Uint32()
  external int transport;
  @Int32()
  external int enterpriseAttestation;
  @Int32()
  external int largeBlob;
  @Int32()
  external int residentKey;
  @Int32()
  external int prfEnabled;
  @Uint32()
  external int unsignedLength;
  external Pointer<Uint8> unsigned;
  external Pointer<WinSalt> prf;
}

/// Up to version 3.
final class WinUsed extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int authenticatorDataLength;
  external Pointer<Uint8> authenticatorData;
  @Uint32()
  external int signatureLength;
  external Pointer<Uint8> signature;
  external WinCredential credential;
  @Uint32()
  external int userIdLength;
  external Pointer<Uint8> userId;
  external WinExtensions extensions;
  @Uint32()
  external int blobLength;
  external Pointer<Uint8> blob;
  @Uint32()
  external int blobStatus;
  external Pointer<WinSalt> prf;
}

typedef WinCreate<R> = R Function(
  Pointer<Void> window,
  Pointer<WinRp> rp,
  Pointer<WinUser> user,
  Pointer<WinParameters> parameters,
  Pointer<WinClientData> clientData,
  Pointer<WinCreateOptions> options,
  Pointer<Pointer<WinCreated>> answer,
);
typedef WinGet<R> = R Function(
  Pointer<Void> window,
  Pointer<Utf16> rpId,
  Pointer<WinClientData> clientData,
  Pointer<WinGetOptions> options,
  Pointer<Pointer<WinUsed>> answer,
);

/// What Windows answered instead of a passkey. [name] is the name of the
/// WebAuthn error, such as `NotAllowedError`.
final class WebAuthnError implements Exception {
  const WebAuthnError(this.name, this.result);

  final String name;
  final int result;

  @override
  String toString() =>
      'webauthn.dll: $name (0x${result.toUnsigned(32).toRadixString(16)})';
}

final class WebAuthn {
  @visibleForTesting
  const WebAuthn({
    required this.version,
    required this.newCancelId,
    required this.cancel,
    required WinCreate<int> create,
    required WinGet<int> get,
    required void Function(Pointer<WinCreated>) freeCreated,
    required void Function(Pointer<WinUsed>) freeUsed,
    required Pointer<Utf16> Function(int) errorName,
  }) : _create = create,
       _get = get,
       _freeCreated = freeCreated,
       _freeUsed = freeUsed,
       _errorName = errorName;

  /// Null before Windows 10 1903, which has no such library.
  static WebAuthn? load() {
    final DynamicLibrary dll;
    try {
      dll = DynamicLibrary.open('webauthn.dll');
    } on ArgumentError {
      return null;
    }
    return WebAuthn(
      version: dll.lookupFunction<Uint32 Function(), int Function()>(
        'WebAuthNGetApiVersionNumber',
      )(),
      newCancelId: dll
          .lookupFunction<
            Int32 Function(Pointer<Uint8>),
            int Function(Pointer<Uint8>)
          >('WebAuthNGetCancellationId'),
      cancel: dll
          .lookupFunction<
            Int32 Function(Pointer<Uint8>),
            int Function(Pointer<Uint8>)
          >('WebAuthNCancelCurrentOperation'),
      create: dll.lookupFunction<WinCreate<Int32>, WinCreate<int>>(
        'WebAuthNAuthenticatorMakeCredential',
      ),
      get: dll.lookupFunction<WinGet<Int32>, WinGet<int>>(
        'WebAuthNAuthenticatorGetAssertion',
      ),
      freeCreated: dll
          .lookupFunction<
            Void Function(Pointer<WinCreated>),
            void Function(Pointer<WinCreated>)
          >('WebAuthNFreeCredentialAttestation'),
      freeUsed: dll
          .lookupFunction<
            Void Function(Pointer<WinUsed>),
            void Function(Pointer<WinUsed>)
          >('WebAuthNFreeAssertion'),
      errorName: dll
          .lookupFunction<
            Pointer<Utf16> Function(Int32),
            Pointer<Utf16> Function(int)
          >('WebAuthNGetErrorName'),
    );
  }

  final int version;
  final int Function(Pointer<Uint8> id) newCancelId;
  final int Function(Pointer<Uint8> id) cancel;
  final WinCreate<int> _create;
  final WinGet<int> _get;
  final void Function(Pointer<WinCreated>) _freeCreated;
  final void Function(Pointer<WinUsed>) _freeUsed;
  final Pointer<Utf16> Function(int) _errorName;

  /// Shows the prompt that makes a passkey, over [window], and blocks until the
  /// person answered. Takes the options and answers the credential as WebAuthn
  /// JSON.
  Map<String, dynamic> create(
    Map<String, dynamic> options,
    Pointer<Void> window,
    Pointer<Uint8> cancelId,
  ) => using((arena) {
    final rp = options['rp'] as Map;
    final user = options['user'] as Map;
    final userId = _bytes(user['id']);
    final algorithms = options['pubKeyCredParams'] as List;
    final selection = options['authenticatorSelection'] as Map? ?? const {};
    final residentKey = selection['residentKey'];
    final salt = _prf(options)?['eval'];
    final clientJson = _clientJson('webauthn.create', options, rp['id']);

    final parameters = arena<WinParameter>(algorithms.length);
    for (final (i, algorithm) in algorithms.indexed) {
      parameters[i]
        ..version = 1
        ..type = arena.text('public-key')
        ..algorithm = (algorithm as Map)['alg'] as int;
    }
    final request = arena<WinCreateOptions>();
    request.ref
      // Version 7 added only what this app does not use.
      ..version = version < 8 ? 6 : 8
      ..timeout = _timeout(options)
      ..attachment = switch (selection['authenticatorAttachment']) {
        'platform' => 1,
        'cross-platform' => 2,
        _ => 0,
      }
      ..requireResidentKey = residentKey == 'required' ? 1 : 0
      ..preferResidentKey = residentKey == 'preferred' ? 1 : 0
      ..userVerification = _verification(selection['userVerification'])
      ..attestation = 1
      ..cancelId = cancelId
      ..enablePrf = salt == null ? 0 : 1
      ..prf = salt == null ? nullptr : arena.salt(salt);
    arena.fill(request.ref.exclude, options['excludeCredentials']);

    final answer = arena<Pointer<WinCreated>>();
    _check(
      _create(
        window,
        arena<WinRp>()
          ..ref.version = 1
          ..ref.id = arena.text(rp['id'])
          ..ref.name = arena.text(rp['name'] ?? rp['id']),
        arena<WinUser>()
          ..ref.version = 1
          ..ref.idLength = userId.length
          ..ref.id = arena.bytes(userId)
          ..ref.name = arena.text(user['name'])
          ..ref.displayName = arena.text(user['displayName'] ?? user['name']),
        arena<WinParameters>()
          ..ref.count = algorithms.length
          ..ref.list = parameters,
        arena.clientData(clientJson),
        request,
        answer,
      ),
    );
    try {
      final made = answer.value.ref;
      return _credential(
        made.id.read(made.idLength),
        {
          'clientDataJSON': clientJson,
          'attestationObject': made.attestationObject.read(
            made.attestationObjectLength,
          ),
        },
        prfEnabled: made.version >= 5 && made.prfEnabled != 0,
        prf: made.version >= 7 ? made.prf : nullptr,
      );
    } finally {
      _freeCreated(answer.value);
    }
  });

  /// Shows the prompt that uses a passkey. Otherwise like [create].
  Map<String, dynamic> get(
    Map<String, dynamic> options,
    Pointer<Void> window,
    Pointer<Uint8> cancelId,
  ) => using((arena) {
    final rpId = options['rpId'] as String;
    final prf = _prf(options);
    final each = prf?['evalByCredential'] as Map? ?? const {};
    final clientJson = _clientJson('webauthn.get', options, rpId);

    final request = arena<WinGetOptions>();
    request.ref
      ..version = 6
      ..timeout = _timeout(options)
      ..userVerification = _verification(options['userVerification'])
      ..cancelId = cancelId;
    arena.fill(request.ref.allow, options['allowCredentials']);
    if (prf != null) {
      final salts = request.ref.salts = arena<WinSalts>();
      if (prf['eval'] case final salt?) salts.ref.all = arena.salt(salt);
      salts.ref
        ..count = each.length
        ..byCredential = arena<WinCredentialSalt>(each.length);
      for (final (i, MapEntry(:key, :value)) in each.entries.indexed) {
        final id = _bytes(key);
        salts.ref.byCredential[i]
          ..idLength = id.length
          ..id = arena.bytes(id)
          ..salt = arena.salt(value);
      }
    }

    final answer = arena<Pointer<WinUsed>>();
    _check(
      _get(
        window,
        arena.text(rpId),
        arena.clientData(clientJson),
        request,
        answer,
      ),
    );
    try {
      final used = answer.value.ref;
      return _credential(used.credential.id.read(used.credential.idLength), {
        'clientDataJSON': clientJson,
        'authenticatorData': used.authenticatorData.read(
          used.authenticatorDataLength,
        ),
        'signature': used.signature.read(used.signatureLength),
        if (used.userIdLength > 0)
          'userHandle': used.userId.read(used.userIdLength),
      }, prf: used.version >= 3 ? used.prf : nullptr);
    } finally {
      _freeUsed(answer.value);
    }
  });

  void _check(int result) {
    if (result >= 0) return;
    throw WebAuthnError(_errorName(result).toDartString(), result);
  }

  static Map<String, dynamic> _credential(
    List<int> id,
    Map<String, List<int>> response, {
    bool prfEnabled = false,
    required Pointer<WinSalt> prf,
  }) => {
    'id': _text(id),
    'rawId': _text(id),
    'type': 'public-key',
    'response': response.map((name, value) => MapEntry(name, _text(value))),
    'clientExtensionResults': {
      'prf': {
        'enabled': prfEnabled || prf != nullptr,
        if (prf != nullptr)
          'results': {'first': _text(prf.ref.first.read(prf.ref.firstLength))},
      },
    },
  };

  static List<int> _clientJson(
    String type,
    Map<String, dynamic> options,
    Object? rpId,
  ) => utf8.encode(
    jsonEncode({
      'type': type,
      'challenge': options['challenge'],
      // The server allows this address for apps with their own prompt.
      'origin': 'https://$rpId',
      'crossOrigin': false,
    }),
  );

  static Map<dynamic, dynamic>? _prf(Map<String, dynamic> options) =>
      (options['extensions'] as Map?)?['prf'] as Map?;

  static int _timeout(Map<String, dynamic> options) =>
      options['timeout'] as int? ?? 300000;

  static int _verification(Object? value) => switch (value) {
    'required' => 1,
    'discouraged' => 3,
    _ => 2,
  };
}

List<int> _bytes(Object? text) =>
    base64Url.decode(base64Url.normalize(text! as String));

String _text(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

extension on Pointer<Uint8> {
  /// A copy: the library frees its own.
  List<int> read(int length) => List.of(asTypedList(length));
}

extension on Arena {
  Pointer<Uint8> bytes(List<int> bytes) =>
      this<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);

  Pointer<Utf16> text(Object? text) =>
      (text! as String).toNativeUtf16(allocator: this);

  /// Windows hashes the salt the way browsers do.
  Pointer<WinSalt> salt(Object? value) {
    final first = _bytes((value! as Map)['first']);
    return this<WinSalt>()
      ..ref.firstLength = first.length
      ..ref.first = bytes(first);
  }

  Pointer<WinClientData> clientData(List<int> json) => this<WinClientData>()
    ..ref.version = 1
    ..ref.jsonLength = json.length
    ..ref.json = bytes(json)
    ..ref.hash = text('SHA-256');

  void fill(WinCredentials target, Object? keys) {
    final list = keys as List? ?? const [];
    target
      ..count = list.length
      ..list = this<WinCredential>(list.length);
    for (final (i, key) in list.indexed) {
      final id = _bytes((key as Map)['id']);
      target.list[i]
        ..version = 1
        ..idLength = id.length
        ..id = bytes(id)
        ..type = text('public-key');
    }
  }
}

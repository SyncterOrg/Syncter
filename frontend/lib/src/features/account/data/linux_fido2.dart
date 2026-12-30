import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'passkey_platform_base.dart' show PasskeyAbort;

/// A USB security key that is plugged in. [id] is the passkey of the request
/// that it holds.
typedef SecurityKey = ({String path, bool hasPin, String? id});

/// What a security key answered instead: a `FIDO_ERR_` number of libfido2.
final class SecurityKeyError implements Exception {
  const SecurityKeyError(this.code);

  static const excluded = 0x19;
  static const cancelled = 0x2d;
  static const noPasskey = 0x2e;
  static const noTouch = 0x2f;
  static const wrongPin = 0x31;
  static const pinBlocked = 0x32;
  static const pinPaused = 0x34;
  static const timeout = 0x3a;

  final int code;

  @override
  String toString() => 'libfido2: 0x${code.toRadixString(16)}';
}

/// USB security keys through `libfido2`. A call that waits for the key runs in
/// its own isolate.
class SecurityKeys {
  /// The key to use for these WebAuthn options, or null when no plugged in key
  /// fits, or this computer has no libfido2. To use a passkey, the key must hold
  /// it; to make one, any key does.
  Future<SecurityKey?> find(
    Map<String, dynamic> options, {
    required bool create,
  }) => Isolate.run(() => _Fido.load()?.find(options, create: create));

  /// Makes a passkey on the key, or uses the passkey `key.id`. Answers the
  /// credential as WebAuthn JSON.
  Future<Map<String, dynamic>> ask(
    SecurityKey key,
    Map<String, dynamic> options,
    String? pin,
    PasskeyAbort abort,
  ) async {
    final fido = _Fido.load()!;
    // It belongs to this isolate, so that a cancel reaches it while the other
    // one waits for the touch.
    final device = fido.newDevice();
    var open = true;
    abort.onAbort(() {
      if (open) fido.cancel(device);
    });
    try {
      return await _ask(device.address, key, options, pin);
    } finally {
      open = false;
      fido.freeDevice(device);
    }
  }

  /// Static, because a closure in [ask] would take the library along.
  static Future<Map<String, dynamic>> _ask(
    int device,
    SecurityKey key,
    Map<String, dynamic> options,
    String? pin,
  ) => Isolate.run(() {
    final fido = _Fido.load()!;
    return (key.id == null ? fido.make : fido.use)(
      Pointer.fromAddress(device),
      key,
      options,
      pin,
    );
  });

  /// How many wrong PINs the key still takes.
  Future<int?> triesLeft(SecurityKey key) =>
      Isolate.run(() => _Fido.load()!.triesLeft(key.path));
}

typedef _Ptr = Pointer<Void>;

/// The functions of `libfido2`, as in its `fido.h`.
final class _Fido {
  const _Fido(this._lib);

  /// Null on a computer without the library.
  static _Fido? load() {
    try {
      final lib = DynamicLibrary.open('libfido2.so.1');
      lib.lookupFunction<Void Function(Int32), void Function(int)>('fido_init')(
        0,
      );
      return _Fido(lib);
    } on ArgumentError {
      return null;
    }
  }

  static const _es256 = -7;
  static const _hmacSecret = 1;
  static const _no = 1; // FIDO_OPT_FALSE

  final DynamicLibrary _lib;

  _Ptr newDevice() => _new('fido_dev_new');

  void freeDevice(_Ptr device) => _free('fido_dev_free', device);

  void cancel(_Ptr device) => _call('fido_dev_cancel', device);

  SecurityKey? find(Map<String, dynamic> options, {required bool create}) {
    for (final path in _paths()) {
      final key = _with(path, (device) {
        // An older key goes to the browser.
        if (!_is('fido_dev_is_fido2', device)) return null;
        final hasPin = _is('fido_dev_has_pin', device);
        if (create) return (path: path, hasPin: hasPin, id: null);
        final id = _held(device, options);
        return id == null ? null : (path: path, hasPin: hasPin, id: id);
      });
      if (key != null) return key;
    }
    return null;
  }

  int? triesLeft(String path) => _with(
    path,
    (device) => using((arena) {
      final left = arena<Int32>();
      final count = _lib
          .lookupFunction<
            Int32 Function(_Ptr, Pointer<Int32>),
            int Function(_Ptr, Pointer<Int32>)
          >('fido_dev_get_retry_count');
      final result = _undisturbed(() => count(device, left));
      return result == 0 ? left.value : null;
    }),
  );

  Map<String, dynamic> make(
    _Ptr device,
    SecurityKey key,
    Map<String, dynamic> options,
    String? pin,
  ) => using((arena) {
    _open(device, key.path, arena);
    final rp = options['rp'] as Map;
    final user = options['user'] as Map;
    final userId = _decode(user['id']);
    final salt = (_prf(options)?['eval'] as Map?)?['first'];
    final clientJson = _clientJson('webauthn.create', options, rp['id']);

    final made = arena.using(_new('fido_cred_new'), _freeMade);
    _set('fido_cred_set_type', made, _es256);
    _setBytes('fido_cred_set_clientdata', made, clientJson, arena);
    _check(
      _lib.lookupFunction<
        Int32 Function(_Ptr, Pointer<Utf8>, Pointer<Utf8>),
        int Function(_Ptr, Pointer<Utf8>, Pointer<Utf8>)
      >('fido_cred_set_rp')(
        made,
        arena.text(rp['id']),
        arena.text(rp['name'] ?? rp['id']),
      ),
    );
    _check(
      _lib.lookupFunction<
        Int32 Function(
          _Ptr,
          Pointer<Uint8>,
          Size,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        ),
        int Function(
          _Ptr,
          Pointer<Uint8>,
          int,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        )
      >('fido_cred_set_user')(
        made,
        arena.bytes(userId),
        userId.length,
        arena.text(user['name']),
        arena.text(user['displayName'] ?? user['name']),
        nullptr,
      ),
    );
    if (salt != null) _set('fido_cred_set_extensions', made, _hmacSecret);
    for (final id in _ids(options['excludeCredentials'])) {
      _setBytes('fido_cred_exclude', made, _decode(id), arena);
    }
    _check(_ask('fido_dev_make_cred', device, made, pin, arena));

    final flags = _lib.lookupFunction<Uint8 Function(_Ptr), int Function(_Ptr)>(
      'fido_cred_flags',
    )(made);
    return _credential(
      _encode(_ofMade('id', made)),
      {
        'clientDataJSON': clientJson,
        'attestationObject': attestationObject(_ofMade('authdata', made)),
      },
      // The key added its answer to the only extension it was asked for.
      {'enabled': salt != null && flags & 0x80 != 0},
    );
  });

  Map<String, dynamic> use(
    _Ptr device,
    SecurityKey key,
    Map<String, dynamic> options,
    String? pin,
  ) => using((arena) {
    _open(device, key.path, arena);
    final prf = _prf(options);
    final salt =
        ((prf?['evalByCredential'] as Map?)?[key.id] ?? prf?['eval']) as Map?;
    final clientJson = _clientJson('webauthn.get', options, options['rpId']);

    final used = _request(options['rpId'], clientJson, [key.id!], arena);
    if (salt != null) {
      _set('fido_assert_set_extensions', used, _hmacSecret);
      // The key takes 32 bytes. Browsers make them from the salt like this.
      final hashed = const DartSha256().hashSync([
        ...utf8.encode('WebAuthn PRF'),
        0,
        ..._decode(salt['first']),
      ]);
      _setBytes('fido_assert_set_hmac_salt', used, hashed.bytes, arena);
    }
    _check(_ask('fido_dev_get_assert', device, used, pin, arena));

    final userId = _ofUsed('user_id', used);
    final output = salt == null ? const <int>[] : _ofUsed('hmac_secret', used);
    return _credential(
      key.id!,
      {
        'clientDataJSON': clientJson,
        'authenticatorData': insideByteString(_ofUsed('authdata', used)),
        'signature': _ofUsed('sig', used),
        if (userId.isNotEmpty) 'userHandle': userId,
      },
      {
        'enabled': output.isNotEmpty,
        if (output.isNotEmpty) 'results': {'first': _encode(output)},
      },
    );
  });

  /// The passkey of the request that is on this key. Asks for no touch.
  String? _held(_Ptr device, Map<String, dynamic> options) => using((arena) {
    final ids = _ids(options['allowCredentials']);
    if (ids.isEmpty) return null;
    final request = _request(options['rpId'], List.filled(32, 0), ids, arena);
    _set('fido_assert_set_up', request, _no);
    final result = _ask('fido_dev_get_assert', device, request, null, arena);
    if (result != 0) return null;
    // A key may leave the id out when it was asked for only one.
    final id = _ofUsed('id', request);
    return id.isEmpty ? ids.first : _encode(id);
  });

  _Ptr _request(
    Object? rpId,
    List<int> clientData,
    List<String> ids,
    Arena arena,
  ) {
    final request = arena.using(_new('fido_assert_new'), _freeUsed);
    _setBytes('fido_assert_set_clientdata', request, clientData, arena);
    _check(
      _lib.lookupFunction<
        Int32 Function(_Ptr, Pointer<Utf8>),
        int Function(_Ptr, Pointer<Utf8>)
      >('fido_assert_set_rp')(request, arena.text(rpId)),
    );
    for (final id in ids) {
      _setBytes('fido_assert_allow_cred', request, _decode(id), arena);
    }
    return request;
  }

  List<String> _paths() {
    const most = 16;
    final list = _lib.lookupFunction<_Ptr Function(Size), _Ptr Function(int)>(
      'fido_dev_info_new',
    )(most);
    return using((arena) {
      final count = arena<Size>();
      final at = arena<_Ptr>()..value = list;
      try {
        final result = _lib
            .lookupFunction<
              Int32 Function(_Ptr, Size, Pointer<Size>),
              int Function(_Ptr, int, Pointer<Size>)
            >('fido_dev_info_manifest')(list, most, count);
        if (result != 0) return const [];
        final info = _lib
            .lookupFunction<
              _Ptr Function(_Ptr, Size),
              _Ptr Function(_Ptr, int)
            >('fido_dev_info_ptr');
        final path = _lib
            .lookupFunction<
              Pointer<Utf8> Function(_Ptr),
              Pointer<Utf8> Function(_Ptr)
            >('fido_dev_info_path');
        return [
          for (var i = 0; i < count.value; i++)
            path(info(list, i)).toDartString(),
        ];
      } finally {
        _lib.lookupFunction<
          Void Function(Pointer<_Ptr>, Size),
          void Function(Pointer<_Ptr>, int)
        >('fido_dev_info_free')(at, most);
      }
    });
  }

  /// Null also when the key cannot be opened, such as without the right to it.
  T? _with<T>(String path, T? Function(_Ptr device) run) {
    final device = newDevice();
    try {
      return using((arena) {
        _open(device, path, arena);
        return run(device);
      });
    } on SecurityKeyError {
      return null;
    } finally {
      freeDevice(device);
    }
  }

  void _open(_Ptr device, String path, Arena arena) {
    final open = _lib
        .lookupFunction<
          Int32 Function(_Ptr, Pointer<Utf8>),
          int Function(_Ptr, Pointer<Utf8>)
        >('fido_dev_open');
    final name = arena.text(path);
    _check(_undisturbed(() => open(device, name)));
    arena.onReleaseAll(() => _call('fido_dev_close', device));
  }

  int _ask(String name, _Ptr device, _Ptr request, String? pin, Arena arena) {
    final ask = _lib
        .lookupFunction<
          Int32 Function(_Ptr, _Ptr, Pointer<Utf8>),
          int Function(_Ptr, _Ptr, Pointer<Utf8>)
        >(name);
    final text = pin == null ? nullptr : arena.text(pin);
    return _undisturbed(() => ask(device, request, text));
  }

  /// Runs a call that talks to the key with all signals blocked in this thread.
  /// libfido2 gives up when one interrupts its wait, and Dart's profiler and the
  /// Go engine in this process send some.
  static int _undisturbed(int Function() call) => using((arena) {
    final setMask = DynamicLibrary.process()
        .lookupFunction<
          Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint8>),
          int Function(int, Pointer<Uint8>, Pointer<Uint8>)
        >('pthread_sigmask');
    const size = 128; // sigset_t
    const replace = 2; // SIG_SETMASK
    final all = arena<Uint8>(size)..asTypedList(size).fillRange(0, size, 0xff);
    final before = arena<Uint8>(size);
    setMask(replace, all, before);
    try {
      return call();
    } finally {
      setMask(replace, before, nullptr);
    }
  });

  _Ptr _new(String name) =>
      _lib.lookupFunction<_Ptr Function(), _Ptr Function()>(name)();

  void _free(String name, _Ptr it) => using(
    (arena) =>
        _lib.lookupFunction<
          Void Function(Pointer<_Ptr>),
          void Function(Pointer<_Ptr>)
        >(name)(arena<_Ptr>()..value = it),
  );

  void _freeMade(_Ptr it) => _free('fido_cred_free', it);

  void _freeUsed(_Ptr it) => _free('fido_assert_free', it);

  int _call(String name, _Ptr it) =>
      _lib.lookupFunction<Int32 Function(_Ptr), int Function(_Ptr)>(name)(it);

  bool _is(String name, _Ptr it) =>
      _lib.lookupFunction<Bool Function(_Ptr), bool Function(_Ptr)>(name)(it);

  void _set(String name, _Ptr it, int value) => _check(
    _lib.lookupFunction<Int32 Function(_Ptr, Int32), int Function(_Ptr, int)>(
      name,
    )(it, value),
  );

  void _setBytes(String name, _Ptr it, List<int> bytes, Arena arena) => _check(
    _lib.lookupFunction<
      Int32 Function(_Ptr, Pointer<Uint8>, Size),
      int Function(_Ptr, Pointer<Uint8>, int)
    >(name)(it, arena.bytes(bytes), bytes.length),
  );

  List<int> _ofMade(String field, _Ptr made) => _copy(
    _lib.lookupFunction<
      Pointer<Uint8> Function(_Ptr),
      Pointer<Uint8> Function(_Ptr)
    >('fido_cred_${field}_ptr')(made),
    _lib.lookupFunction<Size Function(_Ptr), int Function(_Ptr)>(
      'fido_cred_${field}_len',
    )(made),
  );

  List<int> _ofUsed(String field, _Ptr used) => _copy(
    _lib.lookupFunction<
      Pointer<Uint8> Function(_Ptr, Size),
      Pointer<Uint8> Function(_Ptr, int)
    >('fido_assert_${field}_ptr')(used, 0),
    _lib.lookupFunction<Size Function(_Ptr, Size), int Function(_Ptr, int)>(
      'fido_assert_${field}_len',
    )(used, 0),
  );

  static List<int> _copy(Pointer<Uint8> from, int length) =>
      from == nullptr ? const [] : List.of(from.asTypedList(length));

  static void _check(int result) {
    if (result != 0) throw SecurityKeyError(result);
  }
}

Map<String, dynamic> _credential(
  String id,
  Map<String, List<int>> response,
  Map<String, dynamic> prf,
) => {
  'id': id,
  'rawId': id,
  'type': 'public-key',
  'response': response.map((name, value) => MapEntry(name, _encode(value))),
  'clientExtensionResults': {'prf': prf},
};

List<int> _clientJson(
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

/// CBOR of `{fmt: "none", attStmt: {}, authData: ...}`: the server asks for no
/// proof of the key's maker. [authData] is a CBOR byte string already.
@visibleForTesting
List<int> attestationObject(List<int> authData) => [
  0xa3,
  ...[0x63, ...utf8.encode('fmt'), 0x64, ...utf8.encode('none')],
  ...[0x67, ...utf8.encode('attStmt'), 0xa0],
  ...[0x68, ...utf8.encode('authData'), ...authData],
];

/// The bytes inside a CBOR byte string of less than 64 KiB.
@visibleForTesting
List<int> insideByteString(List<int> cbor) => cbor.sublist(switch (cbor.first) {
  0x59 => 3,
  0x58 => 2,
  _ => 1,
});

Map<dynamic, dynamic>? _prf(Map<String, dynamic> options) =>
    (options['extensions'] as Map?)?['prf'] as Map?;

List<String> _ids(Object? keys) => [
  for (final key in keys as List? ?? const []) (key as Map)['id'] as String,
];

List<int> _decode(Object? text) =>
    base64Url.decode(base64Url.normalize(text! as String));

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

extension on Arena {
  Pointer<Uint8> bytes(List<int> bytes) =>
      this<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);

  Pointer<Utf8> text(Object? text) =>
      (text! as String).toNativeUtf8(allocator: this);
}

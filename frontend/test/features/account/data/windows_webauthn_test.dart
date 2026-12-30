import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/data/windows_webauthn.dart';

String _text(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Pointer<Uint8> _copy(List<int> bytes) =>
    calloc<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);

/// Plays webauthn.dll. The layouts themselves were checked on Windows.
WebAuthn _dll({
  int version = 9,
  WinCreate<int>? create,
  WinGet<int>? get,
  void Function()? freed,
}) => WebAuthn(
  version: version,
  newCancelId: (_) => 0,
  cancel: (_) => 0,
  create: create ?? (_, _, _, _, _, _, _) => fail('no create'),
  get: get ?? (_, _, _, _, _) => fail('no get'),
  freeCreated: (_) => freed?.call(),
  freeUsed: (_) => freed?.call(),
  errorName: (result) =>
      (result == _exists ? 'InvalidStateError' : 'NotAllowedError')
          .toNativeUtf16(),
);

final _exists = 0x8009000F.toSigned(32);
final _window = Pointer<Void>.fromAddress(7);
final _cancelId = Pointer<Uint8>.fromAddress(8);

void main() {
  final creation = {
    'challenge': 'Y2hhbGxlbmdl',
    'rp': {'id': 'syncter.test', 'name': 'Syncter'},
    'user': {
      'id': _text([1, 2, 3]),
      'name': 'a@example.com',
      'displayName': 'A',
    },
    'pubKeyCredParams': [
      {'type': 'public-key', 'alg': -7},
      {'type': 'public-key', 'alg': -257},
    ],
    'timeout': 1000,
    'excludeCredentials': [
      {
        'type': 'public-key',
        'id': _text([9, 9]),
      },
    ],
    'authenticatorSelection': {
      'residentKey': 'preferred',
      'userVerification': 'preferred',
    },
    'extensions': {
      'prf': {
        'eval': {
          'first': _text([5, 6, 7]),
        },
      },
    },
  };

  test('a new passkey: the request reaches Windows, the answer comes back', () {
    var freed = 0;
    late List<int> clientJson;
    final dll = _dll(
      freed: () => freed++,
      create: (window, rp, user, parameters, client, options, answer) {
        expect(window, _window);
        expect(rp.ref.id.toDartString(), 'syncter.test');
        expect(rp.ref.name.toDartString(), 'Syncter');
        expect(user.ref.id.asTypedList(user.ref.idLength), [1, 2, 3]);
        expect(user.ref.name.toDartString(), 'a@example.com');
        expect(user.ref.displayName.toDartString(), 'A');
        expect(
          [
            for (var i = 0; i < parameters.ref.count; i++)
              parameters.ref.list[i].algorithm,
          ],
          [-7, -257],
        );
        expect(client.ref.hash.toDartString(), 'SHA-256');
        clientJson = List.of(
          client.ref.json.asTypedList(client.ref.jsonLength),
        );
        final request = options.ref;
        expect(request.version, 8);
        expect(request.timeout, 1000);
        expect(request.cancelId, _cancelId);
        expect(request.attachment, 0);
        expect(request.requireResidentKey, 0);
        expect(request.preferResidentKey, 1);
        expect(request.userVerification, 2);
        expect(request.exclude.count, 1);
        expect(request.exclude.list.ref.id.asTypedList(2), [9, 9]);
        expect(request.enablePrf, 1);
        expect(request.prf.ref.first.asTypedList(3), [5, 6, 7]);
        answer.value = calloc<WinCreated>()
          ..ref.version = 7
          ..ref.idLength = 2
          ..ref.id = _copy([1, 1])
          ..ref.attestationObjectLength = 3
          ..ref.attestationObject = _copy([2, 2, 2])
          ..ref.prfEnabled = 1
          ..ref.prf = (calloc<WinSalt>()
            ..ref.firstLength = 1
            ..ref.first = _copy([42]));
        return 0;
      },
    );

    final made = dll.create(creation, _window, _cancelId);

    expect(freed, 1);
    expect(jsonDecode(utf8.decode(clientJson)), {
      'type': 'webauthn.create',
      'challenge': 'Y2hhbGxlbmdl',
      'origin': 'https://syncter.test',
      'crossOrigin': false,
    });
    expect(made, {
      'id': _text([1, 1]),
      'rawId': _text([1, 1]),
      'type': 'public-key',
      'response': {
        'clientDataJSON': _text(clientJson),
        'attestationObject': _text([2, 2, 2]),
      },
      'clientExtensionResults': {
        'prf': {
          'enabled': true,
          'results': {
            'first': _text([42]),
          },
        },
      },
    });
  });

  test('a security key, on a Windows that gives no output at once', () {
    final dll = _dll(
      version: 7,
      create: (_, _, _, _, _, options, answer) {
        expect(options.ref.version, 6);
        expect(options.ref.attachment, 2);
        expect(options.ref.preferResidentKey, 0);
        answer.value = calloc<WinCreated>()
          ..ref.version = 6
          ..ref.prfEnabled = 1
          // Not a field of version 6: whatever is there must not be read.
          ..ref.prf = Pointer.fromAddress(1);
        return 0;
      },
    );
    final made = dll.create(
      {
        ...creation,
        'authenticatorSelection': {
          'authenticatorAttachment': 'cross-platform',
          'residentKey': 'discouraged',
        },
      },
      _window,
      _cancelId,
    );
    expect(made['clientExtensionResults'], {
      'prf': {'enabled': true},
    });
  });

  test('an unlock sends the salt of each passkey', () {
    var freed = 0;
    final dll = _dll(
      freed: () => freed++,
      get: (window, rpId, client, options, answer) {
        expect(rpId.toDartString(), 'syncter.test');
        final request = options.ref;
        expect(request.version, 6);
        expect(request.allow.count, 2);
        expect(request.salts.ref.all, nullptr);
        expect(request.salts.ref.count, 2);
        for (var i = 0; i < 2; i++) {
          final it = request.salts.ref.byCredential[i];
          expect(it.id.asTypedList(it.idLength), [i, i]);
          expect(it.salt.ref.first.asTypedList(it.salt.ref.firstLength), [
            10 + i,
          ]);
        }
        answer.value = calloc<WinUsed>()
          ..ref.version = 6
          ..ref.credential.idLength = 2
          ..ref.credential.id = _copy([1, 1])
          ..ref.authenticatorDataLength = 1
          ..ref.authenticatorData = _copy([3])
          ..ref.signatureLength = 1
          ..ref.signature = _copy([4])
          ..ref.userIdLength = 1
          ..ref.userId = _copy([5])
          ..ref.prf = (calloc<WinSalt>()
            ..ref.firstLength = 1
            ..ref.first = _copy([42]));
        return 0;
      },
    );

    final used = dll.get(
      {
        'challenge': 'Y2hhbGxlbmdl',
        'rpId': 'syncter.test',
        'allowCredentials': [
          for (var i = 0; i < 2; i++)
            {
              'type': 'public-key',
              'id': _text([i, i]),
            },
        ],
        'extensions': {
          'prf': {
            'evalByCredential': {
              for (var i = 0; i < 2; i++)
                _text([i, i]): {
                  'first': _text([10 + i]),
                },
            },
          },
        },
      },
      _window,
      _cancelId,
    );

    expect(freed, 1);
    expect(used['id'], _text([1, 1]));
    expect((used['response'] as Map)['authenticatorData'], _text([3]));
    expect((used['response'] as Map)['signature'], _text([4]));
    expect((used['response'] as Map)['userHandle'], _text([5]));
    expect(used['clientExtensionResults'], {
      'prf': {
        'enabled': true,
        'results': {
          'first': _text([42]),
        },
      },
    });
  });

  test('a refusal has the name of the WebAuthn error', () {
    expect(
      () =>
          _dll(create: (_, _, _, _, _, _, _) => _exists)
              .create(creation, _window, _cancelId),
      throwsA(
        isA<WebAuthnError>().having((e) => e.name, 'name', 'InvalidStateError'),
      ),
    );
  });
}

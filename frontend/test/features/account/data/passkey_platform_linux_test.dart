import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/features/account/data/linux_fido2.dart';
import 'package:syncter/src/features/account/data/passkey_platform_base.dart';
import 'package:syncter/src/features/account/data/passkey_platform_linux.dart';

import '../application/passkey_fakes.dart';

/// A plugged in key. [answers] holds a credential or an error for each touch.
class _Keys implements SecurityKeys {
  _Keys({this.plugged = true, this.hasPin = false, this.answers = const []});

  final bool plugged;
  final bool hasPin;
  final List<Object> answers;
  final asked = <({String? id, String? pin, Map<String, dynamic> options})>[];

  @override
  Future<SecurityKey?> find(
    Map<String, dynamic> options, {
    required bool create,
  }) async => plugged
      ? (path: '/dev/hidraw0', hasPin: hasPin, id: create ? null : 'held')
      : null;

  @override
  Future<int?> triesLeft(SecurityKey key) async => 7;

  @override
  Future<Map<String, dynamic>> ask(
    SecurityKey key,
    Map<String, dynamic> options,
    String? pin,
    PasskeyAbort abort,
  ) async {
    asked.add((id: key.id, pin: pin, options: options));
    final answer = answers[asked.length - 1];
    if (answer is Map<String, dynamic>) return answer;
    throw answer;
  }
}

Map<String, dynamic> _made({required bool canOpenKeys}) => {
  'id': 'new',
  'clientExtensionResults': {
    'prf': {'enabled': canOpenKeys},
  },
};

void main() {
  const newKey = {
    'publicKey': {
      'challenge': 'YQ',
      'rp': {'id': 'syncter.test'},
      'authenticatorSelection': {'authenticatorAttachment': 'cross-platform'},
      'extensions': {
        'prf': {
          'eval': {'first': 'c2FsdA'},
        },
      },
    },
  };
  late FakePasskeyPlatform browser;
  late PasskeyAbort abort;
  late List<PasskeyWait?> shown;

  setUp(() {
    browser = FakePasskeyPlatform();
    abort = PasskeyAbort();
    shown = [];
    abort.waiting.addListener(() => shown.add(abort.waiting.value));
  });

  test(
    'without a fitting key the browser does it, and a passkey always',
    () async {
      final none = LinuxPasskeyPlatform(browser, keys: _Keys(plugged: false));
      await none.register(newKey, abort);
      await none.authenticate(const {}, abort);
      expect(browser.prompts, 2);

      final keys = _Keys();
      await LinuxPasskeyPlatform(browser, keys: keys).register(const {
        'publicKey': {'authenticatorSelection': <String, dynamic>{}},
      }, abort);
      expect(browser.prompts, 3);
      expect(keys.asked, isEmpty);
    },
  );

  test(
    'a new key is touched twice with one PIN, and can open backups',
    () async {
      final keys = _Keys(
        hasPin: true,
        answers: [
          _made(canOpenKeys: true),
          {
            'clientExtensionResults': {
              'prf': {
                'enabled': true,
                'results': {'first': 'b3V0'},
              },
            },
          },
        ],
      );
      final result = LinuxPasskeyPlatform(
        browser,
        keys: keys,
      ).register(newKey, abort);
      await pumpEventQueue();
      (abort.waiting.value! as PinWait).answer('1234');

      expect(await result, {
        'id': 'new',
        'clientExtensionResults': {
          'prf': {
            'enabled': true,
            'results': {'first': 'b3V0'},
          },
        },
      });
      expect(
        [for (final ask in keys.asked) (ask.id, ask.pin)],
        [(null, '1234'), ('new', '1234')],
      );
      expect(keys.asked.last.options['rpId'], 'syncter.test');
      expect(shown.map((wait) => wait.runtimeType), [
        PinWait,
        TouchWait,
        TouchWait,
        Null,
      ]);
      expect((shown[2]! as TouchWait).again, isTrue);
      expect(browser.prompts, 0);
    },
  );

  test('without the second touch the new key is a second step only', () async {
    final result = await LinuxPasskeyPlatform(
      browser,
      keys: _Keys(
        answers: [
          _made(canOpenKeys: true),
          const SecurityKeyError(SecurityKeyError.noTouch),
        ],
      ),
    ).register(newKey, abort);
    expect(result!['clientExtensionResults'], {
      'prf': {'enabled': false},
    });
  });

  test('a wrong PIN is asked again with the tries left', () async {
    final keys = _Keys(
      hasPin: true,
      answers: [
        const SecurityKeyError(SecurityKeyError.wrongPin),
        {'id': 'held'},
      ],
    );
    final result = LinuxPasskeyPlatform(
      browser,
      keys: keys,
    ).authenticate(const {}, abort);
    await pumpEventQueue();
    expect((abort.waiting.value! as PinWait).triesLeft, isNull);
    (abort.waiting.value! as PinWait).answer('1111');
    await pumpEventQueue();
    expect((abort.waiting.value! as PinWait).triesLeft, 7);
    (abort.waiting.value! as PinWait).answer('1234');
    expect(await result, {'id': 'held'});
  });

  test('a cancel at the PIN asks the key nothing', () async {
    final keys = _Keys(hasPin: true);
    final result = LinuxPasskeyPlatform(
      browser,
      keys: keys,
    ).authenticate(const {}, abort);
    await pumpEventQueue();
    abort.abort();
    expect(await result, isNull);
    expect(keys.asked, isEmpty);
    expect(abort.waiting.value, isNull);
  });

  test('no touch in time is a cancel; other refusals say why', () async {
    Future<Object?> with_(int code) => LinuxPasskeyPlatform(
      browser,
      keys: _Keys(answers: [SecurityKeyError(code)]),
    ).authenticate(const {}, abort);

    expect(await with_(SecurityKeyError.noTouch), isNull);
    expect(await with_(SecurityKeyError.timeout), isNull);
    for (final (code, name) in [
      (SecurityKeyError.excluded, 'passkey_exists'),
      (SecurityKeyError.pinPaused, 'security_key_paused'),
      (SecurityKeyError.pinBlocked, 'security_key_blocked'),
      (0x7f, 'passkey_prompt_failed'),
    ]) {
      await expectLater(
        with_(code),
        throwsA(isA<FfiException>().having((e) => e.code, 'code', name)),
      );
    }
  });

  test('CBOR: what the server reads, and what the key wrote', () {
    expect(attestationObject([0x41, 9]), [
      0xa3, //
      0x63, 0x66, 0x6d, 0x74, 0x64, 0x6e, 0x6f, 0x6e, 0x65, //
      0x67, 0x61, 0x74, 0x74, 0x53, 0x74, 0x6d, 0x74, 0xa0, //
      0x68, 0x61, 0x75, 0x74, 0x68, 0x44, 0x61, 0x74, 0x61, 0x41, 9,
    ]);
    expect(insideByteString([0x41, 9]), [9]);
    expect(insideByteString([0x58, 1, 9]), [9]);
    expect(insideByteString([0x59, 0, 1, 9]), [9]);
  });
}

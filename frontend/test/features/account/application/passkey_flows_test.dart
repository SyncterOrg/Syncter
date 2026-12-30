import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/application/passkey_flows.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/passkey_platform_base.dart';

import 'passkey_fakes.dart';

/// Answers a new passkey with [made], and its first use with [used].
class _Platform implements PasskeyPlatform {
  _Platform(this.made, {this.used});

  final Map<String, dynamic> made;
  final Map<String, dynamic>? used;
  Map<String, dynamic>? asked;

  /// The screen's Cancel while the second prompt is open.
  bool cancelled = false;

  @override
  PasskeyPlatform? get browser => null;

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) async => {'id': 'new', 'clientExtensionResults': made};

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) async {
    asked = options['publicKey'] as Map<String, dynamic>;
    if (cancelled) abort.abort();
    final results = used;
    return results == null ? null : {'clientExtensionResults': results};
  }
}

void main() {
  const salt = {
    'prf': {
      'eval': {'first': 'c2FsdA'},
    },
  };
  const output = {
    'prf': {
      'results': {'first': 'b3V0'},
    },
  };

  /// Adds a passkey and answers the extension results the engine got.
  Future<Object?> add(_Platform platform) async {
    final engine = PasskeyEngine();
    await addPasskeyFlow(
      engine: EngineAccount(
        serverUrl: () async => 'https://server.test',
        platform: 'web',
        call: engine.call,
      ),
      platform: platform,
      abort: PasskeyAbort(),
      options: {
        'publicKey': {
          'rp': {'id': 'syncter.test'},
          'extensions': salt,
        },
      },
    );
    final input = engine.input('AccountPasskeyRegisterFinish')!;
    return (input['credential'] as Map)['clientExtensionResults'];
  }

  test('a passkey that only says it can open keys is used once', () async {
    final platform = _Platform({
      'prf': {'enabled': true},
    }, used: output);

    expect(await add(platform), output);
    expect(platform.asked, containsPair('rpId', 'syncter.test'));
    expect(platform.asked, containsPair('extensions', salt));
    expect(platform.asked!['allowCredentials'], [
      {'type': 'public-key', 'id': 'new'},
    ]);
  });

  test('one that cannot, or gave its output already, is not', () async {
    for (final made in [
      {
        'prf': {'enabled': false},
      },
      output,
    ]) {
      final platform = _Platform(made);
      expect(await add(platform), made);
      expect(platform.asked, isNull);
    }
  });

  test('a closed second prompt still adds the passkey', () async {
    const made = {
      'prf': {'enabled': true},
    };
    expect(await add(_Platform(made)), made);
  });

  test('Cancel during the second prompt adds nothing', () async {
    final engine = PasskeyEngine();
    final added = await addPasskeyFlow(
      engine: EngineAccount(
        serverUrl: () async => 'https://server.test',
        platform: 'web',
        call: engine.call,
      ),
      platform: _Platform({
        'prf': {'enabled': true},
      })..cancelled = true,
      abort: PasskeyAbort(),
      options: {
        'publicKey': {
          'rp': {'id': 'syncter.test'},
          'extensions': salt,
        },
      },
    );
    expect(added, isNull);
    expect(engine.input('AccountPasskeyRegisterFinish')?['credential'], isNull);
  });
}

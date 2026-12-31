import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/features/account/data/passkey_platform_base.dart';
import 'package:syncter/src/features/account/data/passkey_platform_system.dart';

import '../application/passkey_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/passkeys');
  const platform = SystemPasskeyPlatform();
  final calls = <MethodCall>[];

  void answer(Future<Object?> Function(MethodCall call) handler) {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call);
          return handler(call);
        });
  }

  test('the phone gets the public key options and answers JSON', () async {
    answer((_) async => '{"id":"key","type":"public-key"}');

    final credential = await platform.authenticate({
      'publicKey': {'challenge': 'YQ', 'rpId': 'syncter.test'},
    }, PasskeyAbort());

    expect(credential, {'id': 'key', 'type': 'public-key'});
    expect(calls.single.method, 'authenticate');
    expect(jsonDecode(calls.single.arguments as String), {
      'challenge': 'YQ',
      'rpId': 'syncter.test',
    });
  });

  test('a closed prompt answers null, a failure keeps its code', () async {
    answer((_) async => throw PlatformException(code: 'cancelled'));
    expect(await platform.register(const {}, PasskeyAbort()), isNull);

    answer((_) async => throw PlatformException(code: 'passkey_exists'));
    await expectLater(
      platform.register(const {}, PasskeyAbort()),
      throwsA(
        isA<FfiException>().having((e) => e.code, 'code', 'passkey_exists'),
      ),
    );
  });

  test('where the system refuses the app, the browser takes over', () async {
    answer(
      (_) async => throw PlatformException(code: 'passkey_app_not_linked'),
    );
    final browser = FakePasskeyPlatform();
    final platform = SystemPasskeyPlatform(browser: browser);

    expect(await platform.register(const {}, PasskeyAbort()), isNotNull);
    expect(await platform.authenticate(const {}, PasskeyAbort()), isNotNull);
    expect(browser.prompts, 2);
    // Phones have no such way.
    await expectLater(
      const SystemPasskeyPlatform().register(const {}, PasskeyAbort()),
      throwsA(isA<FfiException>()),
    );
  });

  test('an abort closes the prompt and answers null at once', () async {
    final open = Completer<Object?>();
    answer((call) => call.method == 'cancel' ? Future.value() : open.future);
    final abort = PasskeyAbort();

    final result = platform.register(const {}, abort);
    abort.abort();

    expect(await result, isNull);
    expect([for (final call in calls) call.method], ['register', 'cancel']);
  });
}

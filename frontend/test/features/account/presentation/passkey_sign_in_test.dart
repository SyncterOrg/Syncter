import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/data/passkey_platform_base.dart';
import 'package:syncter/src/features/account/presentation/add_device_screen.dart';
import 'package:syncter/src/features/account/presentation/passkey_wait.dart';
import 'package:syncter/src/features/account/presentation/second_step_screen.dart';

import '../application/passkey_fakes.dart';

SecondStepScreen _step(List<String> methods) =>
    SecondStepScreen(methods: methods, onSignedIn: (_) async {}, onBack: () {});

void main() {
  group('passkey as a second sign-in step', () {
    testWidgets('a passkey prompt finishes the sign-in step', (tester) async {
      final engine = PasskeyEngine();
      final platform = FakePasskeyPlatform();
      await pumpPasskeys(tester, engine, platform, _step(['totp', 'passkey']));

      await tester.tap(find.byKey(SecondStepKeys.passkey));
      await settle(tester);

      expect(platform.prompts, 1);
      expect(engine.count('AccountSignInPasskeyBegin'), 1);
      expect(engine.count('AccountSignInPasskeyFinish'), 1);
      expect(engine.input('AccountSignInPasskeyFinish'), {
        'credential': {'id': 'credential', 'type': 'public-key'},
      });
    });

    testWidgets('a cancelled prompt returns to the choices', (tester) async {
      final engine = PasskeyEngine();
      final platform = FakePasskeyPlatform(onPrompt: (abort) async => null);
      await pumpPasskeys(tester, engine, platform, _step(['totp', 'passkey']));

      await tester.tap(find.byKey(SecondStepKeys.passkey));
      await settle(tester);

      expect(engine.input('AccountSignInPasskeyBegin'), isNotNull);
      // The cancel reaches the engine, and no credential does.
      expect(engine.input('AccountSignInPasskeyFinish'), {'cancelled': true});
      expect(engine.count('AccountSignInPasskeyFinish'), 1);
      // The choices are still there: the code field and the passkey link.
      expect(find.byKey(SecondStepKeys.code), findsOneWidget);
      expect(find.byKey(SecondStepKeys.passkey), findsOneWidget);
    });

    testWidgets('after a closed system prompt the browser can finish it', (
      tester,
    ) async {
      final engine = PasskeyEngine();
      final browser = FakePasskeyPlatform();
      await pumpPasskeys(
        tester,
        engine,
        FakePasskeyPlatform(browser: browser, onPrompt: (_) async => null),
        _step(['totp', 'passkey']),
      );
      expect(find.byKey(SecondStepKeys.passkeyInBrowser), findsNothing);

      await tester.tap(find.byKey(SecondStepKeys.passkey));
      await settle(tester);
      await tester.tap(find.byKey(SecondStepKeys.passkeyInBrowser));
      await settle(tester);

      expect(browser.prompts, 1);
      expect(engine.input('AccountSignInPasskeyFinish'), {
        'credential': {'id': 'credential', 'type': 'public-key'},
      });
    });

    testWidgets(
      'while the browser has the prompt, Cancel gives the choices back',
      (tester) async {
        final engine = PasskeyEngine();
        var opened = 0;
        final platform = FakePasskeyPlatform(
          onPrompt: (abort) {
            final answer = Completer<Map<String, dynamic>?>();
            abort.waiting.value = BrowserWait(() async => ++opened > 0);
            abort.onAbort(() {
              abort.waiting.value = null;
              answer.complete();
            });
            return answer.future;
          },
        );
        await pumpPasskeys(
          tester,
          engine,
          platform,
          _step(['totp', 'passkey']),
        );
        await tester.tap(find.byKey(SecondStepKeys.passkey));
        await settle(tester);
        expect(find.text('Continue in your browser'), findsOneWidget);

        await tester.tap(find.byKey(PasskeyWaitKeys.again));
        await settle(tester);
        expect(opened, 1);

        await tester.tap(find.byKey(PasskeyWaitKeys.cancel));
        await settle(tester);
        expect(platform.aborts, 1);
        expect(find.text('Continue in your browser'), findsNothing);
        expect(engine.input('AccountSignInPasskeyFinish'), {'cancelled': true});
        expect(find.byKey(SecondStepKeys.verify), findsOneWidget);
      },
    );

    testWidgets(
      'a security key asks for its PIN, again after a wrong one, then '
      'for a touch',
      (tester) async {
        final engine = PasskeyEngine();
        final pins = <String>[];
        final touched = Completer<void>();
        final platform = FakePasskeyPlatform(
          onPrompt: (abort) async {
            for (final left in [null, 2, 1]) {
              final pin = Completer<String>();
              abort.waiting.value = PinWait(pin.complete, triesLeft: left);
              pins.add(await pin.future);
            }
            abort.waiting.value = const TouchWait();
            await touched.future;
            abort.waiting.value = null;
            return {'id': 'credential', 'type': 'public-key'};
          },
        );
        await pumpPasskeys(
          tester,
          engine,
          platform,
          _step(['totp', 'passkey']),
        );
        await tester.tap(find.byKey(SecondStepKeys.passkey));
        await settle(tester);

        Future<void> send(String pin) async {
          await tester.enterText(find.byKey(PasskeyWaitKeys.pin), pin);
          await tester.tap(find.byKey(PasskeyWaitKeys.sendPin));
          await settle(tester);
        }

        // An empty PIN is not sent.
        await send('');
        expect(pins, isEmpty);
        await send('1111');
        expect(find.text('That PIN is wrong. 2 tries left.'), findsOneWidget);
        await send('2222');
        expect(find.text('That PIN is wrong. One try left.'), findsOneWidget);
        await send('1234');
        expect(pins, ['1111', '2222', '1234']);
        expect(find.text('Touch your security key'), findsOneWidget);

        touched.complete();
        await settle(tester);
        expect(find.text('Touch your security key'), findsNothing);
        expect(engine.count('AccountSignInPasskeyFinish'), 1);
      },
    );

    testWidgets('the sheet closes itself when the browser answered', (
      tester,
    ) async {
      final engine = PasskeyEngine();
      final answer = Completer<Map<String, dynamic>?>();
      late PasskeyAbort waiting;
      final platform = FakePasskeyPlatform(
        onPrompt: (abort) {
          waiting = abort;
          abort.waiting.value = BrowserWait(() async => true);
          return answer.future;
        },
      );
      await pumpPasskeys(tester, engine, platform, _step(['totp', 'passkey']));
      await tester.tap(find.byKey(SecondStepKeys.passkey));
      await settle(tester);

      waiting.waiting.value = null;
      answer.complete({'id': 'credential', 'type': 'public-key'});
      await settle(tester);

      expect(platform.aborts, 0);
      expect(find.text('Continue in your browser'), findsNothing);
      expect(engine.count('AccountSignInPasskeyFinish'), 1);
    });

    testWidgets('the passkey link is hidden when the step does not offer it', (
      tester,
    ) async {
      await pumpPasskeys(
        tester,
        PasskeyEngine(),
        FakePasskeyPlatform(),
        _step(['totp']),
      );
      expect(find.byKey(SecondStepKeys.passkey), findsNothing);
    });
  });

  group('opening keys with a passkey', () {
    testWidgets('a passkey with a key copy opens the keys on this device', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
      );
      final platform = FakePasskeyPlatform();
      await pumpPasskeys(tester, engine, platform, const AddDeviceScreen());

      await tester.tap(find.text('Use another way'));
      await settle(tester);
      expect(find.byKey(AddDeviceKeys.passkey), findsOneWidget);

      await tester.tap(find.byKey(AddDeviceKeys.passkey));
      await settle(tester);

      expect(engine.count('AccountPasskeyUnlockBegin'), 1);
      expect(engine.count('AccountPasskeyUnlockFinish'), 1);
      expect(platform.prompts, 1);
    });

    testWidgets('no passkey with a key copy hides the passkey way', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Old phone', prfCopy: false)],
      );
      await pumpPasskeys(
        tester,
        engine,
        FakePasskeyPlatform(),
        const AddDeviceScreen(),
      );

      await tester.tap(find.text('Use another way'));
      await settle(tester);
      expect(find.byKey(AddDeviceKeys.passkey), findsNothing);
    });

    testWidgets('a closed system prompt offers the browser, which opens them', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
      );
      final browser = FakePasskeyPlatform();
      await pumpPasskeys(
        tester,
        engine,
        FakePasskeyPlatform(browser: browser, onPrompt: (_) async => null),
        const AddDeviceScreen(),
      );
      await tester.tap(find.text('Use another way'));
      await settle(tester);
      expect(find.byKey(AddDeviceKeys.passkeyInBrowser), findsNothing);

      await tester.tap(find.byKey(AddDeviceKeys.passkey));
      await settle(tester);
      await tester.tap(find.byKey(AddDeviceKeys.passkeyInBrowser));
      await settle(tester);

      expect(browser.prompts, 1);
      expect(engine.input('AccountPasskeyUnlockFinish'), {
        'credential': {'id': 'credential', 'type': 'public-key'},
      });
    });
  });
}

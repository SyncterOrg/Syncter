import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/presentation/add_device_screen.dart';
import 'package:syncter/src/features/account/presentation/browser_sign_in_continue.dart';

import '../application/passkey_fakes.dart';

void main() {
  group('passkey as a second sign-in step', () {
    testWidgets('a passkey prompt finishes the sign-in step', (tester) async {
      final engine = PasskeyEngine();
      final platform = FakePasskeyPlatform();
      await pumpPasskeys(
        tester,
        engine,
        platform,
        const BrowserTwoStepScreen(methods: ['totp', 'passkey']),
      );

      await tester.tap(find.byKey(BrowserContinueKeys.passkey));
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
      await pumpPasskeys(
        tester,
        engine,
        platform,
        const BrowserTwoStepScreen(methods: ['totp', 'passkey']),
      );

      await tester.tap(find.byKey(BrowserContinueKeys.passkey));
      await settle(tester);

      expect(engine.input('AccountSignInPasskeyBegin'), isNotNull);
      // The cancel reaches the engine, and no credential does.
      expect(engine.input('AccountSignInPasskeyFinish'), {'cancelled': true});
      expect(engine.count('AccountSignInPasskeyFinish'), 1);
      // The choices are still there: the code field and the passkey link.
      expect(find.byKey(BrowserContinueKeys.code), findsOneWidget);
      expect(find.byKey(BrowserContinueKeys.passkey), findsOneWidget);
    });

    testWidgets('the passkey link is hidden when the step does not offer it', (
      tester,
    ) async {
      await pumpPasskeys(
        tester,
        PasskeyEngine(),
        FakePasskeyPlatform(),
        const BrowserTwoStepScreen(methods: ['totp']),
      );
      expect(find.byKey(BrowserContinueKeys.passkey), findsNothing);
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

    testWidgets('a phone or desktop build hides the passkey way', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
      );
      await pumpPasskeys(
        tester,
        engine,
        FakePasskeyPlatform(supported: false),
        const AddDeviceScreen(),
      );

      await tester.tap(find.text('Use another way'));
      await settle(tester);
      expect(find.byKey(AddDeviceKeys.passkey), findsNothing);
    });
  });
}

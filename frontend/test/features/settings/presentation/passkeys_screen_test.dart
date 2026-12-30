import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/application/two_step_status_provider.dart';
import 'package:syncter/src/features/settings/presentation/passkeys_screen.dart';
import 'package:syncter/src/features/settings/presentation/two_step_screen.dart';

import '../../account/application/passkey_fakes.dart';

Future<void> _pumpScreen(
  WidgetTester tester,
  PasskeyEngine engine,
  FakePasskeyPlatform platform, {
  Size size = const Size(390, 844),
}) {
  return pumpPasskeys(
    tester,
    engine,
    platform,
    const PasskeysScreen(),
    size: size,
  ).then((_) {});
}

/// Waits for [finder] to appear, for at most about two seconds.
Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsWidgets);
}

void main() {
  group('passkeys screen', () {
    testWidgets('empty state offers both adds at 360 and 1280 wide', (
      tester,
    ) async {
      for (final size in passkeySizes) {
        await _pumpScreen(
          tester,
          PasskeyEngine(),
          FakePasskeyPlatform(),
          size: size,
        );
        expect(find.text('No keys yet'), findsOneWidget);
        expect(find.byKey(PasskeysKeys.addPasskey), findsOneWidget);
        expect(find.byKey(PasskeysKeys.addSecurityKey), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('one passkey and one security key, each in its section', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [
          passkeyJson(
            id: 'p1',
            name: 'Synced passkey',
            provider: 'Google Password Manager',
          ),
          passkeyJson(id: 'k1', name: 'Work key', kind: 'security_key'),
        ],
      );
      for (final size in passkeySizes) {
        await _pumpScreen(tester, engine, FakePasskeyPlatform(), size: size);
        expect(find.text('PASSKEYS'), findsOneWidget);
        expect(find.text('SECURITY KEYS'), findsOneWidget);
        expect(find.text('Synced passkey'), findsOneWidget);
        expect(find.text('Work key'), findsOneWidget);
        expect(
          find.textContaining('Google Password Manager · Added'),
          findsOneWidget,
        );
        expect(find.textContaining('Security key · Added'), findsOneWidget);
        expect(find.byKey(PasskeysKeys.addPasskeyLink), findsOneWidget);
        expect(find.byKey(PasskeysKeys.addKeyLink), findsOneWidget);
        expect(find.byKey(PasskeysKeys.addPasskey), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('adding a passkey runs the prompt, then names it', (
      tester,
    ) async {
      final engine = PasskeyEngine();
      final platform = FakePasskeyPlatform();
      await _pumpScreen(tester, engine, platform);

      await tester.tap(find.byKey(PasskeysKeys.addPasskey));
      await settle(tester);
      expect(platform.prompts, 1);
      expect(engine.input('AccountPasskeyRegisterBegin'), {
        'kind': 'passkey',
        'name': 'Passkey',
      });
      expect(find.text('Name this passkey'), findsOneWidget);

      await tester.enterText(find.byKey(PasskeysKeys.nameField), '  Pixel 9 ');
      await tester.tap(find.byKey(PasskeysKeys.nameSave));
      await settle(tester);

      expect(engine.count('AccountPasskeyRegisterFinish'), 1);
      expect(engine.input('AccountPasskeyRename'), {
        'id': 'new-1',
        'name': 'Pixel 9',
      });
      expect(find.text('Pixel 9'), findsOneWidget);
    });

    testWidgets('adding and removing a key read the two-step status again', (
      tester,
    ) async {
      final engine = PasskeyEngine();
      final container = await pumpPasskeys(
        tester,
        engine,
        FakePasskeyPlatform(),
        const PasskeysScreen(),
      );
      // The banner "2FA is off" in Settings, under this screen, watches it.
      container.listen(accountTwoStepStatusProvider, (_, _) {});
      await settle(tester);
      expect(engine.count('AccountTwoStepStatus'), 1);

      await tester.tap(find.byKey(PasskeysKeys.addPasskey));
      await settle(tester);
      await tester.tap(find.byKey(PasskeysKeys.nameSave));
      await settle(tester);
      expect(engine.count('AccountTwoStepStatus'), 2);

      await tester.tap(find.byKey(PasskeysKeys.remove('new-1')));
      await settle(tester);
      await tester.enterText(find.byKey(TwoStepKeys.code), '12345678');
      await tester.pump();
      await tester.tap(find.byKey(TwoStepKeys.submit));
      await settle(tester);
      expect(engine.count('AccountTwoStepStatus'), 3);
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
    });

    testWidgets('another key asks for a code before the prompt', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
      );
      final platform = FakePasskeyPlatform();
      await _pumpScreen(tester, engine, platform);

      for (final (link, kind, title, naming) in [
        (
          PasskeysKeys.addPasskeyLink,
          'passkey',
          'Add a passkey',
          'Name this passkey',
        ),
        (
          PasskeysKeys.addKeyLink,
          'security_key',
          'Add a security key',
          'Name this security key',
        ),
      ]) {
        final before = platform.prompts;
        await tester.tap(find.byKey(link));
        await settle(tester);
        expect(find.text(title), findsOneWidget);
        expect(platform.prompts, before);

        await tester.enterText(find.byKey(TwoStepKeys.code), '12345678');
        await tester.pump();
        await tester.tap(find.byKey(TwoStepKeys.submit));
        await _until(tester, find.text(naming));
        await settle(tester);
        expect(platform.prompts, before + 1);
        expect(engine.input('AccountPasskeyRegisterBegin'), {
          'kind': kind,
          'name': kind == 'passkey' ? 'Passkey' : 'Security key',
          'code': '12345678',
        });
        await tester.tap(find.byKey(PasskeysKeys.nameSave));
        await settle(tester);
      }
      expect(engine.passkeys, hasLength(3));
    });

    testWidgets('a security key shows two steps; Cancel aborts at each', (
      tester,
    ) async {
      final engine = PasskeyEngine();
      final platform = FakePasskeyPlatform(
        onPrompt: (abort) {
          // Waits until the screen aborts, as the browser prompt does.
          final answer = Completer<Map<String, dynamic>?>();
          abort.onAbort(() => answer.complete(null));
          return answer.future;
        },
      );
      await _pumpScreen(tester, engine, platform);

      // Cancel at step 1.
      await tester.tap(find.byKey(PasskeysKeys.addSecurityKey));
      await settle(tester);
      expect(find.text('Insert your security key'), findsOneWidget);
      expect(find.text('Step 1 of 2'), findsOneWidget);
      await tester.tap(find.byKey(PasskeysKeys.promptCancel));
      await settle(tester);
      expect(platform.aborts, 1);
      expect(find.text('Insert your security key'), findsNothing);
      expect(engine.input('AccountPasskeyRegisterFinish'), {'cancelled': true});
      expect(engine.count('AccountPasskeyRegisterFinish'), 1);

      // Cancel at step 2.
      await tester.tap(find.byKey(PasskeysKeys.addSecurityKey));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.text('Touch your security key'), findsOneWidget);
      expect(find.text('Step 2 of 2'), findsOneWidget);
      await tester.tap(find.byKey(PasskeysKeys.promptCancel));
      await settle(tester);
      expect(platform.aborts, 2);
      expect(find.text('Touch your security key'), findsNothing);
      expect(engine.count('AccountPasskeyRegisterFinish'), 2);
      expect(engine.input('AccountPasskeyRegisterFinish'), {'cancelled': true});
      expect(engine.count('AccountPasskeyRename'), 0);
    });

    testWidgets('a finished security key is named and listed', (tester) async {
      final engine = PasskeyEngine();
      final platform = FakePasskeyPlatform();
      await _pumpScreen(tester, engine, platform);

      await tester.tap(find.byKey(PasskeysKeys.addSecurityKey));
      await _until(tester, find.text('Name this security key'));
      await settle(tester);
      await tester.enterText(find.byKey(PasskeysKeys.nameField), 'Office key');
      await tester.tap(find.byKey(PasskeysKeys.nameSave));
      await settle(tester);

      expect(
        engine.input('AccountPasskeyRegisterBegin')?['kind'],
        'security_key',
      );
      expect(find.text('Office key'), findsOneWidget);
      expect(find.text('SECURITY KEYS'), findsOneWidget);
    });

    testWidgets('a passkey saved without PRF says it cannot open backups', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Old phone', prfCopy: false)],
      );
      await _pumpScreen(tester, engine, FakePasskeyPlatform());
      expect(
        find.textContaining("Works for signing in. Can't open backups."),
        findsOneWidget,
      );
    });

    testWidgets('a new passkey without PRF gets the same note in a toast', (
      tester,
    ) async {
      final engine = PasskeyEngine(prfSupported: false);
      await _pumpScreen(tester, engine, FakePasskeyPlatform());

      await tester.tap(find.byKey(PasskeysKeys.addPasskey));
      await settle(tester);
      await tester.tap(find.byKey(PasskeysKeys.nameSave));
      await settle(tester);

      expect(
        find.text("Saved. Works for signing in. Can't open backups."),
        findsOneWidget,
      );
    });

    testWidgets('rename from the row', (tester) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
      );
      await _pumpScreen(tester, engine, FakePasskeyPlatform());

      await tester.tap(find.byKey(PasskeysKeys.row('p1')));
      await settle(tester);
      expect(find.text('Rename passkey'), findsOneWidget);
      await tester.enterText(find.byKey(PasskeysKeys.nameField), 'Work phone');
      await tester.tap(find.byKey(PasskeysKeys.nameSave));
      await settle(tester);

      expect(engine.input('AccountPasskeyRename'), {
        'id': 'p1',
        'name': 'Work phone',
      });
      expect(find.text('Work phone'), findsOneWidget);
    });

    testWidgets('removing a key asks for a code, at 320 px and larger text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
      );
      await _pumpScreen(
        tester,
        engine,
        FakePasskeyPlatform(),
        size: const Size(320, 640),
      );

      await tester.tap(find.byKey(PasskeysKeys.remove('p1')));
      await settle(tester);
      expect(find.text('Remove Synced passkey?'), findsOneWidget);
      expect(engine.count('AccountPasskeyRemove'), 0);

      await tester.ensureVisible(find.byKey(TwoStepKeys.sendCode));
      await tester.tap(find.byKey(TwoStepKeys.sendCode));
      await settle(tester);
      expect(engine.count('AccountTwoStepEmailSend'), 1);
      expect(tester.takeException(), isNull);

      await tester.enterText(find.byKey(TwoStepKeys.code), '12345678');
      await tester.pump();
      await tester.ensureVisible(find.byKey(TwoStepKeys.submit));
      await tester.tap(find.byKey(TwoStepKeys.submit));
      await settle(tester);
      expect(engine.input('AccountPasskeyRemove'), {
        'id': 'p1',
        'code': '12345678',
      });
      expect(find.text('Removed Synced passkey'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
    });

    testWidgets('a refused removal says why and keeps the key', (tester) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
        failures: const {'AccountPasskeyRemove': 'invalid_code'},
      );
      await _pumpScreen(tester, engine, FakePasskeyPlatform());
      await tester.tap(find.byKey(PasskeysKeys.remove('p1')));
      await settle(tester);
      await tester.enterText(find.byKey(TwoStepKeys.code), '000000');
      await tester.pump();
      await tester.tap(find.byKey(TwoStepKeys.submit));
      await settle(tester);
      expect(
        find.text('The code could not be verified. Check it and try again.'),
        findsOneWidget,
      );
      expect(find.text('Synced passkey'), findsOneWidget);
    });

    testWidgets('a name that was not saved does not hide the added key', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        failures: const {'AccountPasskeyRename': 'network_error'},
      );
      await _pumpScreen(tester, engine, FakePasskeyPlatform());
      await tester.tap(find.byKey(PasskeysKeys.addPasskey));
      await settle(tester);
      await tester.enterText(find.byKey(PasskeysKeys.nameField), 'Pixel 9');
      await tester.tap(find.byKey(PasskeysKeys.nameSave));
      await settle(tester);
      expect(
        find.text(
          "Added, but the name wasn't saved. Tap the key to rename it.",
        ),
        findsOneWidget,
      );
      expect(find.text("Couldn't add the passkey. Try again."), findsNothing);
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
    });

    testWidgets('the system back stops a waiting security key prompt', (
      tester,
    ) async {
      final platform = FakePasskeyPlatform(
        onPrompt: (abort) {
          final answer = Completer<Map<String, dynamic>?>();
          abort.onAbort(() => answer.complete(null));
          return answer.future;
        },
      );
      await _pumpScreen(tester, PasskeyEngine(), platform);
      await tester.tap(find.byKey(PasskeysKeys.addSecurityKey));
      await settle(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(platform.aborts, 1);
      expect(find.text('Insert your security key'), findsNothing);
    });

    testWidgets('phone and desktop hide Add and say adding needs the web app', (
      tester,
    ) async {
      final engine = PasskeyEngine(
        passkeys: [passkeyJson(id: 'p1', name: 'Synced passkey')],
      );
      final platform = FakePasskeyPlatform(supported: false);
      await _pumpScreen(tester, engine, platform);

      expect(find.byKey(PasskeysKeys.addPasskeyLink), findsNothing);
      expect(find.byKey(PasskeysKeys.addKeyLink), findsNothing);
      expect(find.byKey(PasskeysKeys.webOnly), findsOneWidget);
      expect(
        find.text('Adding a passkey needs the web app for now.'),
        findsOneWidget,
      );
      // Rename and remove still work.
      expect(find.byKey(PasskeysKeys.remove('p1')), findsOneWidget);

      await _pumpScreen(tester, PasskeyEngine(), platform);
      expect(find.byKey(PasskeysKeys.addPasskey), findsNothing);
      expect(find.byKey(PasskeysKeys.addSecurityKey), findsNothing);
      expect(
        find.text('Adding a passkey needs the web app for now.'),
        findsOneWidget,
      );
    });
  });
}

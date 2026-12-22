import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/settings/presentation/security_screen.dart';
import 'package:syncter/src/features/settings/presentation/two_step_screen.dart';

/// The smallest one also gets larger text, see [_pump].
const _sizes = [Size(320, 640), Size(360, 800), Size(1280, 800)];

/// A fake engine: answers the account exports the two-step screens use. Each
/// export named in [failures] answers with that error code instead.
class _TwoStepEngine {
  _TwoStepEngine({
    this.totp = false,
    this.email = false,
    this.failures = const {},
  });

  bool totp;
  bool email;
  bool device = false;
  final Map<String, String> failures;
  final List<(String, Map<String, dynamic>)> calls = [];
  final List<String> codes = ['ABCDE-12345', 'FGHIJ-67890'];

  List<String> exports() => [for (final call in calls) call.$1];

  Map<String, dynamic>? input(String export) {
    for (final call in calls.reversed) {
      if (call.$1 == export) return call.$2;
    }
    return null;
  }

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    final failure = failures[export];
    if (failure != null) {
      return {'success': false, 'code': failure, 'error': 'engine refused'};
    }
    // As the server does: another second step needs a code from one that is on.
    if ((totp || email || device) &&
        input['code'] == null &&
        (export == 'AccountTwoStepAppSetup' ||
            export == 'AccountTwoStepDeviceEnable')) {
      return {
        'success': false,
        'code': 'second_step_required',
        'error': 'engine refused',
      };
    }
    final data = switch (export) {
      'AccountStatus' => {
        'vaultOpen': true,
        'signedIn': true,
        'email': 'alex@example.test',
        'emailVerified': true,
        'bundleOpen': true,
        'setupPending': false,
        'mfaPending': false,
        'recoveryKeyUnconfirmed': false,
        'hasPassword': true,
      },
      'AccountTwoStepStatus' => {
        'enabled': totp || email || device,
        'methods': [if (totp) 'totp', if (email) 'email', if (device) 'device'],
        'totpEnabled': totp,
        'emailEnabled': email,
        'deviceEnabled': device,
        'recoveryCodesRemaining': 0,
      },
      'AccountTwoStepAppSetup' => {
        'secret': 'JBSWY3DPEHPK3PXP',
        'otpauthUrl': 'otpauth://totp/Syncter:alex?secret=JBSWY3DPEHPK3PXP',
        'issuer': 'Syncter',
        'account': 'alex',
      },
      'AccountTwoStepAppEnable' => _set(() => totp = true),
      'AccountTwoStepAppDisable' => _set(() => totp = false),
      'AccountTwoStepEmailSend' => {'expiresIn': 600},
      'AccountTwoStepEmailEnable' => _set(() => email = true),
      'AccountTwoStepEmailDisable' => _set(() => email = false),
      'AccountTwoStepDeviceEnable' => _set(() => device = true),
      'AccountTwoStepDeviceDisable' => _set(() => device = false),
      'AccountTwoStepBackupCodes' => {
        'recoveryCodes': codes,
        'count': codes.length,
      },
      _ => <String, dynamic>{},
    };
    return {'success': true, 'data': data};
  }

  Map<String, dynamic> _set(void Function() change) {
    change();
    return <String, dynamic>{};
  }
}

Future<void> _pump(
  WidgetTester tester,
  _TwoStepEngine engine,
  Widget home, {
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  if (size.width == 320) {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: engine.call,
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: ToneToastScope(tabBar: false, pillVisible: false, child: home),
      ),
    ),
  );
  await _settle(tester);
}

/// Pumps until [finder] finds something, for at most about two seconds.
Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsWidgets);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Lets a sheet finish sliding in or out.
Future<void> _sheet(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await _settle(tester);
}

Future<void> _enterCode(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(TwoStepKeys.code), code);
  await _settle(tester);
}

void main() {
  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    group('SecurityScreen $label', () {
      testWidgets('two-factor row says Off, then On, and opens two-step', (
        tester,
      ) async {
        final engine = _TwoStepEngine();
        await _pump(tester, engine, const SecurityScreen(), size: size);
        await _until(tester, find.text('Off'));
        expect(find.text('Two-factor authentication'), findsOneWidget);

        await _tapKey(tester, SecurityKeys.twoStep);
        await _until(tester, find.byKey(TwoStepKeys.authenticatorToggle));
        expect(find.text('Two-step verification'), findsOneWidget);
      });

      testWidgets('the row says On once a method is on', (tester) async {
        final engine = _TwoStepEngine(totp: true);
        await _pump(tester, engine, const SecurityScreen(), size: size);
        await _until(tester, find.text('On'));
        expect(find.text('Off'), findsNothing);
      });
    });

    group('TwoStepScreen $label', () {
      testWidgets('turns on the authenticator app: key once, then the code', (
        tester,
      ) async {
        final engine = _TwoStepEngine();
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.authenticatorToggle));
        expect(find.text('Tap on another device'), findsOneWidget);
        expect(find.text('Passkey or security key'), findsOneWidget);
        expect(find.text("Syncter doesn't send codes by SMS."), findsOneWidget);

        await _tapKey(tester, TwoStepKeys.authenticatorToggle);
        await _until(tester, find.byKey(TwoStepKeys.setupKey));
        expect(find.text('JBSWY3DPEHPK3PXP'), findsOneWidget);
        expect(engine.input('AccountTwoStepAppSetup'), isNotNull);

        await _enterCode(tester, '123456');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.text('Authenticator app is on.'));
        expect(engine.input('AccountTwoStepAppEnable'), {'code': '123456'});
        expect(engine.totp, isTrue);
      });

      testWidgets(
        'a wrong app code keeps the sheet open with the engine text',
        (tester) async {
          final engine = _TwoStepEngine(
            failures: {'AccountTwoStepAppEnable': 'invalid_code'},
          );
          await _pump(tester, engine, const TwoStepScreen(), size: size);
          await _until(tester, find.byKey(TwoStepKeys.authenticatorToggle));
          await _tapKey(tester, TwoStepKeys.authenticatorToggle);
          await _until(tester, find.byKey(TwoStepKeys.setupKey));

          await _enterCode(tester, '000000');
          await _tapKey(tester, TwoStepKeys.submit);
          await _until(
            tester,
            find.text(
              'The code could not be verified. Check it and try again.',
            ),
          );
          expect(find.byKey(TwoStepKeys.setupKey), findsOneWidget);
        },
      );

      testWidgets('turns on the email code after the code is sent', (
        tester,
      ) async {
        final engine = _TwoStepEngine();
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.emailToggle));
        await _tapKey(tester, TwoStepKeys.emailToggle);
        await _until(
          tester,
          find.text('A code is on its way. It can take a moment to arrive.'),
        );
        expect(engine.exports(), contains('AccountTwoStepEmailSend'));

        await _enterCode(tester, '12345678');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.text('Email code is on.'));
        expect(engine.input('AccountTwoStepEmailEnable'), {'code': '12345678'});
      });

      testWidgets('tap on another device needs a second signed-in device', (
        tester,
      ) async {
        final engine = _TwoStepEngine(
          failures: {'AccountTwoStepDeviceEnable': 'second_device_required'},
        );
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.deviceToggle));
        await _tapKey(tester, TwoStepKeys.deviceToggle);
        await _until(tester, find.text('Sign in on another device first.'));
        expect(engine.device, isFalse);
      });

      testWidgets('tap on another device turns on with no code', (
        tester,
      ) async {
        final engine = _TwoStepEngine();
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.deviceToggle));
        await _tapKey(tester, TwoStepKeys.deviceToggle);
        await _until(tester, find.text('Tap on another device is on.'));
        expect(engine.device, isTrue);
        expect(engine.input('AccountTwoStepDeviceEnable'), isEmpty);
      });

      testWidgets('a second app asks for a code from a step that is on', (
        tester,
      ) async {
        final engine = _TwoStepEngine(email: true);
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.authenticatorToggle));
        await _tapKey(tester, TwoStepKeys.authenticatorToggle);
        await _until(tester, find.byKey(TwoStepKeys.sendCode));
        expect(
          find.text(
            'Enter a code from your authenticator app, your email or a backup '
            'code to add it.',
          ),
          findsOneWidget,
        );
        expect(find.byKey(TwoStepKeys.setupKey), findsNothing);

        await _enterCode(tester, '87654321');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.byKey(TwoStepKeys.setupKey));
        await _sheet(tester);
        expect(engine.input('AccountTwoStepAppSetup'), {'code': '87654321'});

        await _enterCode(tester, '123456');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.text('Authenticator app is on.'));
        expect(engine.input('AccountTwoStepAppEnable'), {'code': '123456'});
        expect(engine.totp, isTrue);
      });

      testWidgets('tap on another device asks for a code after another step', (
        tester,
      ) async {
        final engine = _TwoStepEngine(totp: true);
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.deviceToggle));

        // Closing the question adds nothing.
        await _tapKey(tester, TwoStepKeys.deviceToggle);
        await _until(tester, find.byKey(TwoStepKeys.code));
        await _sheet(tester);
        await tester.ensureVisible(find.text('CANCEL'));
        await tester.tap(find.text('CANCEL'));
        await _sheet(tester);
        expect(find.byKey(TwoStepKeys.code), findsNothing);
        expect(engine.device, isFalse);

        await _tapKey(tester, TwoStepKeys.deviceToggle);
        await _until(tester, find.byKey(TwoStepKeys.code));
        await _sheet(tester);
        await _enterCode(tester, '654321');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.text('Tap on another device is on.'));
        expect(engine.input('AccountTwoStepDeviceEnable'), {'code': '654321'});
        expect(engine.device, isTrue);
      });

      testWidgets('turning off the authenticator app sends its code', (
        tester,
      ) async {
        final engine = _TwoStepEngine(totp: true);
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.authenticatorToggle));
        await _tapKey(tester, TwoStepKeys.authenticatorToggle);
        await _until(tester, find.byKey(TwoStepKeys.code));

        await _enterCode(tester, '654321');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.text('Authenticator app is off.'));
        expect(engine.input('AccountTwoStepAppDisable'), {'code': '654321'});
        expect(engine.totp, isFalse);
      });

      testWidgets('a lost authenticator is turned off with an emailed code', (
        tester,
      ) async {
        final engine = _TwoStepEngine(totp: true);
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.authenticatorToggle));
        await _tapKey(tester, TwoStepKeys.authenticatorToggle);
        await _until(tester, find.byKey(TwoStepKeys.sendCode));
        await tester.pump(const Duration(milliseconds: 400));
        await _tapKey(tester, TwoStepKeys.sendCode);
        expect(engine.exports(), contains('AccountTwoStepEmailSend'));

        await _enterCode(tester, '12345678');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.text('Authenticator app is off.'));
        expect(engine.input('AccountTwoStepAppDisable'), {'code': '12345678'});
      });

      testWidgets('the email code is turned off also when no email goes out', (
        tester,
      ) async {
        final engine = _TwoStepEngine(
          failures: const {'AccountTwoStepEmailSend': 'network_error'},
        )..email = true;
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.emailToggle));
        await _tapKey(tester, TwoStepKeys.emailToggle);
        await _until(tester, find.byKey(TwoStepKeys.code));
        expect(engine.exports(), contains('AccountTwoStepEmailSend'));

        await _enterCode(tester, 'ABCDE-12345');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.text('Email code is off.'));
        expect(engine.input('AccountTwoStepEmailDisable'), {
          'code': 'ABCDE-12345',
        });
      });

      testWidgets('backup codes are shown once and dismissed', (tester) async {
        final engine = _TwoStepEngine(totp: true);
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.byKey(TwoStepKeys.backupCodes));
        await _tapKey(tester, TwoStepKeys.backupCodes);
        await _until(tester, find.byKey(TwoStepKeys.code));

        await _enterCode(tester, '123456');
        await _tapKey(tester, TwoStepKeys.submit);
        await _until(tester, find.byKey(TwoStepKeys.recoveryCodes));
        expect(find.textContaining('ABCDE-12345'), findsOneWidget);
        expect(engine.input('AccountTwoStepBackupCodes'), {'code': '123456'});

        await _tapKey(tester, TwoStepKeys.codesSaved);
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(TwoStepKeys.recoveryCodes), findsNothing);
        expect(find.textContaining('ABCDE-12345'), findsNothing);
      });

      testWidgets('a status that will not load shows its error and retries', (
        tester,
      ) async {
        final engine = _TwoStepEngine(
          failures: {'AccountTwoStepStatus': 'rate_limited'},
        );
        await _pump(tester, engine, const TwoStepScreen(), size: size);
        await _until(tester, find.text('Too many tries. Try again later.'));
        expect(find.byKey(TwoStepKeys.retry), findsOneWidget);
      });
    });
  }
}

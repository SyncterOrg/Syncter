import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/account/application/passkey_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/passkey_platform_base.dart';
import 'package:syncter/src/features/account/presentation/second_step_screen.dart';

/// Answers each export with the next entry of its list; the last one repeats.
class _Engine {
  _Engine(this.answers);

  final Map<String, List<Map<String, dynamic>>> answers;
  final List<(String, Map<String, dynamic>)> calls = [];

  int count(String export) => calls.where((c) => c.$1 == export).length;

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, input));
    final list = answers[export];
    if (list == null) return _ok({});
    return list.length > 1 ? list.removeAt(0) : list.first;
  }
}

Map<String, dynamic> _ok(Map<String, dynamic> data) => {
  'success': true,
  'data': data,
};

Map<String, dynamic> _fail(String code) => {
  'success': false,
  'code': code,
  'error': 'engine refused',
};

Future<List<AccountSignInStep>> _pump(
  WidgetTester tester,
  _Engine engine,
  List<String> methods, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool passkeys = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final steps = <AccountSignInStep>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        engineAccountProvider.overrideWith(
          (ref) => EngineAccount(
            serverUrl: () async => 'https://server.test',
            platform: 'macos',
            call: engine.call,
          ),
        ),
        if (!passkeys)
          passkeyPlatformProvider.overrideWithValue(
            const UnsupportedPasskeyPlatform(),
          ),
      ],
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: SecondStepScreen(
          methods: methods,
          onSignedIn: (step) async => steps.add(step),
          onBack: () {},
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return steps;
}

void main() {
  testWidgets('email only: the code is sent and all 8 digits fit', (
    tester,
  ) async {
    final engine = _Engine({
      'AccountSignInMFA': [
        _ok({'bundleOpen': true}),
      ],
    });
    final steps = await _pump(tester, engine, const ['email']);
    expect(engine.count('AccountSignInSendEmailCode'), 1);

    await tester.enterText(find.byType(EditableText), '12345678');
    await tester.tap(find.byKey(SecondStepKeys.verify));
    await tester.pump();

    expect(engine.calls.last.$2, {'code': '12345678', 'method': 'email'});
    expect(steps, hasLength(1));

    await tester.tap(find.text('Send a new code'));
    await tester.pump();
    await tester.pump();
    expect(engine.count('AccountSignInSendEmailCode'), 2);
    expect(find.text('A new code was sent.'), findsOneWidget);
  });

  testWidgets('tap first: it asks by itself and outlasts a lost connection', (
    tester,
  ) async {
    final engine = _Engine({
      'AccountSignInRequestTap': [
        _ok({'number': '52', 'expiresIn': 120}),
      ],
      'AccountSignInTapStatus': [
        _fail('network_error'),
        _ok({'status': 'waiting'}),
        _ok({'status': 'approved'}),
      ],
      'AccountSignInMFA': [
        _ok({'bundleOpen': true}),
      ],
    });
    final steps = await _pump(tester, engine, const [
      'device',
      'recovery_code',
    ]);
    expect(find.text('52'), findsOneWidget);
    expect(find.text('Use a backup code'), findsOneWidget);
    expect(find.text('Use your authenticator app'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('52'), findsOneWidget);
    expect(find.textContaining('tries again by itself'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.textContaining('tries again by itself'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(engine.calls.last.$1, 'AccountSignInMFA');
    expect(engine.calls.last.$2, {'method': 'device'});
    expect(steps, hasLength(1));
  });

  testWidgets('a turned down tap can be asked again', (tester) async {
    final engine = _Engine({
      'AccountSignInRequestTap': [
        _ok({'number': '52'}),
      ],
      'AccountSignInTapStatus': [
        _ok({'status': 'denied'}),
      ],
    });
    await _pump(tester, engine, const ['device']);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(
      find.text('Your other device said this sign-in is not you.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Ask again'));
    await tester.pump();
    await tester.pump();
    expect(engine.count('AccountSignInRequestTap'), 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a passkey this device cannot use is not the first step', (
    tester,
  ) async {
    final engine = _Engine({});
    await _pump(tester, engine, const ['passkey', 'email'], passkeys: false);
    expect(find.text('Enter the code we emailed you.'), findsOneWidget);
    expect(engine.count('AccountSignInSendEmailCode'), 1);
    expect(find.byKey(SecondStepKeys.passkey), findsNothing);
  });

  testWidgets('every method fits a small screen with large text', (
    tester,
  ) async {
    final engine = _Engine({
      'AccountSignInRequestTap': [
        _ok({'number': '52'}),
      ],
    });
    await _pump(
      tester,
      engine,
      const ['totp', 'email', 'device', 'recovery_code'],
      size: const Size(320, 640),
      textScale: 1.3,
    );
    for (final link in [
      'Use a backup code',
      'Use email code instead',
      'Approve on another device',
      'Use your authenticator app',
    ]) {
      await tester.ensureVisible(find.text(link));
      await tester.tap(find.text(link));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull, reason: link);
    }
  });
}

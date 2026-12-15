import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/features/settings/presentation/security_screen.dart';

import '../../auth/auth_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthTestEnvironment environment;
  late AppDatabase database;

  setUpAll(() async {
    environment = await AuthTestEnvironment.create();
  });

  tearDownAll(() async {
    await environment.dispose();
  });

  setUp(() async {
    database = await environment.openDatabase();
  });

  tearDown(() async {
    await database.close();
  });

  http.Response jsonResponse(Object body, int status) {
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
  }

  const statusOff = {
    'enabled': false,
    'methods': <String>[],
    'totpEnabled': false,
    'emailEnabled': false,
    'recoveryCodesRemaining': 0,
  };

  const statusTotpOn = {
    'enabled': true,
    'methods': ['totp', 'recovery_code'],
    'totpEnabled': true,
    'emailEnabled': false,
    'recoveryCodesRemaining': 0,
  };

  for (final size in authTestSizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    group('SecurityScreen $label', () {
      testWidgets(
        'loads status, sets up TOTP and clears the secret on success',
        (tester) async {
          final requests = <http.Request>[];
          final client = MockClient((request) async {
            requests.add(request);
            expect(request.headers['Authorization'], 'Bearer seed-token');
            switch (request.url.path) {
              case '/api/v1/auth/mfa':
                return jsonResponse(statusOff, 200);
              case '/api/v1/auth/mfa/totp/setup':
                return jsonResponse({
                  'secret': 'JBSWY3DPEHPK3PXP',
                  'otpauthUrl': 'otpauth://totp/Syncter:user@example.com?secret=JBSWY3DPEHPK3PXP',
                  'issuer': 'Syncter',
                  'account': 'user@example.com',
                }, 200);
              case '/api/v1/auth/mfa/totp/enable':
                expect(jsonDecode(request.body), {'code': '123456'});
                return jsonResponse(statusTotpOn, 200);
            }
            return jsonResponse({'error': 'not found'}, 404);
          });
          final service = authTestService(
            database,
            client,
            sessionStore: seededAuthSessionStore(),
          );

          await pumpAuthScreen(
            tester,
            screen: const SecurityScreen(),
            size: size,
            service: service,
          );
          await pumpUntil(
            tester,
            () => find
                .textContaining('Off. Add an authenticator app')
                .evaluate()
                .isNotEmpty,
            reason: 'The security status did not load.',
          );

          await tapAuthKey(tester, SecurityKeys.totpSetup);
          await pumpUntil(
            tester,
            () => find.byKey(SecurityKeys.totpSecret).evaluate().isNotEmpty,
            reason: 'The authenticator key was not shown.',
          );
          expect(find.text('JBSWY3DPEHPK3PXP'), findsOneWidget);

          await enterAuthText(tester, SecurityKeys.totpCode, '123456');
          await tapAuthKey(tester, SecurityKeys.totpEnable);
          await pumpUntil(
            tester,
            () => find
                .textContaining('Authenticator app is on')
                .evaluate()
                .isNotEmpty,
            reason: 'TOTP was not enabled.',
          );

          expect(tester.takeException(), isNull);
          expect(find.text('JBSWY3DPEHPK3PXP'), findsNothing);
          expect(
            find.textContaining('On. At sign-in: authenticator app'),
            findsOneWidget,
          );
        },
      );

      testWidgets('shows recovery codes once and dismisses them', (
        tester,
      ) async {
        final client = MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer seed-token');
          switch (request.url.path) {
            case '/api/v1/auth/mfa':
              return jsonResponse(statusTotpOn, 200);
            case '/api/v1/auth/mfa/recovery-codes/regenerate':
              return jsonResponse({
                'recoveryCodes': ['ABCDE-12345', 'FGHIJ-67890'],
                'count': 2,
              }, 200);
          }
          return jsonResponse({'error': 'not found'}, 404);
        });
        final service = authTestService(
          database,
          client,
          sessionStore: seededAuthSessionStore(),
        );

        await pumpAuthScreen(
          tester,
          screen: const SecurityScreen(),
          size: size,
          service: service,
        );
        await pumpUntil(
          tester,
          () => find.byKey(SecurityKeys.regenerate).evaluate().isNotEmpty,
          reason: 'The recovery-code action did not load.',
        );

        await tapAuthKey(tester, SecurityKeys.regenerate);
        await pumpUntil(
          tester,
          () => find.byKey(SecurityKeys.recoveryCodes).evaluate().isNotEmpty,
          reason: 'Recovery codes were not shown.',
        );

        expect(find.textContaining('ABCDE-12345'), findsOneWidget);
        expect(find.textContaining('FGHIJ-67890'), findsOneWidget);
        expect(find.textContaining('2 codes remaining'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tapAuthKey(tester, SecurityKeys.recoveryDone);
        await tester.pump();
        expect(find.byKey(SecurityKeys.recoveryCodes), findsNothing);
        expect(find.textContaining('ABCDE-12345'), findsNothing);
      });

      testWidgets('sends and verifies an email verification code', (
        tester,
      ) async {
        final client = MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer seed-token');
          switch (request.url.path) {
            case '/api/v1/auth/mfa':
              return jsonResponse(statusOff, 200);
            case '/api/v1/auth/email/verify/send':
              return jsonResponse({'success': true, 'expiresIn': 600}, 200);
            case '/api/v1/auth/email/verify':
              expect(jsonDecode(request.body), {'code': '87654321'});
              return jsonResponse({
                'success': true,
                'verified': true,
                'email': 'user@example.com',
              }, 200);
          }
          return jsonResponse({'error': 'not found'}, 404);
        });
        final service = authTestService(
          database,
          client,
          sessionStore: seededAuthSessionStore(),
        );

        await pumpAuthScreen(
          tester,
          screen: const SecurityScreen(),
          size: size,
          service: service,
        );
        await pumpUntil(
          tester,
          () => find.byKey(SecurityKeys.emailVerifySend).evaluate().isNotEmpty,
          reason: 'The email verification action did not load.',
        );

        await tapAuthKey(tester, SecurityKeys.emailVerifySend);
        await pumpUntil(
          tester,
          () => find.byKey(SecurityKeys.emailVerifyCode).evaluate().isNotEmpty,
          reason: 'The email verification form did not open.',
        );
        await enterAuthText(tester, SecurityKeys.emailVerifyCode, '87654321');
        await tapAuthKey(tester, SecurityKeys.emailVerifySubmit);
        await pumpUntil(
          tester,
          () => find.text('Email verified.').evaluate().isNotEmpty,
          reason: 'The email was not verified.',
        );

        expect(find.text('Verified.'), findsOneWidget);
        expect(find.byKey(SecurityKeys.emailVerifySend), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('enables email two-factor with a code', (tester) async {
    final client = MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer seed-token');
      switch (request.url.path) {
        case '/api/v1/auth/mfa':
          return jsonResponse(statusOff, 200);
        case '/api/v1/auth/mfa/email/send':
          return jsonResponse({'success': true, 'expiresIn': 600}, 200);
        case '/api/v1/auth/mfa/email/enable':
          expect(jsonDecode(request.body), {'code': '12345678'});
          return jsonResponse({
            'enabled': true,
            'methods': ['email'],
            'totpEnabled': false,
            'emailEnabled': true,
            'recoveryCodesRemaining': 0,
          }, 200);
      }
      return jsonResponse({'error': 'not found'}, 404);
    });
    final service = authTestService(
      database,
      client,
      sessionStore: seededAuthSessionStore(),
    );

    await pumpAuthScreen(
      tester,
      screen: const SecurityScreen(),
      size: authTestSizes.first,
      service: service,
    );
    await pumpUntil(
      tester,
      () => find.byKey(SecurityKeys.emailMfaSend).evaluate().isNotEmpty,
      reason: 'The email two-factor action did not load.',
    );

    await tapAuthKey(tester, SecurityKeys.emailMfaSend);
    await pumpUntil(
      tester,
      () => find.byKey(SecurityKeys.emailMfaCode).evaluate().isNotEmpty,
      reason: 'The email two-factor form did not open.',
    );
    await enterAuthText(tester, SecurityKeys.emailMfaCode, '12345678');
    await tapAuthKey(tester, SecurityKeys.emailMfaEnable);
    await pumpUntil(
      tester,
      () => find.text('Email two-factor is on.').evaluate().isNotEmpty,
      reason: 'Email two-factor was not enabled.',
    );

    expect(find.textContaining('At sign-in: email code'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'turn-off email sheet code input handles paste, backspace and semantics',
    (tester) async {
      const statusEmailOnly = {
        'enabled': true,
        'methods': ['email'],
        'totpEnabled': false,
        'emailEnabled': true,
        'recoveryCodesRemaining': 0,
      };
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/api/v1/auth/mfa':
            return jsonResponse(statusEmailOnly, 200);
          case '/api/v1/auth/email':
            return jsonResponse({'verified': false}, 200);
          case '/api/v1/auth/mfa/email/send':
            return jsonResponse({'success': true, 'expiresIn': 600}, 200);
          case '/api/v1/auth/mfa/email/disable':
            expect(jsonDecode(request.body), {'code': '12345678'});
            return jsonResponse(statusOff, 200);
        }
        return jsonResponse({'error': 'not found'}, 404);
      });
      final service = authTestService(
        database,
        client,
        sessionStore: seededAuthSessionStore(),
      );
      final semantics = tester.ensureSemantics();

      await pumpAuthScreen(
        tester,
        screen: const SecurityScreen(),
        size: authTestSizes.first,
        service: service,
      );
      await pumpUntil(
        tester,
        () => find.text('Turn off email two-factor').evaluate().isNotEmpty,
        reason: 'The email two-factor state did not load.',
      );

      await tester.ensureVisible(find.text('Turn off email two-factor'));
      await tester.pump();
      await tester.tap(find.text('Turn off email two-factor'));
      await pumpUntil(
        tester,
        () =>
            find.byKey(SecurityKeys.emailMfaDisableCode).evaluate().isNotEmpty,
        reason: 'The turn-off email sheet did not open.',
      );

      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('8-digit email code'), findsWidgets);
      final codeField = find.byKey(SecurityKeys.emailMfaDisableCode);
      final submit = find.widgetWithText(ToneButton, 'TURN OFF');
      expect(tester.widget<ToneButton>(submit).onPressed, isNull);

      // Paste of a full code fills all eight boxes and enables Turn off.
      await tester.enterText(codeField, '12345678');
      await tester.pump();
      expect(tester.widget<TextField>(codeField).controller!.text, '12345678');
      expect(tester.widget<ToneButton>(submit).onPressed, isNotNull);

      // Backspace drops one digit and disables Turn off again.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '1234567',
          selection: TextSelection.collapsed(offset: 7),
        ),
      );
      await tester.pump();
      expect(tester.widget<TextField>(codeField).controller!.text, '1234567');
      expect(tester.widget<ToneButton>(submit).onPressed, isNull);

      await tester.enterText(codeField, '12345678');
      await tester.pump();
      await tester.tap(submit);
      await pumpUntil(
        tester,
        () => find.text('Email two-factor is off.').evaluate().isNotEmpty,
        reason: 'Email two-factor was not turned off.',
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );
}

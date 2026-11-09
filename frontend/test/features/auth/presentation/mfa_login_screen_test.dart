import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/auth/presentation/mfa_login_screen.dart';

import '../auth_test_environment.dart';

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

  const challenge = MfaChallenge(
    challengeToken: 'challenge-1',
    methods: ['totp', 'email', 'recovery_code'],
    expiresIn: 300,
  );

  for (final size in authTestSizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    group('MfaLoginScreen $label', () {
      testWidgets('verifies a TOTP code and persists the session', (
        tester,
      ) async {
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          expect(request.url.path, '/api/v1/auth/login/mfa');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['challengeToken'], 'challenge-1');
          expect(body['method'], 'totp');
          if (body['code'] != '123456') {
            return jsonResponse({
              'error': 'Invalid TOTP code',
              'code': 'invalid_code',
            }, 401);
          }
          return jsonResponse({
            'token': 'token-mfa',
            'user_id': 'user-1',
            'email': 'user@example.com',
            'expires_at': 9999,
          }, 200);
        });
        final sessionStore = MemoryAuthSessionStore();
        final service = authTestService(
          database,
          client,
          sessionStore: sessionStore,
        );

        await pumpAuthScreen(
          tester,
          screen: const MfaLoginScreen(challenge: challenge),
          size: size,
          service: service,
        );

        expect(find.text('Authenticator app'), findsOneWidget);
        await enterAuthText(tester, MfaLoginKeys.code, '123456');
        await tapAuthKey(tester, MfaLoginKeys.verify);
        await pumpUntil(
          tester,
          () => find.byType(MfaLoginScreen).evaluate().isEmpty,
          reason: 'MFA verification did not close the screen.',
        );

        expect(tester.takeException(), isNull);
        expect(requests, hasLength(1));
        expect(sessionStore.data?.token, 'token-mfa');
        expect(sessionStore.data?.userId, 'user-1');
        expect(sessionStore.data?.email, 'user@example.com');
      });

      testWidgets('shows a code-specific error for a wrong code', (
        tester,
      ) async {
        final client = MockClient(
          (_) async => jsonResponse({
            'error': 'Invalid TOTP code',
            'code': 'invalid_code',
          }, 401),
        );
        final sessionStore = MemoryAuthSessionStore();
        final service = authTestService(
          database,
          client,
          sessionStore: sessionStore,
        );

        await pumpAuthScreen(
          tester,
          screen: const MfaLoginScreen(challenge: challenge),
          size: size,
          service: service,
        );

        await enterAuthText(tester, MfaLoginKeys.code, '000000');
        await tapAuthKey(tester, MfaLoginKeys.verify);
        await pumpUntil(
          tester,
          () => find
              .text('That code was not accepted. Check it and try again.')
              .evaluate()
              .isNotEmpty,
          reason: 'The wrong-code error was not shown.',
        );

        expect(find.byType(MfaLoginScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(sessionStore.data?.token, isNull);
      });
    });
  }

  testWidgets('email MFA sends the challenge token and verifies the code', (
    tester,
  ) async {
    const emailChallenge = MfaChallenge(
      challengeToken: 'challenge-email',
      methods: ['email'],
      expiresIn: 300,
    );
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/api/v1/auth/mfa/email/send') {
        expect(request.headers.containsKey('Authorization'), isFalse);
        expect(jsonDecode(request.body), {'challengeToken': 'challenge-email'});
        return jsonResponse({'success': true, 'expiresIn': 600}, 200);
      }
      expect(request.url.path, '/api/v1/auth/login/mfa');
      expect(jsonDecode(request.body), {
        'challengeToken': 'challenge-email',
        'code': '12345678',
        'method': 'email',
      });
      return jsonResponse({
        'token': 'token-email',
        'user_id': 'user-1',
        'email': 'user@example.com',
        'expires_at': 9999,
      }, 200);
    });
    final sessionStore = MemoryAuthSessionStore();
    final service = authTestService(
      database,
      client,
      sessionStore: sessionStore,
    );

    await pumpAuthScreen(
      tester,
      screen: const MfaLoginScreen(challenge: emailChallenge),
      size: authTestSizes.first,
      service: service,
    );
    await pumpUntil(
      tester,
      () => find
          .textContaining('A sign-in code is on its way')
          .evaluate()
          .isNotEmpty,
      reason: 'The email code was not requested automatically.',
    );
    expect(paths, ['/api/v1/auth/mfa/email/send']);

    await enterAuthText(tester, MfaLoginKeys.code, '12345678');
    await tapAuthKey(tester, MfaLoginKeys.verify);
    await pumpUntil(
      tester,
      () => find.byType(MfaLoginScreen).evaluate().isEmpty,
      reason: 'Email MFA did not finish.',
    );

    expect(tester.takeException(), isNull);
    expect(paths, ['/api/v1/auth/mfa/email/send', '/api/v1/auth/login/mfa']);
    expect(sessionStore.data?.token, 'token-email');
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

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

  test('non-MFA login parses the response and persists the session', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/auth/login');
      expect(jsonDecode(request.body), {
        'email': 'user@example.com',
        'password': 'correct horse',
      });
      return jsonResponse({
        'token': 'token-1',
        'user_id': 'user-1',
        'email': 'user@example.com',
        'expires_at': 1234,
      }, 200);
    });
    final service = authTestService(database, client);

    final outcome = await service.loginOutcome(
      email: 'user@example.com',
      password: 'correct horse',
    );

    expect(outcome, isA<LoginAuthenticated>());
    final response = (outcome as LoginAuthenticated).response;
    expect(response.token, 'token-1');
    expect(response.userId, 'user-1');
    expect(response.email, 'user@example.com');
    expect(response.expiresAt, 1234);
    expect(service.isLoggedIn, isTrue);
    expect(requests, hasLength(1));

    final session = await database.select(database.syncSessions).getSingle();
    expect(session.token, 'token-1');
    expect(session.userId, 'user-1');
    expect(session.email, 'user@example.com');
  });

  test('MFA challenge is not a session; verify saves the token', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      switch (request.url.path) {
        case '/api/v1/auth/login':
          return jsonResponse({
            'mfaRequired': true,
            'challengeToken': 'challenge-1',
            'methods': ['totp', 'email', 'recovery_code'],
            'expiresIn': 300,
          }, 200);
        case '/api/v1/auth/login/mfa':
          expect(jsonDecode(request.body), {
            'challengeToken': 'challenge-1',
            'code': '123456',
            'method': 'totp',
          });
          return jsonResponse({
            'token': 'token-mfa',
            'user_id': 'user-1',
            'email': 'user@example.com',
            'expires_at': 9999,
          }, 200);
      }
      return jsonResponse({'error': 'not found'}, 404);
    });
    final service = authTestService(database, client);

    final outcome = await service.loginOutcome(
      email: 'user@example.com',
      password: 'secret',
    );

    expect(outcome, isA<LoginMfaRequired>());
    final challenge = (outcome as LoginMfaRequired).challenge;
    expect(challenge.challengeToken, 'challenge-1');
    expect(challenge.methods, ['totp', 'email', 'recovery_code']);
    expect(challenge.expiresIn, 300);
    expect(service.isLoggedIn, isFalse);

    final response = await service.verifyLoginMfa(
      challengeToken: challenge.challengeToken,
      code: '123456',
      method: 'totp',
    );

    expect(response.token, 'token-mfa');
    expect(service.isLoggedIn, isTrue);
    expect(requests.map((request) => request.url.path), [
      '/api/v1/auth/login',
      '/api/v1/auth/login/mfa',
    ]);

    final session = await database.select(database.syncSessions).getSingle();
    expect(session.token, 'token-mfa');
    expect(session.userId, 'user-1');
  });

  test(
    'wrong MFA code surfaces a typed error and keeps the user signed out',
    () async {
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/auth/login') {
          return jsonResponse({
            'mfaRequired': true,
            'challengeToken': 'challenge-1',
            'methods': ['totp'],
            'expiresIn': 300,
          }, 200);
        }
        return jsonResponse({
          'error': 'Invalid TOTP code',
          'code': 'invalid_code',
        }, 401);
      });
      final service = authTestService(database, client);

      await service.loginOutcome(email: 'user@example.com', password: 'secret');

      await expectLater(
        service.verifyLoginMfa(
          challengeToken: 'challenge-1',
          code: '000000',
          method: 'totp',
        ),
        throwsA(
          isA<AuthApiException>()
              .having((error) => error.statusCode, 'statusCode', 401)
              .having((error) => error.code, 'code', 'invalid_code'),
        ),
      );
      expect(service.isLoggedIn, isFalse);
      expect(await service.tryRestoreSession(), isNull);
    },
  );

  test(
    'legacy login still throws MfaRequiredException for MFA accounts',
    () async {
      final client = MockClient(
        (_) async => jsonResponse({
          'mfaRequired': true,
          'challengeToken': 'challenge-1',
          'methods': ['totp'],
          'expiresIn': 300,
        }, 200),
      );
      final service = authTestService(database, client);

      await expectLater(
        service.login(email: 'user@example.com', password: 'secret'),
        throwsA(isA<MfaRequiredException>()),
      );
    },
  );

  test(
    'email MFA send uses the challenge token without a bearer session',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        expect(request.url.path, '/api/v1/auth/mfa/email/send');
        expect(request.headers.containsKey('Authorization'), isFalse);
        expect(jsonDecode(request.body), {'challengeToken': 'challenge-1'});
        return jsonResponse({'success': true, 'expiresIn': 600}, 200);
      });
      final service = authTestService(database, client);

      await service.sendMfaEmailCode(challengeToken: 'challenge-1');

      expect(requests, hasLength(1));
    },
  );

  test(
    'password reset request and reset send the documented payloads',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/auth/password/reset/request') {
          expect(jsonDecode(request.body), {'email': 'user@example.com'});
          return jsonResponse({
            'success': true,
            'message': 'If an account exists for that email, a reset code has been sent.',
          }, 200);
        }
        if (request.url.path == '/api/v1/auth/password/reset') {
          expect(jsonDecode(request.body), {
            'email': 'user@example.com',
            'code': '12345678',
            'password': 'a much better password',
          });
          return jsonResponse({
            'success': true,
            'message': 'Password updated. Sign in with your new password.',
          }, 200);
        }
        return jsonResponse({'error': 'not found'}, 404);
      });
      final service = authTestService(database, client);

      final request = await service.requestPasswordReset('user@example.com');
      expect(request.success, isTrue);
      expect(request.message, contains('reset code'));

      final reset = await service.resetPassword(
        email: 'user@example.com',
        code: '12345678',
        password: 'a much better password',
      );
      expect(reset.success, isTrue);
      expect(reset.message, contains('Sign in'));
      expect(requests.map((request) => request.url.path), [
        '/api/v1/auth/password/reset/request',
        '/api/v1/auth/password/reset',
      ]);
    },
  );

  test('TOTP setup and recovery codes parse and use bearer auth', () async {
    await seedAuthSession(database, token: 'seed-token');
    final client = MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer seed-token');
      switch (request.url.path) {
        case '/api/v1/auth/mfa/totp/setup':
          return jsonResponse({
            'secret': 'JBSWY3DPEHPK3PXP',
            'otpauthUrl': 'otpauth://totp/Syncter:user@example.com?secret=JBSWY3DPEHPK3PXP',
            'issuer': 'Syncter',
            'account': 'user@example.com',
          }, 200);
        case '/api/v1/auth/mfa/recovery-codes/regenerate':
          return jsonResponse({
            'recoveryCodes': ['ABCDE-12345', 'FGHIJ-67890'],
            'count': 2,
          }, 200);
      }
      return jsonResponse({'error': 'not found'}, 404);
    });
    final service = authTestService(database, client);

    final setup = await service.startTotpSetup();
    expect(setup.secret, 'JBSWY3DPEHPK3PXP');
    expect(setup.otpauthUrl, startsWith('otpauth://totp/'));
    expect(setup.issuer, 'Syncter');
    expect(setup.account, 'user@example.com');

    final codes = await service.regenerateRecoveryCodes();
    expect(codes.recoveryCodes, ['ABCDE-12345', 'FGHIJ-67890']);
    expect(codes.count, 2);
  });

  test(
    'MFA status, email verification and email MFA enable are wired',
    () async {
      await seedAuthSession(database, token: 'seed-token');
      final client = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer seed-token');
        switch (request.url.path) {
          case '/api/v1/auth/mfa':
            return jsonResponse({
              'enabled': true,
              'methods': ['totp', 'email', 'recovery_code'],
              'totpEnabled': true,
              'emailEnabled': true,
              'recoveryCodesRemaining': 8,
            }, 200);
          case '/api/v1/auth/mfa/email/enable':
            expect(jsonDecode(request.body), {'code': '12345678'});
            return jsonResponse({
              'enabled': true,
              'methods': ['totp', 'email', 'recovery_code'],
              'totpEnabled': true,
              'emailEnabled': true,
              'recoveryCodesRemaining': 8,
            }, 200);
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
      final service = authTestService(database, client);

      final status = await service.mfaStatus();
      expect(status.enabled, isTrue);
      expect(status.methods, ['totp', 'email', 'recovery_code']);
      expect(status.totpEnabled, isTrue);
      expect(status.emailEnabled, isTrue);
      expect(status.recoveryCodesRemaining, 8);
      expect(status.emailVerified, isNull);

      final enabled = await service.enableEmailMfa('12345678');
      expect(enabled.emailEnabled, isTrue);

      final sent = await service.sendEmailVerification();
      expect(sent.success, isTrue);
      expect(sent.alreadyVerified, isFalse);

      final verified = await service.verifyEmail('87654321');
      expect(verified.verified, isTrue);
      expect(verified.email, 'user@example.com');
    },
  );

  test(
    'social start builds the documented URL and parses the callback',
    () async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/auth/social/google/start');
        expect(
          request.url.queryParameters['redirectUri'],
          'syncter://oauth/callback',
        );
        return jsonResponse({
          'url': 'https://accounts.example.com/o/oauth2/v2/auth?client_id=x',
          'state': 'state-1',
        }, 200);
      });
      final service = authTestService(database, client);

      final start = await service.startSocialLogin(
        provider: 'google',
        redirectUri: 'syncter://oauth/callback',
      );
      expect(start.url, startsWith('https://accounts.example.com/'));
      expect(start.state, 'state-1');

      final parsed = SyncClientService.parseSocialCallback(
        Uri.parse(
          'syncter://oauth/callback?token=callback-token&user_id=user-9'
          '&email=social%40example.com&expires_at=42',
        ),
      );
      expect(parsed, isNotNull);
      expect(parsed!.token, 'callback-token');
      expect(parsed.userId, 'user-9');
      expect(parsed.email, 'social@example.com');
      expect(parsed.expiresAt, 42);
      expect(
        SyncClientService.parseSocialCallback(
          Uri.parse('syncter://oauth/callback?state=only'),
        ),
        isNull,
      );

      final completed = await service.completeSocialCallback(
        Uri.parse(
          'syncter://oauth/callback?token=callback-token&user_id=user-9'
          '&email=social%40example.com&expires_at=42',
        ),
      );
      expect(completed, isNotNull);
      expect(service.isLoggedIn, isTrue);
      final session = await database.select(database.syncSessions).getSingle();
      expect(session.token, 'callback-token');
      expect(session.userId, 'user-9');
      expect(session.email, 'social@example.com');
    },
  );

  test('unconfigured social provider returns a typed 503', () async {
    final client = MockClient(
      (_) async => jsonResponse({
        'error': 'Social login for google is not configured',
        'code': 'provider_not_configured',
      }, 503),
    );
    final service = authTestService(database, client);

    await expectLater(
      service.startSocialLogin(
        provider: 'google',
        redirectUri: 'syncter://oauth/callback',
      ),
      throwsA(
        isA<AuthApiException>()
            .having((error) => error.statusCode, 'statusCode', 503)
            .having((error) => error.code, 'code', 'provider_not_configured'),
      ),
    );
  });

  test('signup still parses the Go snake_case response', () async {
    final client = MockClient(
      (_) async => jsonResponse({
        'token': 'signup-token',
        'user_id': 'user-2',
        'email': 'new@example.com',
        'expires_at': 77,
      }, 201),
    );
    final service = authTestService(database, client);

    final response = await service.signup(
      email: 'new@example.com',
      password: 'password',
    );

    expect(response.token, 'signup-token');
    expect(response.userId, 'user-2');
    expect(response.email, 'new@example.com');
    final session = await database.select(database.syncSessions).getSingle();
    expect(session.token, 'signup-token');
  });
}

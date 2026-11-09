import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';
import 'package:syncter/src/features/auth/application/auth_controller.dart';
import 'package:syncter/src/features/auth/presentation/login_screen.dart';
import 'package:syncter/src/features/auth/presentation/mfa_login_screen.dart';
import 'package:syncter/src/features/auth/presentation/password_reset_screen.dart';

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

  testWidgets('MFA login response opens the code screen', (tester) async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/auth/login');
      return jsonResponse({
        'mfaRequired': true,
        'challengeToken': 'challenge-1',
        'methods': ['totp', 'email', 'recovery_code'],
        'expiresIn': 300,
      }, 200);
    });
    final service = authTestService(
      database,
      client,
      sessionStore: MemoryAuthSessionStore(),
    );

    await pumpAuthScreen(
      tester,
      screen: const LoginScreen(),
      size: authTestSizes.first,
      service: service,
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LoginScreen)),
      listen: false,
    );
    await pumpUntil(
      tester,
      () => !container.read(authControllerProvider).isLoading,
      reason: 'The restored-session check did not finish.',
    );

    await enterAuthText(tester, AppTestKeys.loginEmail, 'user@example.com');
    await enterAuthText(tester, AppTestKeys.loginPassword, 'correct horse');
    await tapAuthKey(tester, AppTestKeys.loginSubmit);
    await pumpUntil(
      tester,
      () => find.byType(MfaLoginScreen).evaluate().isNotEmpty,
      reason: 'The MFA screen did not open.',
    );

    expect(find.text('Two-step verification'), findsOneWidget);
    expect(find.text('Authenticator app'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('forgot password opens the email reset flow', (tester) async {
    final service = authTestService(
      database,
      MockClient(
        (_) async => jsonResponse({'error': 'unexpected request'}, 500),
      ),
      sessionStore: MemoryAuthSessionStore(),
    );

    await pumpAuthScreen(
      tester,
      screen: const LoginScreen(),
      size: authTestSizes.first,
      service: service,
    );
    await tapAuthKey(tester, SocialLoginKeys.forgotPassword);
    await tester.pump();

    expect(find.byType(PasswordResetScreen), findsOneWidget);
    expect(
      find.textContaining('does not change your vault password'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('social button opens the server URL and shows browser state', (
    tester,
  ) async {
    Uri? launched;
    final client = MockClient((request) async {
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
    final service = authTestService(
      database,
      client,
      sessionStore: MemoryAuthSessionStore(),
    );

    await pumpAuthScreen(
      tester,
      screen: LoginScreen(
        launchSocialUrl: (url) async {
          launched = url;
          return true;
        },
        socialCallbackUris: const Stream<Uri>.empty(),
      ),
      size: authTestSizes.first,
      service: service,
    );

    await tapAuthKey(tester, SocialLoginKeys.google);
    await pumpUntil(
      tester,
      () => find
          .textContaining('Finish signing in in your browser')
          .evaluate()
          .isNotEmpty,
      reason: 'The finish-in-browser state was not shown.',
    );

    expect(
      launched?.toString(),
      'https://accounts.example.com/o/oauth2/v2/auth?client_id=x',
    );
    expect(find.byKey(SocialLoginKeys.cancel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

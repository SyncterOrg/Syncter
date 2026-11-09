import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/core/database/app_database.dart';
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

  testWidgets('requests a code and resets the sign-in password', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      switch (request.url.path) {
        case '/api/v1/auth/password/reset/request':
          expect(jsonDecode(request.body), {'email': 'user@example.com'});
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'If an account exists for that email, a reset code has been sent.',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        case '/api/v1/auth/password/reset':
          expect(jsonDecode(request.body), {
            'email': 'user@example.com',
            'code': '12345678',
            'password': 'a much better password',
          });
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Password updated. Sign in with your new password.',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
      }
      return http.Response(
        jsonEncode({'error': 'not found'}),
        404,
        headers: {'content-type': 'application/json'},
      );
    });
    final service = authTestService(
      database,
      client,
      sessionStore: MemoryAuthSessionStore(),
    );

    await pumpAuthScreen(
      tester,
      screen: const PasswordResetScreen(),
      size: authTestSizes.first,
      service: service,
    );

    await enterAuthText(tester, PasswordResetKeys.email, 'user@example.com');
    await tapAuthKey(tester, PasswordResetKeys.submit);
    await pumpUntil(
      tester,
      () => find.byKey(PasswordResetKeys.code).evaluate().isNotEmpty,
      reason: 'The reset form did not open.',
    );

    expect(
      find.textContaining('does not change your vault password'),
      findsOneWidget,
    );

    await enterAuthText(tester, PasswordResetKeys.code, '12345678');
    await enterAuthText(
      tester,
      PasswordResetKeys.password,
      'a much better password',
    );
    await enterAuthText(
      tester,
      PasswordResetKeys.confirm,
      'a much better password',
    );
    await tapAuthKey(tester, PasswordResetKeys.submit);
    await pumpUntil(
      tester,
      () => find.text('Password updated').evaluate().isNotEmpty,
      reason: 'The reset did not complete.',
    );

    expect(find.byKey(PasswordResetKeys.backToSignIn), findsOneWidget);
    expect(requests.map((request) => request.url.path), [
      '/api/v1/auth/password/reset/request',
      '/api/v1/auth/password/reset',
    ]);
    expect(tester.takeException(), isNull);
  });
}

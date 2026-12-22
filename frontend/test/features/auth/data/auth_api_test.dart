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

  test('each request reads the engine token and the app stores none', () async {
    final tokens = ['engine-token-1', 'engine-token-2'];
    var reads = 0;
    final seen = <String?>[];
    final store = seededAuthSessionStore();
    final client = MockClient((request) async {
      seen.add(request.headers['Authorization']);
      return jsonResponse({}, 200);
    });
    final service = authTestService(
      database,
      client,
      sessionStore: store,
      accessTokenSource: () async => tokens[reads++],
    );

    await service.deleteCustomOAuthApp('github');
    await service.deleteCustomOAuthApp('github');

    expect(seen, ['Bearer engine-token-1', 'Bearer engine-token-2']);
    expect(store.data?.serverUrl, authTestServerUrl);
  });

  test('a storage sign-in names the account, and works without one', () async {
    String? token = 'engine-token';
    final seen = <(String, String?)>[];
    final client = MockClient((request) async {
      seen.add((request.url.path, request.headers['Authorization']));
      return jsonResponse({'error': 'stop here'}, 400);
    });
    final service = authTestService(
      database,
      client,
      accessTokenSource: () async => token,
    );
    Future<void> signIn() async {
      await expectLater(
        service.startOAuth(provider: 'google', redirectUri: 'app://back'),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        service.exchangeOAuthCode(provider: 'google', state: 's', code: 'c'),
        throwsA(isA<Exception>()),
      );
    }

    await signIn();
    token = null;
    await signIn();

    expect(seen, [
      ('/api/v1/oauth/start', 'Bearer engine-token'),
      ('/api/v1/oauth/exchange', 'Bearer engine-token'),
      ('/api/v1/oauth/start', null),
      ('/api/v1/oauth/exchange', null),
    ]);
  });

  test('a session that cannot be renewed never signs in as nobody', () async {
    var sent = 0;
    final client = MockClient((_) async {
      sent++;
      return jsonResponse({}, 200);
    });
    final service = authTestService(
      database,
      client,
      accessTokenSource: () async => accessTokenFrom({
        'success': false,
        'error': 'This session ended. Sign in again.',
        'code': 'session_ended',
      }),
    );

    await expectLater(
      service.startOAuth(provider: 'google', redirectUri: 'app://back'),
      throwsA(
        isA<SyncServerException>().having(
          (e) => e.code,
          'code',
          'session_ended',
        ),
      ),
    );
    expect(sent, 0);
    expect(
      accessTokenFrom({'success': false, 'code': 'NOT_SIGNED_IN'}),
      isNull,
    );
  });

  test('a refused request keeps the code of the server', () async {
    final service = authTestService(
      database,
      MockClient(
        (_) async => jsonResponse({'error': 'Busy', 'code': 'busy'}, 503),
      ),
    );

    await expectLater(
      service.startOAuth(provider: 'google', redirectUri: 'app://back'),
      throwsA(isA<SyncServerException>().having((e) => e.code, 'code', 'busy')),
    );
  });

  test('signed out: an authorized call fails before any request', () async {
    var sent = 0;
    final client = MockClient((_) async {
      sent++;
      return jsonResponse({}, 200);
    });
    final service = authTestService(
      database,
      client,
      accessTokenSource: () async => null,
    );

    expect(await service.getAuthToken(), isNull);
    await expectLater(
      service.deleteCustomOAuthApp('github'),
      throwsA(isA<Exception>()),
    );
    expect(sent, 0);
  });
}

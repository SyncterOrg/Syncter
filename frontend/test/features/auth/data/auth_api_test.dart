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

    await service.startOAuth(provider: 'google', redirectUri: 'app:/back');
    await service.startOAuth(provider: 'google', redirectUri: 'app:/back');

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

  test('a storage sign-in finishes with the key it started with', () async {
    final bodies = <Map<String, dynamic>>[];
    final service = authTestService(
      database,
      MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return jsonResponse({'state': 's${bodies.length}'}, 200);
      }),
    );
    await service.startOAuth(provider: 'onedrive', redirectUri: 'app:/back');
    await service.startOAuth(provider: 'onedrive', redirectUri: 'app:/back');
    await service.exchangeOAuthCode(
      provider: 'onedrive',
      state: 's1',
      code: 'c',
    );

    final [first, second, exchange] = bodies;
    expect(base64Url.decode(first['finishKey'] as String), hasLength(32));
    expect(first['finishKey'], isNot(second['finishKey']));
    expect(exchange['finishKey'], first['finishKey']);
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

  test('signed out: there is no token', () async {
    final service = authTestService(
      database,
      MockClient((_) async => jsonResponse({}, 200)),
      accessTokenSource: () async => null,
    );

    expect(await service.getAuthToken(), isNull);
  });

  group('storage sign-in', () {
    Future<String?> headerWith({
      required String? token,
      Future<String?> Function()? accountServer,
    }) async {
      String? header;
      final service = authTestService(
        database,
        MockClient((request) async {
          header = request.headers['Authorization'];
          return jsonResponse({}, 200);
        }),
        accessTokenSource: () async => token,
        accountServerSource: accountServer,
      );
      await service.startOAuth(provider: 'google', redirectUri: 'app:/back');
      return header;
    }

    test('names the signed-in account', () async {
      expect(await headerWith(token: 'engine-token'), 'Bearer engine-token');
    });

    test('works without an account', () async {
      expect(await headerWith(token: null), isNull);
    });

    test('sends no token while the account server is unknown', () async {
      final header = await headerWith(
        token: 'engine-token',
        accountServer: () async => throw StateError('no engine'),
      );
      expect(header, isNull);
    });
  });

  test('requests go to the server of the account, not the saved one', () async {
    final hosts = <String>[];
    String? accountServer = 'https://own.example.test';
    final service = authTestService(
      database,
      MockClient((request) async {
        hosts.add(request.url.host);
        return jsonResponse({}, 200);
      }),
      accountServerSource: () async => accountServer,
    );
    await service.setServerUrl('https://other.example.test');
    await service.startOAuth(provider: 'google', redirectUri: 'app:/back');
    accountServer = null;
    await service.startOAuth(provider: 'google', redirectUri: 'app:/back');

    expect(hosts, ['own.example.test', 'other.example.test']);
  });

  test('a typed server address is checked and completed', () {
    expect(
      parseServerAddress(' syncter.example.com/ '),
      'https://syncter.example.com',
    );
    expect(
      parseServerAddress('http://nas.local:8080'),
      'http://nas.local:8080',
    );
    for (final wrong in [
      '',
      'ftp://syncter.example.com',
      'https://',
      'https://me:secret@syncter.example.com',
      'https://syncter.example.com?token=1',
      'not an address',
    ]) {
      expect(parseServerAddress(wrong), isNull, reason: wrong);
    }
  });
}

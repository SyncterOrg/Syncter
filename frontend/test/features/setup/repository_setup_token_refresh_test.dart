import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' show AppDatabase;
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/setup/application/repository_setup_controller.dart';
import 'package:syncter/src/features/setup/data/cloud_folder_repository.dart';
import 'package:syncter/src/features/setup/data/oauth_service.dart';
import 'package:syncter/src/features/setup/domain/cloud_folder.dart';

void main() {
  late AppDatabase db;
  late _FakeOAuth oauth;
  late _FakeFolders folders;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    oauth = _FakeOAuth();
    folders = _FakeFolders();
    container = ProviderContainer(
      overrides: [
        oAuthServiceProvider.overrideWithValue(oauth),
        connectionServiceProvider.overrideWithValue(ConnectionService(db)),
        cloudFolderRepositoryProvider('onedrive').overrideWithValue(folders),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> setUpWith(Connection connection) => container
      .read(repositorySetupControllerProvider.notifier)
      .setup(connection: connection, password: 'pw');

  test('an expired access token is refreshed before listing folders', () async {
    await setUpWith(
      _connection(expiry: DateTime.now().subtract(const Duration(hours: 2))),
    );

    expect(oauth.refreshes, 1);
    expect(folders.tokens, ['fresh-token']);
    final saved = await ConnectionService(db).getConnection('c1');
    expect(_token(saved!)['access_token'], 'fresh-token');
    expect(
      container.read(repositorySetupControllerProvider).value?.step,
      RepoSetupStep.selectFolder,
    );
  });

  test('a token the provider rejects is refreshed once and retried', () async {
    folders.rejectFirst = true;
    await setUpWith(
      _connection(expiry: DateTime.now().add(const Duration(hours: 1))),
    );

    expect(oauth.refreshes, 1);
    expect(folders.tokens, ['old-token', 'fresh-token']);
    expect(
      container.read(repositorySetupControllerProvider).value?.step,
      RepoSetupStep.selectFolder,
    );
  });

  test('a valid token is used as is', () async {
    await setUpWith(
      _connection(expiry: DateTime.now().add(const Duration(hours: 1))),
    );

    expect(oauth.refreshes, 0);
    expect(folders.tokens, ['old-token']);
  });
}

Connection _connection({required DateTime expiry}) {
  final now = DateTime.now();
  return Connection(
    id: 'c1',
    provider: 'onedrive',
    displayName: 'OneDrive',
    rcloneConfig: jsonEncode({
      'type': 'onedrive',
      'token': jsonEncode({
        'access_token': 'old-token',
        'refresh_token': 'refresh',
        'expiry': expiry.toUtc().toIso8601String(),
      }),
    }),
    createdAt: now,
    updatedAt: now,
  );
}

Map<String, dynamic> _token(Connection connection) {
  final config = jsonDecode(connection.rcloneConfig) as Map<String, dynamic>;
  return jsonDecode(config['token'] as String) as Map<String, dynamic>;
}

class _FakeOAuth extends OAuthService {
  _FakeOAuth() : super(_NoSyncClient());

  int refreshes = 0;

  @override
  Future<OAuthTokens> refreshTokens({
    required String provider,
    required String refreshToken,
    String? clientIdHint,
  }) async {
    refreshes++;
    return OAuthTokens(
      accessToken: 'fresh-token',
      refreshToken: refreshToken,
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
  }
}

class _FakeFolders implements CloudFolderRepository {
  final tokens = <String>[];
  bool rejectFirst = false;

  @override
  Future<List<CloudFolder>> listFolders({required String accessToken}) async {
    tokens.add(accessToken);
    if (rejectFirst && tokens.length == 1) {
      throw const OAuthApiException('rejected (401)', authRejected: true);
    }
    return const [];
  }

  @override
  Future<CloudFolder> createFolder({
    required String accessToken,
    required String name,
    CloudFolder? parent,
  }) => throw UnimplementedError();
}

class _NoSyncClient implements SyncClientService {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

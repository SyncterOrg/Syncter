import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' show AppDatabase;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/storage_login.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/connections/application/connect_controller.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/setup/data/engine_cloud_folders.dart';
import 'package:syncter/src/features/setup/data/oauth_service.dart';
import 'package:syncter/src/features/setup/data/pending_oauth_session_service.dart';

import '../../setup/fake_backup_engine.dart';

class _Folders extends Fake implements EngineCloudFolders {
  Object? error;
  Completer<void>? hold;
  final checked = <String>[];

  @override
  Future<void> checkAccess(String remoteName) async {
    checked.add(remoteName);
    await hold?.future;
    if (error != null) throw error!;
  }
}

class _OAuth extends Fake implements OAuthService {
  Completer<void>? hold;
  final codes = <String>[];

  /// The own app each sign-in started with, and the one each code came with.
  final started = <OwnStorageApp?>[];
  final finished = <OwnAppSignIn?>[];

  @override
  Future<({String url, String state, OwnAppSignIn? own})> buildAuthUrl(
    String provider, {
    int? loopbackPort,
    String? redirectUriOverride,
    OwnStorageApp? ownApp,
  }) async {
    started.add(ownApp);
    // No browser opens in a test: what was started is all it needs.
    throw const FfiException('stop here');
  }

  @override
  Future<OAuthTokens> exchangeCode({
    required String provider,
    required String code,
    required String state,
    OwnAppSignIn? own,
  }) async {
    codes.add(code);
    finished.add(own);
    await hold?.future;
    return OAuthTokens(
      accessToken: 'access',
      refreshToken: 'refresh',
      expiresAt: DateTime(2027),
    );
  }

  @override
  Future<Map<String, String>> loginConfig(
    String provider,
    OAuthTokens tokens, {
    Map<String, String> existing = const {},
  }) async => {'type': 'drive', 'token': tokens.refreshToken ?? ''};
}

class _Sessions extends Fake implements PendingOAuthSessionService {
  PendingOAuthSession? pending;

  @override
  Future<PendingOAuthSession?> load() async => pending;

  @override
  Future<void> clear() async => pending = null;
}

class _Space extends ActiveSpace {
  _Space(this.space);

  final String space;

  @override
  String build() => space;
}

const _sftp = {'type': 'sftp', 'host': 'nas.local', 'user': 'me', 'pass': 'x'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  late AppDatabase db;
  late FakeBackupEngine engine;
  late _Folders folders;
  late _OAuth oauth;
  late _Sessions sessions;
  late ProviderContainer container;

  ProviderContainer open({String space = ''}) {
    final container = ProviderContainer(
      overrides: [
        ffiRepositoryProvider.overrideWithValue(engine),
        connectionServiceProvider.overrideWithValue(ConnectionService(db)),
        repositoryConfigServiceProvider.overrideWithValue(
          RepositoryConfigService(db),
        ),
        engineCloudFoldersProvider.overrideWithValue(folders),
        oAuthServiceProvider.overrideWithValue(oauth),
        pendingOAuthSessionServiceProvider.overrideWithValue(sessions),
        activeSpaceProvider.overrideWith(() => _Space(space)),
      ],
    );
    container.listen(connectControllerProvider, (_, _) {});
    return container;
  }

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    engine = FakeBackupEngine();
    folders = _Folders();
    oauth = _OAuth();
    sessions = _Sessions();
    container = open();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  ConnectController controller() =>
      container.read(connectControllerProvider.notifier);
  ConnectStep? step() => container.read(connectControllerProvider).value?.step;
  Future<List<String>> savedConnections() async => [
    for (final c in await ConnectionService(db).getAllConnections()) c.id,
  ];

  Future<void> connectSftp({String host = 'nas.local'}) =>
      controller().startWithStaticConfig(
        provider: 'sftp',
        rcloneConfig: {..._sftp, 'host': host},
        displayName: 'SFTP — $host',
      );

  test('two servers of one kind get a login each', () async {
    await connectSftp();
    await connectSftp(host: 'other.local');

    final saved = await savedConnections();
    expect(saved.toSet(), hasLength(2));
    expect(engine.logins.keys, {for (final id in saved) 'login-$id'});
    expect(folders.checked, unorderedEquals(saved));
    expect(step(), ConnectStep.done);
  });

  test('a login that does not work is neither saved nor kept', () async {
    folders.error = const FfiException('ssh: unable to authenticate');

    await connectSftp();

    expect(container.read(connectControllerProvider).hasError, isTrue);
    expect(await savedConnections(), isEmpty);
    expect(engine.logins, isEmpty);
  });

  test('Cancel while the login is tried keeps nothing', () async {
    folders.hold = Completer();
    final connecting = connectSftp();
    await pumpEventQueue();
    expect(step(), ConnectStep.verifyingAccess);

    controller().cancel();
    folders.hold!.complete();
    await connecting;

    expect(step(), ConnectStep.idle);
    expect(await savedConnections(), isEmpty);
    expect(engine.logins, isEmpty);
  });

  test('a storage connected in a workspace stays in it', () async {
    container.dispose();
    container = open(space: 'ws-1');

    await connectSftp();

    expect(engine.logins.values.single.workspaceId, 'ws-1');
  });

  group('after the web sign-in came back', () {
    final answer = Uri.parse('https://app.example.test/?code=c1&state=s1');
    const backup = RepositoryConfig(
      id: 'b1',
      name: 'Photos',
      path: 'restic-backups',
      type: 'rclone',
      remoteName: 'drive-1',
      rcloneConfig: '{"type":"drive","loginToken":"login-drive-1"}',
    );

    PendingOAuthSession pending({
      String state = 's1',
      Duration age = Duration.zero,
      String? reconnectRepositoryId,
      OwnAppSignIn? own,
    }) => PendingOAuthSession(
      provider: 'google',
      reconnectRepositoryId: reconnectRepositoryId,
      own: own,
      state: state,
      startedAt: DateTime.now().subtract(age),
    );

    test('a new storage is connected and its code used once', () async {
      sessions.pending = pending();

      await controller().resumeFromWebCallback(answer);

      expect(step(), ConnectStep.done);
      expect(await savedConnections(), hasLength(1));
      expect(engine.reconnected, isEmpty);

      // A reload finds no sign-in to finish.
      await controller().resumeFromWebCallback(answer);
      expect(oauth.codes, ['c1']);
      expect(await savedConnections(), hasLength(1));
    });

    test(
      'an own app finishes its own sign-in in the space it is for',
      () async {
        const own = OwnAppSignIn(
          state: 's1',
          verifier: 'v',
          redirectUri: 'https://app.example.test/',
          workspaceId: 'ws-1',
        );
        final kept = pending(own: own).toJson();
        sessions.pending = PendingOAuthSession.fromJson(kept);

        await controller().resumeFromWebCallback(answer);

        expect(step(), ConnectStep.done);
        expect(oauth.finished.single?.verifier, 'v');
        expect(engine.logins.values.single.workspaceId, 'ws-1');
      },
    );

    test('the answer to another sign-in is refused', () async {
      sessions.pending = pending(state: 'mine');

      await controller().resumeFromWebCallback(answer);

      expect(container.read(connectControllerProvider).hasError, isTrue);
      expect(oauth.codes, isEmpty);
    });

    test('a sign-in left open for too long takes no answer', () async {
      for (final old in [
        pending(age: const Duration(minutes: 16)),
        // Saved by an earlier version of the app.
        const PendingOAuthSession(provider: 'google'),
      ]) {
        sessions.pending = old;

        await controller().resumeFromWebCallback(answer);

        expect(container.read(connectControllerProvider).hasError, isTrue);
      }
      expect(oauth.codes, isEmpty);
      expect(sessions.pending, isNull);
    });

    test('a refused sign-in is shown and ends', () async {
      sessions.pending = pending();

      await controller().resumeFromWebCallback(
        Uri.parse('https://app.example.test/?error=access_denied&state=s1'),
      );

      expect(container.read(connectControllerProvider).hasError, isTrue);
      expect(sessions.pending, isNull);
      expect(oauth.codes, isEmpty);
    });

    test('Cancel while the code is exchanged connects nothing', () async {
      sessions.pending = pending();
      oauth.hold = Completer();
      final resuming = controller().resumeFromWebCallback(answer);
      await pumpEventQueue();
      expect(step(), ConnectStep.exchangingToken);

      controller().cancel();
      oauth.hold!.complete();
      await resuming;

      expect(step(), ConnectStep.idle);
      expect(engine.logins, isEmpty);
      expect(await savedConnections(), isEmpty);
    });

    test('a backup reconnects and adds no second storage', () async {
      final backups = RepositoryConfigService(db);
      await backups.addRepository(backup);
      engine.settings['b1'] = {'workspaceId': 'ws-1'};
      sessions.pending = pending(reconnectRepositoryId: 'b1');

      await controller().resumeFromWebCallback(answer, reconnect: backup);

      expect(step(), ConnectStep.done);
      expect(await savedConnections(), isEmpty);
      // The login stays in the backup's workspace, not in the space shown.
      expect(engine.logins['login-drive-1']?.workspaceId, 'ws-1');
      expect(engine.reconnected, ['drive-1']);
      final row = await backups.getRepository('b1');
      expect(row?.name, 'Photos');
      expect(storageLoginTokenOf(row?.rcloneConfig), 'login-drive-1');
    });
  });

  test(
    'a backup signs in again with the kind of app it was made with',
    () async {
      RepositoryConfig backup(String id) => RepositoryConfig(
        id: id,
        name: id,
        path: 'backups',
        type: 'rclone',
        remoteName: id,
        rcloneConfig: '{"type":"onedrive","loginToken":"login-$id"}',
      );
      engine.ownAppLogins.add('login-own');
      engine.settings['own'] = {'workspaceId': 'ws-1'};

      // OneDrive answers by a link on this platform, so no port is opened.
      for (final id in ['own', 'syncters']) {
        await controller().startOAuth(
          provider: 'onedrive',
          sameApp: true,
          reconnect: backup(id),
        );
      }

      expect(oauth.started, [
        (clientId: '', clientSecret: '', workspaceId: 'ws-1'),
        null,
      ]);
    },
  );

  group('a new login for a backup', () {
    const backup = RepositoryConfig(
      id: 'b1',
      name: 'Work',
      path: 'backups',
      type: 'rclone',
      remoteName: 'nas-1',
      rcloneConfig: '{"type":"sftp","loginToken":"login-nas-1"}',
    );
    Future<void> reconnect() async {
      await RepositoryConfigService(db).addRepository(backup);
      await engine.registerRemote('nas-1', {'type': 'sftp', 'user': 'old'});
      await controller().startWithStaticConfig(
        provider: 'sftp',
        rcloneConfig: _sftp,
        displayName: 'SFTP — nas.local',
        reconnect: backup,
      );
    }

    void expectOldLogin() {
      expect(engine.logins.keys, ['login-nas-1']);
      expect(engine.logins['login-nas-1']?.config['user'], 'old');
      expect(engine.reconnected, isEmpty);
    }

    test('that does not open it leaves the stored one', () async {
      engine.checkError = const FfiException('no such file or directory');

      await reconnect();

      expect(container.read(connectControllerProvider).hasError, isTrue);
      expectOldLogin();
    });

    test('that was cancelled leaves the stored one', () async {
      engine.holdCheck = Completer();
      final reconnecting = reconnect();
      await pumpEventQueue();
      expect(step(), ConnectStep.verifyingAccess);

      controller().cancel();
      engine.holdCheck!.complete();
      await reconnecting;

      expect(step(), ConnectStep.idle);
      expectOldLogin();
    });
  });

  test('a typed login reconnects the backup it was asked for', () async {
    final backups = RepositoryConfigService(db);
    const backup = RepositoryConfig(
      id: 'b1',
      name: 'Work',
      path: 'backups',
      type: 'rclone',
      remoteName: 'nas-1',
      rcloneConfig: '{"type":"sftp","host":"nas.local"}',
    );
    await backups.addRepository(backup);

    await controller().startWithStaticConfig(
      provider: 'sftp',
      rcloneConfig: _sftp,
      displayName: 'SFTP — nas.local',
      reconnect: backup,
    );

    expect(step(), ConnectStep.done);
    expect(engine.logins.keys, ['login-nas-1']);
    expect(engine.reconnected, ['nas-1']);
    final row = await backups.getRepository('b1');
    expect(storageLoginTokenOf(row?.rcloneConfig), 'login-nas-1');
    expect(row?.rcloneConfig, isNot(contains('"pass"')));
  });
}

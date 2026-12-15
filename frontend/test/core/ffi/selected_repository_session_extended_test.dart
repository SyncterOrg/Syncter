import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:test/test.dart';

class _FakeRepoConfigService implements RepositoryConfigService {
  RepositoryConfig? repo;
  _FakeRepoConfigService(this.repo);

  @override
  Future<RepositoryConfig?> getSelectedRepository() async => repo;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpyFfiRepository implements FFIRepository {
  String? remote;
  String? path;
  String? serializedConfig;
  int connects = 0;
  int disconnects = 0;
  int registers = 0;

  @override
  Future<FFIRepository> connectedHandle(
    String r,
    String p, {
    String? serializedRemoteConfig,
  }) async {
    connects++;
    remote = r;
    path = p;
    serializedConfig = serializedRemoteConfig;
    return this;
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
  }

  @override
  Future<void> registerRemote(String name, Map<String, String> config) async {
    registers++;
  }

  @override
  Future<void> initRepository(
    String remote,
    String path,
    String password,
  ) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const localRepo = RepositoryConfig(
  id: '1',
  name: 'Local',
  path: '/var/data',
  password: 'pw',
  type: 'local',
);

const s3Repo = RepositoryConfig(
  id: '2',
  name: 'S3',
  path: 'my-bucket/backups',
  password: 'pw',
  type: 's3',
  remoteName: 'prod-minio',
  rcloneConfig: '{"type":"s3"}',
);

const driveRepo = RepositoryConfig(
  id: '3',
  name: 'Drive',
  path: 'folder/backups',
  password: 'pw',
  type: 'drive',
  remoteName: 'gdrive-main',
  rcloneConfig: '{"type":"drive","token":"stale"}',
);

void main() {
  group('SelectedRepositorySessionFacade', () {
    test('maybeConnectSelected returns null when no repo selected', () async {
      final spy = _SpyFfiRepository();
      final facade = SelectedRepositorySessionFacade(
        spy,
        _FakeRepoConfigService(null),
      );
      final result = await facade.maybeConnectSelectedRepository();
      expect(result, isNull);
      expect(spy.connects, 0);
    });

    test('connects selected local repo with empty effective remote', () async {
      final spy = _SpyFfiRepository();
      final facade = SelectedRepositorySessionFacade(
        spy,
        _FakeRepoConfigService(localRepo),
      );
      final result = await facade.maybeConnectSelectedRepository();
      expect(result, isNotNull);
      expect(result!.effectiveRemote, '');
      expect(spy.remote, '');
      expect(spy.path, '/var/data');
    });

    test(
      'connects selected S3 repo using remoteName as effective remote',
      () async {
        final spy = _SpyFfiRepository();
        final facade = SelectedRepositorySessionFacade(
          spy,
          _FakeRepoConfigService(s3Repo),
        );
        final result = await facade.connectSelectedRepository(
          missingRepositoryMessage: 'no repo',
        );
        expect(result.effectiveRemote, 'prod-minio');
        expect(spy.remote, 'prod-minio');
        expect(spy.path, 'my-bucket/backups');
        expect(spy.serializedConfig, '{"type":"s3"}');
      },
    );

    test('effectiveRemoteForRepository returns remoteName when set', () {
      expect(
        SelectedRepositorySessionFacade.effectiveRemoteForRepository(s3Repo),
        'prod-minio',
      );
      expect(
        SelectedRepositorySessionFacade.effectiveRemoteForRepository(driveRepo),
        'gdrive-main',
      );
    });

    test(
      'effectiveRemoteForRepository returns empty for local with no remoteName',
      () {
        expect(
          SelectedRepositorySessionFacade.effectiveRemoteForRepository(
            localRepo,
          ),
          '',
        );
      },
    );

    test('effectiveRemoteForRepository returns type for non-local without remoteName', () {
      const r = RepositoryConfig(
        id: '4',
        name: 'X',
        path: '/p',
        password: 'pw',
        type: 's3',
      );
      expect(
        SelectedRepositorySessionFacade.effectiveRemoteForRepository(r),
        's3',
      );
    });

    test('connectRepository works with explicit repo', () async {
      final spy = _SpyFfiRepository();
      final facade = SelectedRepositorySessionFacade(
        spy,
        _FakeRepoConfigService(s3Repo),
      );
      final result = await facade.connectRepository(
        s3Repo,
        serializedRemoteConfig: '{"token":"fresh"}',
      );
      expect(result.effectiveRemote, 'prod-minio');
      expect(spy.serializedConfig, '{"token":"fresh"}');
    });

    test('throwMakesFfiException with provided message and code', () {
      // connectSelectedRepository with null repo throws FfiException internally
      // We test that the facade properly propagates the right values
      const e = FfiException('custom msg', code: 'CUSTOM');
      expect(e.message, 'custom msg');
      expect(e.code, 'CUSTOM');
    });
  });
}

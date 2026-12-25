import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/application/account_pass_runner.dart';
import 'package:syncter/src/features/account/application/account_session_ended.dart';
import 'package:syncter/src/features/account/application/account_sign_out.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/workspace_space_store.dart';
import 'package:syncter/src/features/account/presentation/vault_gate.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/settings/application/webdav_server_provider.dart';

/// A fake engine whose [failing] exports answer with [code]. The vault is open,
/// so the gate starts unlocked.
class _Engine {
  _Engine({
    this.failing = const {},
    this.code = 'session_ended',
    this.data = const {},
  });

  final Set<String> failing;
  final String code;

  /// Answers of the exports that need more than an empty one.
  final Map<String, Map<String, dynamic>> data;

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    if (export == 'VaultStatus') {
      return {
        'success': true,
        'data': {
          'exists': true,
          'open': true,
          'deviceKeyPresent': true,
        },
      };
    }
    if (failing.contains(export)) {
      return {'success': false, 'code': code, 'error': 'engine refused'};
    }
    calls.add(export);
    if (export == 'VaultRenewRecoveryKey') {
      return {
        'success': true,
        'data': {
          'recoveryKey': 'RECOVERY-TEST',
          'recoveryKeyUnconfirmed': true,
        },
      };
    }
    return {'success': true, 'data': data[export] ?? <String, dynamic>{}};
  }

  final List<String> calls = [];
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

ProviderContainer _container(
  _Engine engine, {
  List<String>? filesCalls,
  List<Override> more = const [],
}) {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      engineVaultProvider.overrideWith(
        (ref) => EngineVault(
          storage: _MemorySecureStorage(),
          deviceKey: true,
          call: engine.call,
        ),
      ),
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: engine.call,
        ),
      ),
      locationsServiceProvider.overrideWithValue(
        LocationsService((method, payload) async {
          filesCalls?.add(method);
          return {'success': true, 'data': <String, dynamic>{}};
        }),
      ),
      workspaceSpaceStoreProvider.overrideWithValue(_MemorySpaceStore()),
      ...more,
    ],
  );
  addTearDown(container.dispose);
  // The notifier listens for the answers for as long as the container lives.
  container.read(accountSessionEndedProvider);
  return container;
}

/// Keeps the WebDAV server on until something stops it.
class _RunningWebDav extends WebDavServer {
  @override
  WebDavSession? build() => (
    backupId: 'repo-1',
    url: 'http://127.0.0.1:1/?token=t',
    ffiRepository: _NoRepository(),
  );
}

class _NoRepository implements FFIRepository {
  @override
  Future<void> stopWebDav() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemorySpaceStore implements WorkspaceSpaceStore {
  @override
  Future<String> read() async => '';

  @override
  Future<void> write(String workspaceId) async {}
}

/// Holds the key of one backup only.
class _KeysOf implements FFIRepository {
  _KeysOf(this.id);

  final String id;

  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => [
    {'id': id},
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Space extends ActiveSpace {
  _Space(this.first);

  final String first;

  @override
  String build() => first;
}

/// Stream answers reach the notifier a turn after the call throws.
Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test('a sign-out ends browsing a backup over WebDAV', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = _container(
      _Engine(),
      more: [
        appDatabaseProvider.overrideWithValue(database),
        webDavServerProvider.overrideWith(_RunningWebDav.new),
      ],
    );
    await container.read(vaultGateControllerProvider.notifier).start();
    expect(container.read(webDavServerProvider), isNotNull);
    await container.read(accountSignOutProvider.notifier).run();
    await _flush();
    expect(
      container.read(vaultGateControllerProvider),
      VaultGateState.unlocked,
      reason: 'the vault stays open, so the gate alone does not stop it',
    );
    expect(container.read(webDavServerProvider), isNull);
  });

  test('session_ended from a screen call routes to first run once', () async {
    final engine = _Engine(failing: {'AccountTwoStepStatus', 'AccountPass'});
    final container = _container(engine);
    await container.read(vaultGateControllerProvider.notifier).start();
    expect(
      container.read(vaultGateControllerProvider),
      VaultGateState.unlocked,
    );

    final notices = <bool>[];
    container.listen(
      accountSessionEndedProvider,
      (_, next) => notices.add(next),
    );

    final account = container.read(engineAccountProvider);
    await expectLater(
      account.twoStepStatus(),
      throwsA(
        isA<FfiException>().having((e) => e.code, 'code', 'session_ended'),
      ),
    );
    await _flush();

    expect(
      container.read(vaultGateControllerProvider),
      VaultGateState.uninitialized,
    );
    expect(container.read(accountSessionEndedProvider), isTrue);

    // A second answer while the app is already on first run shows nothing more.
    await expectLater(account.pass(), throwsA(isA<FfiException>()));
    await _flush();
    expect(notices, [true]);
  });

  test(
    'device_wipe_required from the account pass routes to first run',
    () async {
      final engine = _Engine(
        failing: {'AccountPass'},
        code: 'device_wipe_required',
      );
      final filesCalls = <String>[];
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final backups = RepositoryConfigService(database);
      for (final id in ['account', 'local']) {
        await backups.addRepository(
          RepositoryConfig(id: id, name: id, path: '/$id', type: 'local'),
        );
      }
      final container = _container(
        engine,
        filesCalls: filesCalls,
        more: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(backups),
          ffiRepositoryProvider.overrideWithValue(_KeysOf('local')),
          activeSpaceProvider.overrideWith(() => _Space('ws-1')),
        ],
      );
      await container.read(vaultGateControllerProvider.notifier).start();
      expect(container.read(activeSpaceProvider), 'ws-1');

      final ran = await container.read(accountPassRunnerProvider).run();
      for (var i = 0; i < 20; i++) {
        await _flush();
      }

      // Backups whose keys went with the account leave the list.
      final left = await backups.getRepositories();
      expect([for (final row in left) row.id], ['local']);
      expect(container.read(activeSpaceProvider), isEmpty);

      expect(ran, isTrue);
      expect(filesCalls, ['forget']);
      expect(
        container.read(vaultGateControllerProvider),
        VaultGateState.uninitialized,
      );
      expect(container.read(accountSessionEndedProvider), isTrue);
    },
  );

  test('using the app without an account after the session ended keeps the '
      'vault and gives it a new recovery key', () async {
    final engine = _Engine(failing: {'AccountTwoStepStatus'});
    final container = _container(engine);
    final gate = container.read(vaultGateControllerProvider.notifier);
    await gate.start();
    await expectLater(
      container.read(engineAccountProvider).twoStepStatus(),
      throwsA(isA<FfiException>()),
    );
    await _flush();
    expect(
      container.read(vaultGateControllerProvider),
      VaultGateState.uninitialized,
    );

    await gate.createVault();

    expect(engine.calls, contains('VaultRenewRecoveryKey'));
    expect(engine.calls, isNot(contains('VaultCreateLocal')));
    expect(gate.pendingRecoveryKey, 'RECOVERY-TEST');
    expect(
      container.read(vaultGateControllerProvider),
      VaultGateState.recoveryKey,
    );
  });

  test(
    'an expired session with the keys still here keeps the app open',
    () async {
      final engine = _Engine(
        failing: {'AccountTwoStepStatus'},
        data: {
          'AccountStatus': {
            'vaultOpen': true,
            'signedIn': true,
            'sessionExpired': true,
          },
        },
      );
      final container = _container(engine);
      await container.read(vaultGateControllerProvider.notifier).start();

      await expectLater(
        container.read(engineAccountProvider).twoStepStatus(),
        throwsA(isA<FfiException>()),
      );
      await _flush();

      expect(
        container.read(vaultGateControllerProvider),
        VaultGateState.unlocked,
      );
      expect(container.read(accountSessionEndedProvider), isFalse);
      final status = await container.read(engineAccountStatusProvider.future);
      expect(status.sessionExpired, isTrue);
    },
  );

  group('the account pass', () {
    test('reports the backups of workspaces the account left', () async {
      final gone = <String>[];
      final engine = _Engine(
        data: {
          'AccountPass': {
            'removedWorkspaceIds': ['ws-1'],
            'removedBackupIds': ['b-1', 'b-2'],
          },
        },
      );
      final account = _container(engine).read(engineAccountProvider);

      await AccountPassRunner(
        account,
        onBackupsGone: (ids) async => gone.addAll(ids),
      ).run();

      expect(gone, ['b-1', 'b-2']);
    });

    test('reports a device without the keys, until a pass works', () async {
      final container = _container(
        _Engine(failing: {'AccountPass'}, code: 'device_copy_missing'),
      );
      final missing = <bool>[];
      final failing = AccountPassRunner(
        container.read(engineAccountProvider),
        onKeysMissing: missing.add,
      );
      await failing.run();

      final working = AccountPassRunner(
        _container(_Engine()).read(engineAccountProvider),
        onKeysMissing: missing.add,
      );
      await working.run();

      expect(missing, [true, false]);
    });

    test('a network error says nothing about the keys', () async {
      final container = _container(
        _Engine(failing: {'AccountPass'}, code: 'NETWORK'),
      );
      final missing = <bool>[];

      await AccountPassRunner(
        container.read(engineAccountProvider),
        onKeysMissing: missing.add,
      ).run();

      expect(missing, isEmpty);
    });
  });

  test('other refusals do not route to first run', () async {
    final engine = _Engine(
      failing: {'AccountTwoStepStatus'},
      code: 'rate_limited',
    );
    final container = _container(engine);
    await container.read(vaultGateControllerProvider.notifier).start();

    await expectLater(
      container.read(engineAccountProvider).twoStepStatus(),
      throwsA(isA<FfiException>()),
    );
    await _flush();

    expect(
      container.read(vaultGateControllerProvider),
      VaultGateState.unlocked,
    );
    expect(container.read(accountSessionEndedProvider), isFalse);
  });

  testWidgets('first run shows the session notice once', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final engine = _Engine(failing: {'AccountTwoStepStatus'});
    final container = _container(engine);
    await container.read(vaultGateControllerProvider.notifier).start();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const VaultGate(child: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('This session ended. Sign in again.'), findsNothing);

    await expectLater(
      container.read(engineAccountProvider).twoStepStatus(),
      throwsA(isA<FfiException>()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('This session ended. Sign in again.'), findsOneWidget);
  });
}

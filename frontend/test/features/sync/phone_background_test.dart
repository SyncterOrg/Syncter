import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/ffi/scheduler_paths.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';
import 'package:syncter/src/features/permissions/domain/storage_access.dart';
import 'package:syncter/src/features/sync/application/background_worker.dart';
import 'package:syncter/src/features/sync/application/failed_backup_notifier.dart';
import 'package:syncter/src/features/sync/application/phone_scheduler.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart' hide SyncJob;

import '../../support/fake_scheduler_ffi.dart';

const _day = Duration.millisecondsPerDay;

class _Notifications extends LocalNotificationService {
  final List<String> shown = [];
  final List<String?> payloads = [];

  @override
  Future<bool> canPostNotifications() async => true;

  @override
  Future<void> showResult({
    required int notificationId,
    required String title,
    required String body,
    required bool success,
    String? payload,
  }) async {
    shown.add('$title | $body');
    payloads.add(payload);
  }
}

class _Conditions extends DeviceConditions {
  @override
  Future<({int batteryPercent, bool charging, String network})> read() async =>
      (batteryPercent: 42, charging: false, network: 'cellular');

  @override
  List<Stream<Object?>> get changes => const [];
}

class _Storage extends StorageAccessService {
  bool allowed = true;

  @override
  Future<StorageAccessStatus> status() async => allowed
      ? const StorageAccessStatus.notNeeded()
      : const StorageAccessStatus.denied();
}

class _Folders extends FolderPermissionService {
  _Folders(super.database);

  final List<String> log = [];

  @override
  Future<void> holdAll() async => log.add('open');

  @override
  Future<IcloudDownloadResult> downloadIcloudItems(
    List<String> paths, {
    bool placeholdersOnly = false,
  }) async {
    log.add('icloud $paths $placeholdersOnly');
    return const IcloudDownloadResult.none();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late FakeSchedulerFfi engine;
  late _Notifications notifications;
  late _Storage storage;
  late _Folders folders;
  late List<String> vaultCalls;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    notifications = _Notifications();
    storage = _Storage();
    folders = _Folders(database);
    vaultCalls = [];
    engine = FakeSchedulerFfi()
      ..on('SyncterSchedulerSetConditions', (_) => schedulerOk({}))
      ..on('SyncterSchedulerWake', (_) => schedulerOk({}))
      ..on(
        'SyncterSchedulerRunOnce',
        (_) => schedulerOk({'status': 'completed', 'ran': 1}),
      );
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(engine),
        ),
        schedulerPathsResolverProvider.overrideWithValue(
          () async => const SchedulerPaths(
            dataDir: '/support',
            databasePath: '/support/syncter.sqlite',
            vaultPath: '/support/syncter-vault.json',
            cacheDir: '/cache',
            tempDir: '/tmp',
          ),
        ),
        localNotificationServiceProvider.overrideWithValue(notifications),
        deviceConditionsProvider.overrideWithValue(_Conditions()),
        storageAccessServiceProvider.overrideWithValue(storage),
        folderPermissionServiceProvider.overrideWithValue(folders),
        engineVaultProvider.overrideWithValue(
          EngineVault(
            deviceKey: true,
            call: (export, _) async {
              vaultCalls.add(export);
              return const {
                'success': true,
                'data': {'exists': true, 'open': false},
              };
            },
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<void> addBackup({
    SyncTrigger trigger = SyncTrigger.scheduled,
    List<String> sources = const ['/Photos'],
  }) async {
    await database
        .into(database.repositories)
        .insert(
          RepositoriesCompanion.insert(
            id: 'repo-1',
            name: 'Photos',
            path: '/repo',
            password: '',
          ),
        );
    await container
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          SyncPolicy(trigger: trigger, syncSources: sources),
        );
  }

  Future<void> addJob(
    String id, {
    String status = 'failed',
    String trigger = 'scheduled',
    required int finishedAt,
  }) => database
      .into(database.syncJobs)
      .insert(
        SyncJob(
          id: id,
          repositoryId: 'repo-1',
          syncMode: 'backup',
          triggerType: trigger,
          status: status,
          progress: 0,
          filesChecked: 0,
          filesChanged: 0,
          bytesTransferred: 0,
          retryCount: 0,
          errorMessage: 'Fatal: unable to open repository',
          finishedAt: finishedAt,
          createdAt: finishedAt,
        ),
      );

  group('the closed app', () {
    test('runs what is due with the state of the phone', () async {
      await addBackup();

      await runBackgroundWork(container);

      expect(vaultCalls, ['VaultStatus', 'VaultOpenWithDeviceKey']);
      expect(folders.log.first, 'open');
      final input = jsonDecode(engine.calls.single.input!) as Map;
      expect(input['trigger'], 'worker');
      expect(input['conditions'], {
        'battery_percent': 42,
        'charging': false,
        'network': 'cellular',
        'permission_blocked': false,
      });
    });

    test('also syncs a pair of two connections', () async {
      const end = SyncEndpoint(kind: 'remote', connectionId: 'c', path: 'a');
      await container
          .read(syncPairServiceProvider)
          .save(
            SyncPair(
              id: 'pair-1',
              repositoryId: 'repo-1',
              name: 'Clouds',
              sources: const [end],
              destinations: const [end],
              scheduleType: 'interval',
              createdAt: DateTime(2026),
              updatedAt: DateTime(2026),
            ),
          );

      await runBackgroundWork(container);

      expect(engine.calls, hasLength(1));
    });

    test('does nothing when all work is by hand', () async {
      await addBackup(trigger: SyncTrigger.manual);

      await runBackgroundWork(container);

      expect(vaultCalls, isEmpty);
      expect(engine.calls, isEmpty);
    });

    test('runs nothing without the permission to read files', () async {
      await addBackup();
      storage.allowed = false;

      await runBackgroundWork(container);

      expect(engine.calls, isEmpty);
    });

    test('says once a day that the file access is off', () async {
      await addBackup();
      storage.allowed = false;

      await runBackgroundWork(container);
      await runBackgroundWork(container);
      expect(
        notifications.shown.single,
        "Backup stopped | Syncter can't read your folders. "
        'Open Syncter to allow file access.',
      );
      expect(notifications.payloads.single, 'backup:');

      final yesterday = DateTime.now().millisecondsSinceEpoch - _day;
      await (database.update(database.appPreferences)
            ..where((row) => row.key.equals('file_access_off_told')))
          .write(AppPreferencesCompanion(value: Value('$yesterday')));
      await runBackgroundWork(container);
      expect(notifications.shown, hasLength(2));
    });

    test('waits for the app that is still in memory', () async {
      await addBackup();
      var reads = 0;
      engine
        ..on(
          'SyncterSchedulerRunOnce',
          (_) => schedulerOk({'status': 'already_running'}),
        )
        ..on(
          'SyncterSchedulerState',
          (_) => schedulerOk({
            'running': true,
            'queued': [
              // The one that waits for its next try does not hold the phone.
              {'jobId': 'later', 'errorMessage': 'no network'},
              if (++reads < 3) {'jobId': 'now'},
            ],
          }),
        );

      await runBackgroundWork(container, pollEvery: Duration.zero);

      expect(reads, 3);
      expect(engine.calls.map((call) => call.export).take(3), [
        'SyncterSchedulerRunOnce',
        'SyncterSchedulerSetConditions',
        'SyncterSchedulerWake',
      ]);
    });

    test('names the backup that failed meanwhile', () async {
      await addBackup();
      await addJob('old', finishedAt: 1);
      engine.on('SyncterSchedulerRunOnce', (_) {
        return schedulerOk({'status': 'completed', 'ran': 1});
      });
      await runBackgroundWork(container);
      expect(notifications.shown, isEmpty);

      await addJob(
        'new',
        finishedAt: DateTime.now().millisecondsSinceEpoch + 60000,
      );
      await runBackgroundWork(container);
      expect(
        notifications.shown.single,
        startsWith('Backup failed | Photos: '),
      );
      expect(notifications.payloads.single, 'backup:repo-1');
    });
  });

  group('the engine learns about the phone', () {
    test('its battery, its network and the file permission', () async {
      storage.allowed = false;

      await container.read(phoneSchedulerProvider).start();

      expect(jsonDecode(engine.calls.single.input!), {
        'battery_percent': 42,
        'charging': false,
        'network': 'cellular',
        'permission_blocked': true,
      });
    });

    test('only iCloud folders are asked for hidden files', () async {
      const inICloud = '/private/var/mobile/Library/Mobile Documents/Notes';
      await addBackup(sources: ['/Photos', inICloud]);

      await container.read(phoneSchedulerProvider).openFolders();

      expect(folders.log, ['open', 'icloud [$inICloud] true']);
    });
  });

  group('a failed backup', () {
    Future<void> report() => reportFailedBackups(
      database: database,
      notifications: notifications,
      since: 0,
    );

    test('is named once a day until it works again', () async {
      await addBackup();
      final start = DateTime(2026, 12, 1).millisecondsSinceEpoch;
      await addJob('1', finishedAt: start);
      await report();
      await report();
      expect(notifications.shown, hasLength(1));

      await addJob('2', finishedAt: start + 1000);
      await report();
      expect(notifications.shown, hasLength(1));

      await addJob('3', finishedAt: start + _day);
      await report();
      expect(notifications.shown, hasLength(2));

      await addJob('4', status: 'done', finishedAt: start + _day + 1000);
      await addJob('5', finishedAt: start + _day + 2000);
      await report();
      expect(notifications.shown, hasLength(3));
    });

    test(
      'is not named when a person started it or it is tried again',
      () async {
        await addBackup();
        await addJob('1', trigger: 'manual', finishedAt: 10);
        await addJob('2', status: 'queued', finishedAt: 10);
        await report();
        expect(notifications.shown, isEmpty);
      },
    );
  });
}

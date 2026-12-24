import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/dashboard/application/backup_health.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart' as sync;

void main() {
  late AppDatabase database;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<void> record(String status, {bool runComplete = false}) => container
      .read(activityLedgerServiceProvider)
      .record(
        repositoryId: 'photos',
        kind: 'backup',
        status: status,
        title: 'Backup',
        detail: '',
        runComplete: runComplete,
      );

  Future<void> job(
    String id,
    String status,
    DateTime finishedAt, {
    String mode = 'backup',
  }) => database
      .into(database.syncJobs)
      .insert(
        SyncJobsCompanion.insert(
          id: id,
          repositoryId: 'photos',
          syncMode: Value(mode),
          status: Value(status),
          finishedAt: Value(finishedAt.millisecondsSinceEpoch),
          createdAt: finishedAt.millisecondsSinceEpoch,
        ),
      );

  Future<BackupRunTimes> read() =>
      container.read(backupRunTimesProvider('photos').future);

  test('the tray hears about a failed backup until one works again', () async {
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoriesProvider.overrideWith(
          (ref) async => const [
            RepositoryConfig(id: 'photos', name: 'Photos', path: '/photos'),
            RepositoryConfig(id: 'work', name: 'Work', path: '/work'),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(failingBackupsProvider, (_, _) {});
    Future<List<String>> failing() async {
      await pumpEventQueue();
      return container.read(failingBackupsProvider.future);
    }

    expect(await failing(), isEmpty);
    await job('1', 'dead', DateTime(2026, 12));
    expect(await failing(), ['Photos']);
    await job('2', 'done', DateTime(2026, 12, 2));
    expect(await failing(), isEmpty);
  });

  test('the newest run decides, whatever its result', () async {
    container.listen(backupRunTimesProvider('photos'), (_, _) {});
    expect((await read()).lastRunFailed, isFalse);

    await record('success');
    await pumpEventQueue();
    expect((await read()).lastRunFailed, isFalse);

    // Written after the provider was read: it notices by itself.
    await record('error');
    await pumpEventQueue();
    expect((await read()).lastRunFailed, isTrue);

    // A pause or a cancel is no run.
    await record('info');
    await pumpEventQueue();
    expect((await read()).lastRunFailed, isTrue);

    // "Nothing changed" is one.
    await record('info', runComplete: true);
    await pumpEventQueue();
    expect((await read()).lastRunFailed, isFalse);
  });

  test('scheduled runs count, folder syncs do not', () async {
    await job('good', 'done', DateTime(2026, 12, 1));
    await job('bad', 'dead', DateTime(2026, 12, 2));
    await job('sync', 'done', DateTime(2026, 12, 3), mode: 'oneWay');

    final times = await read();
    expect(times.good, DateTime(2026, 12, 1));
    expect(times.failed, DateTime(2026, 12, 2));
    expect(times.lastRunFailed, isTrue);
  });

  test('a plan is overdue after two of its intervals', () {
    final now = DateTime(2026, 12, 22, 12);
    Duration? overdue(
      String? cron,
      Duration age, {
      sync.SyncTrigger? trigger,
    }) => overdueBackup(
      sync.SyncPolicy(
        trigger: trigger ?? sync.SyncTrigger.scheduled,
        cronExpression: cron,
        syncSources: const ['/Users/alex/Work'],
      ),
      lastGood: now.subtract(age),
      now: now,
    );

    expect(overdue('@hourly', const Duration(hours: 2)), isNull);
    expect(overdue('@hourly', const Duration(hours: 3)), isNotNull);
    expect(overdue('@daily', const Duration(days: 2)), isNull);
    expect(overdue('@daily', const Duration(days: 3)), const Duration(days: 3));
    // Any other text runs daily.
    expect(overdue('0 9 * * *', const Duration(days: 3)), isNotNull);
    expect(overdue('@weekly', const Duration(days: 13)), isNull);
    expect(overdue('@weekly', const Duration(days: 15)), isNotNull);
    // Without a schedule nothing is late.
    expect(
      overdue(null, const Duration(days: 99), trigger: sync.SyncTrigger.manual),
      isNull,
    );
    expect(overdueBackup(null, lastGood: now, now: now), isNull);
  });
}

import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/features/activity/application/latest_run_providers.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late ActivityLedgerService ledger;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    ledger = ActivityLedgerService(database);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        activityLedgerServiceProvider.overrideWithValue(ledger),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  test('manual ledger run gives problems and skipped files', () async {
    const problem = IgnoreProblem(
      file: '/data/.stignore',
      kind: IgnoreProblemKind.invalidLine,
      line: 1,
    );
    await ledger.record(
      repositoryId: 'repo-1',
      kind: 'backup',
      status: 'info',
      title: 'Backed up, 1 file skipped',
      detail: 'Documents',
      runComplete: true,
      ignoreProblems: const [problem],
      skippedCount: 1,
      skipped: const [
        BackupPathIssue(path: '/data/locked', reason: 'permission'),
      ],
    );

    final latest = await container.read(
      latestBackupRunProvider('repo-1').future,
    );
    expect(latest, isNotNull);
    expect(latest!.ignoreProblems, [problem]);
    expect(latest.hasSkippedFiles, isTrue);
    expect(latest.skipped.single.path, '/data/locked');

    await Future<void>.delayed(const Duration(milliseconds: 2));
    await ledger.record(
      repositoryId: 'repo-1',
      kind: 'backup',
      status: 'success',
      title: 'Backup completed',
      detail: 'New version saved.',
      runComplete: true,
    );
    container.invalidate(latestBackupRunProvider('repo-1'));
    final clean = await container.read(
      latestBackupRunProvider('repo-1').future,
    );
    expect(clean!.ignoreProblems, isEmpty);
    expect(clean.hasSkippedFiles, isFalse);
  });

  test('a pause notice after a problem run does not clear it', () async {
    const problem = IgnoreProblem(
      file: '/data/.stignore',
      kind: IgnoreProblemKind.unreadable,
    );
    await ledger.record(
      repositoryId: 'repo-1',
      kind: 'backup',
      status: 'info',
      title: 'Backup completed',
      detail: 'New version saved.',
      runComplete: true,
      ignoreProblems: const [problem],
    );
    await Future<void>.delayed(const Duration(milliseconds: 2));
    // The scheduler records pause and interruption notices as activity
    // entries; they are not a run that found no problem.
    await ledger.record(
      repositoryId: 'repo-1',
      kind: 'backup',
      status: 'info',
      title: 'Backup paused',
      detail: 'Paused before it finished. Resume it to continue.',
    );

    final latest = await container.read(
      latestBackupRunProvider('repo-1').future,
    );
    expect(latest!.ignoreProblems, [problem]);
  });

  test('scheduled job row gives problems, clean run clears them', () async {
    final base = DateTime(2026, 1, 2, 3).millisecondsSinceEpoch;
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'job-1',
            repositoryId: 'repo-1',
            status: const drift.Value('done'),
            createdAt: base,
            finishedAt: drift.Value(base + 1000),
            skippedJson: drift.Value(
              jsonEncode({
                'skipped_count': 0,
                'skipped': [],
                'empty_sources': [],
                'ignore_problems': [
                  {'file': '/data/.gitignore', 'kind': 'unreadable'},
                ],
                'ignore_problems_count': 250,
              }),
            ),
          ),
        );

    final latest = await container.read(
      latestBackupRunProvider('repo-1').future,
    );
    expect(latest!.ignoreProblems.single.kind, IgnoreProblemKind.unreadable);
    expect(latest.ignoreProblemsCount, 250);

    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'job-2',
            repositoryId: 'repo-1',
            status: const drift.Value('done'),
            createdAt: base + 2000,
            finishedAt: drift.Value(base + 3000),
          ),
        );
    container.invalidate(latestBackupRunProvider('repo-1'));
    final clean = await container.read(
      latestBackupRunProvider('repo-1').future,
    );
    expect(clean!.ignoreProblems, isEmpty);
    expect(clean.finishedAt, DateTime.fromMillisecondsSinceEpoch(base + 3000));
  });

  test('folder-sync stats give problems, failed run keeps them', () async {
    final base = DateTime(2026, 1, 2, 3).millisecondsSinceEpoch;
    await database
        .into(database.syncRuns)
        .insert(
          SyncRunsCompanion.insert(
            id: 'run-1',
            pairId: 'pair-1',
            status: const drift.Value('success'),
            startedAt: base,
            finishedAt: drift.Value(base + 10),
            statsJson: drift.Value(
              jsonEncode({
                'status': 'success',
                'ignore_problems': [
                  {
                    'file': '/src/.stignore',
                    'kind': 'include_missing',
                    'include': 'extra.txt',
                  },
                ],
              }),
            ),
          ),
        );
    final latest = await container.read(
      latestSyncPairRunProvider('pair-1').future,
    );
    expect(
      latest!.ignoreProblems.single.subtitle,
      'Include “extra.txt” not found',
    );

    await database
        .into(database.syncRuns)
        .insert(
          SyncRunsCompanion.insert(
            id: 'run-2',
            pairId: 'pair-1',
            status: const drift.Value('failed'),
            startedAt: base + 20,
            finishedAt: drift.Value(base + 30),
            statsJson: const drift.Value('{}'),
          ),
        );
    container.invalidate(latestSyncPairRunProvider('pair-1'));
    final still = await container.read(
      latestSyncPairRunProvider('pair-1').future,
    );
    expect(still!.ignoreProblems, hasLength(1));
    expect(still.finishedAt, DateTime.fromMillisecondsSinceEpoch(base + 10));

    await database
        .into(database.syncRuns)
        .insert(
          SyncRunsCompanion.insert(
            id: 'run-3',
            pairId: 'pair-1',
            status: const drift.Value('success'),
            startedAt: base + 40,
            finishedAt: drift.Value(base + 50),
            statsJson: const drift.Value('{"status":"success"}'),
          ),
        );
    container.invalidate(latestSyncPairRunProvider('pair-1'));
    final clean = await container.read(
      latestSyncPairRunProvider('pair-1').future,
    );
    expect(clean!.ignoreProblems, isEmpty);
  });

  test('a capped ledger run reports the exact ignoreProblemsCount', () async {
    // The Go scheduler writes the ledger JSON itself; the reader must pick up
    // the count key beside the capped list (contract section 5).
    await database
        .into(database.appPreferences)
        .insert(
          AppPreferencesCompanion.insert(
            key: 'activity_ledger_v1',
            value: jsonEncode([
              {
                'id': 'ledger-1',
                'repositoryId': 'repo-1',
                'kind': 'backup',
                'status': 'info',
                'title': 'Backed up, 1 file skipped',
                'detail': 'Documents',
                'occurredAt': '2026-12-16T09:41:00.000',
                'runComplete': true,
                'ignoreProblems': [
                  {
                    'file': '/data/.stignore',
                    'kind': 'invalid_line',
                    'line': 3,
                  },
                ],
                'ignoreProblemsCount': 250,
              },
            ]),
          ),
        );

    final latest = await container.read(
      latestBackupRunProvider('repo-1').future,
    );
    expect(latest, isNotNull);
    expect(latest!.ignoreProblems, hasLength(1));
    expect(latest.ignoreProblemsCount, 250);
  });

  test('a Dart-written ledger entry stores its ignoreProblemsCount', () async {
    await ledger.record(
      repositoryId: 'repo-1',
      kind: 'backup',
      status: 'info',
      title: 'Backed up, 1 file skipped',
      detail: 'Documents',
      runComplete: true,
      ignoreProblems: const [
        IgnoreProblem(
          file: '/data/.stignore',
          kind: IgnoreProblemKind.unreadable,
        ),
      ],
      ignoreProblemsCount: 250,
    );
    final entries = await ledger.allEntries();
    expect(entries.single.ignoreProblemsCount, 250);
    expect(entries.single.toJson()['ignoreProblemsCount'], 250);
    final reloaded = ActivityLedgerEntry.fromJson(entries.single.toJson());
    expect(reloaded.ignoreProblemsCount, 250);
  });
}

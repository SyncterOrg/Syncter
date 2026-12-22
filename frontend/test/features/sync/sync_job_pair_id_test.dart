import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/features/sync/domain/sync_types.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pair id round-trips through the existing skipped_json column', () {
    final encoded = encodeSyncJobSkippedJson(
      count: 0,
      skipped: const [],
      emptySources: const [],
      pairId: 'pair-1',
    );
    expect(parseSyncJobSkippedJson(encoded).pairId, 'pair-1');

    final job = SyncJob(
      id: 'job-1',
      repositoryId: 'repo-1',
      pairId: 'pair-1',
      syncMode: SyncMode.twoWay,
      triggerType: 'scheduled',
      status: SyncJobStatus.done,
    );
    final map = job.toMap();
    expect(map['pair_id'], 'pair-1');
    expect(SyncJob.fromMap(map).pairId, 'pair-1');
  });

  test('a stored pair id survives a restart on the sync job row', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'pair-job',
            repositoryId: 'repo-1',
            createdAt: 1,
            skippedJson: drift.Value(
              encodeSyncJobSkippedJson(
                count: 0,
                skipped: const [],
                emptySources: const [],
                pairId: 'pair-1',
              ),
            ),
          ),
        );
    final row = (await database.select(database.syncJobs).get()).single;
    expect(parseSyncJobSkippedJson(row.skippedJson).pairId, 'pair-1');
  });
}

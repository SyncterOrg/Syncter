import 'package:test/test.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

void main() {
  group('SyncPolicy', () {
    test('defaults are correct', () {
      const policy = SyncPolicy();
      expect(policy.mode, SyncMode.backup);
      expect(policy.direction, SyncDirection.localToRemote);
      expect(policy.trigger, SyncTrigger.manual);
      expect(policy.batteryAware, true);
      expect(policy.conflictResolution, ConflictResolution.newer);
    });

    test('roundtrips through JSON', () {
      final policy = SyncPolicy(
        mode: SyncMode.oneWay,
        direction: SyncDirection.localToRemote,
        trigger: SyncTrigger.scheduled,
        cronExpression: '0 */4 * * *',
        conflictResolution: ConflictResolution.newer,
        retention: const RetentionPolicy(keepDaily: 7, keepWeekly: 4),
        deleteAtDest: true,
        batteryAware: true,
      );

      final json = policy.toJson();
      final restored = SyncPolicy.fromJson(json);
      expect(restored.mode, policy.mode);
      expect(restored.trigger, policy.trigger);
      expect(restored.cronExpression, policy.cronExpression);
      expect(restored.retention.keepDaily, 7);
      expect(restored.deleteAtDest, true);
    });

    test('parses sync mode strings', () {
      expect(SyncPolicy.fromJson({'mode': 'backup'}).mode, SyncMode.backup);
      expect(SyncPolicy.fromJson({'mode': 'oneWay'}).mode, SyncMode.oneWay);
      expect(SyncPolicy.fromJson({'mode': 'twoWay'}).mode, SyncMode.twoWay);
      expect(SyncPolicy.fromJson({'mode': 'unknown'}).mode, SyncMode.backup);
    });

    test('parses trigger strings', () {
      expect(
        SyncPolicy.fromJson({'trigger': 'manual'}).trigger,
        SyncTrigger.manual,
      );
      expect(
        SyncPolicy.fromJson({'trigger': 'scheduled'}).trigger,
        SyncTrigger.scheduled,
      );
      expect(
        SyncPolicy.fromJson({'trigger': 'onFileChange'}).trigger,
        SyncTrigger.onFileChange,
      );
      expect(
        SyncPolicy.fromJson({'trigger': 'onAppOpen'}).trigger,
        SyncTrigger.onAppOpen,
      );
    });

    test('parses conflict resolution strings', () {
      expect(
        SyncPolicy.fromJson({'conflictResolution': 'newer'}).conflictResolution,
        ConflictResolution.newer,
      );
      expect(
        SyncPolicy.fromJson({'conflictResolution': 'local'}).conflictResolution,
        ConflictResolution.local,
      );
      expect(
        SyncPolicy.fromJson({'conflictResolution': 'remote'})
            .conflictResolution,
        ConflictResolution.remote,
      );
      expect(
        SyncPolicy.fromJson({'conflictResolution': 'manual'})
            .conflictResolution,
        ConflictResolution.manual,
      );
    });

    test('parses network constraint strings', () {
      expect(
        SyncPolicy.fromJson({'network': 'any'}).network,
        NetworkConstraint.any,
      );
      expect(
        SyncPolicy.fromJson({'network': 'wifiOnly'}).network,
        NetworkConstraint.wifiOnly,
      );
    });

    test('RetentionPolicy defaults', () {
      const r = RetentionPolicy();
      expect(r.keepHourly, 24);
      expect(r.keepDaily, 7);
      expect(r.keepWeekly, 4);
      expect(r.keepMonthly, 6);
      expect(r.keepYearly, 2);
      expect(r.autoCleanup, false);
      expect(r.autoCheck, true);
      expect(r.checkIntervalHours, 168);
    });

    test('RetentionPolicy roundtrips through JSON', () {
      final r = RetentionPolicy(
        keepHourly: 48,
        keepDaily: 14,
        keepWeekly: 8,
        keepMonthly: 12,
        keepYearly: 3,
        autoCleanup: false,
        autoCheck: true,
        checkIntervalHours: 72,
      );
      final json = r.toJson();
      final restored = RetentionPolicy.fromJson(json);
      expect(restored.keepHourly, 48);
      expect(restored.keepDaily, 14);
      expect(restored.keepWeekly, 8);
      expect(restored.autoCleanup, false);
      expect(restored.checkIntervalHours, 72);
    });
  });

  group('SyncProgress', () {
    test('parses from map correctly', () {
      final progress = SyncProgress.fromMap({
        'message_type': 'status',
        'running': true,
        'mode': 'sync',
        'phase': 'syncing',
        'seconds_elapsed': 30,
        'seconds_remaining': 120,
        'percent_done': 0.5,
        'total_files': 100,
        'files_done': 50,
        'total_bytes': 1000000,
        'bytes_done': 500000,
        'files_checked': 45,
        'errors_count': 0,
        'differences': 0,
      });

      expect(progress.running, true);
      expect(progress.phase, 'syncing');
      expect(progress.percentDone, 0.5);
      expect(progress.totalFiles, 100);
      expect(progress.filesDone, 50);
      expect(progress.secondsElapsed, 30);
      expect(progress.secondsRemaining, 120);
    });

    test('percentDone is clamped to 0-1', () {
      expect(SyncProgress.fromMap({'percent_done': -0.5}).percentDone, 0);
      expect(SyncProgress.fromMap({'percent_done': 1.5}).percentDone, 1);
      expect(SyncProgress.fromMap({'percent_done': 0.75}).percentDone, 0.75);
    });

    test('defaults are all zero/false', () {
      const p = SyncProgress();
      expect(p.running, false);
      expect(p.percentDone, 0);
      expect(p.totalFiles, 0);
      expect(p.filesDone, 0);
      expect(p.mode, '');
      expect(p.phase, '');
    });
  });

  group('SyncJob', () {
    test('parses from map correctly', () {
      final now = DateTime.now();
      final job = SyncJob.fromMap({
        'id': 'test-id',
        'repository_id': 'repo-1',
        'sync_mode': 'oneWay',
        'trigger_type': 'scheduled',
        'status': 'done',
        'progress': 1.0,
        'files_checked': 50,
        'files_changed': 5,
        'bytes_transferred': 1024000,
        'snapshot_id': 'abc123',
        'retry_count': 0,
        'started_at': now
            .subtract(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
        'finished_at': now.millisecondsSinceEpoch,
        'created_at': now
            .subtract(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      });

      expect(job.id, 'test-id');
      expect(job.repositoryId, 'repo-1');
      expect(job.syncMode, SyncMode.oneWay);
      expect(job.status, SyncJobStatus.done);
      expect(job.progress, 1.0);
      expect(job.snapshotId, 'abc123');
      expect(job.duration, isNotNull);
    });

    test('defaults for missing fields', () {
      final job = SyncJob.fromMap({
        'id': 'test-id',
        'repository_id': 'repo-1',
        'sync_mode': 'backup',
        'trigger_type': 'manual',
        'status': 'queued',
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });

      expect(job.progress, 0);
      expect(job.filesChecked, 0);
      expect(job.filesChanged, 0);
      expect(job.bytesTransferred, 0);
      expect(job.snapshotId, isNull);
      expect(job.errorMessage, isNull);
      expect(job.retryCount, 0);
    });

    test('copyWith preserves values', () {
      final job = SyncJob(
        id: 'test-id',
        repositoryId: 'repo-1',
        syncMode: SyncMode.backup,
        triggerType: 'manual',
        status: SyncJobStatus.queued,
      );

      final updated = job.copyWith(status: SyncJobStatus.active, progress: 0.5);
      expect(updated.id, 'test-id');
      expect(updated.status, SyncJobStatus.active);
      expect(updated.progress, 0.5);
      expect(updated.syncMode, SyncMode.backup);
    });

    test('job status parsing', () {
      expect(statusFromMap('queued'), SyncJobStatus.queued);
      expect(statusFromMap('active'), SyncJobStatus.active);
      expect(statusFromMap('done'), SyncJobStatus.done);
      expect(statusFromMap('failed'), SyncJobStatus.failed);
      expect(statusFromMap('dead'), SyncJobStatus.dead);
      expect(statusFromMap('paused'), SyncJobStatus.paused);
    });

    test('a stopped job is over, and not a failure', () {
      for (final status in [
        SyncJobStatus.cancelled,
        SyncJobStatus.interrupted,
      ]) {
        final job = SyncJob.fromMap({
          'id': 'id',
          'repository_id': 'repo-1',
          'status': status.name,
          'created_at': 1,
        });
        expect(job.status, status);
        expect(job.status.isTerminal, isTrue);
      }
    });

    test('duration is computed correctly', () {
      final startedAt = DateTime(2025, 1, 1, 12, 0);
      final finishedAt = DateTime(2025, 1, 1, 12, 5);
      final job = SyncJob(
        id: 'test',
        repositoryId: 'r',
        syncMode: SyncMode.backup,
        triggerType: 'manual',
        status: SyncJobStatus.done,
        startedAt: startedAt,
        finishedAt: finishedAt,
        createdAt: startedAt,
      );

      expect(job.duration, const Duration(minutes: 5));
    });

    test('duration is null when not finished', () {
      final job = SyncJob(
        id: 'test',
        repositoryId: 'r',
        syncMode: SyncMode.backup,
        triggerType: 'manual',
        status: SyncJobStatus.active,
        startedAt: DateTime.now(),
      );
      expect(job.duration, isNull);
    });
  });

  group('SyncResult', () {
    test('parses from FFI response map', () {
      final result = SyncResult.fromMap({
        'success': true,
        'data': {
          'mode': 'sync',
          'source': '/home/user/docs',
          'dest': 'gdrive:backup',
          'differences': 0,
          'files_checked': 150,
          'files_synced': 5,
        },
      }, SyncMode.oneWay);

      expect(result.success, true);
      expect(result.mode, SyncMode.oneWay);
      expect(result.filesChecked, 150);
      expect(result.filesSynced, 5);
      expect(result.differences, 0);
    });

    test('parses error response', () {
      final result = SyncResult.fromMap({
        'success': false,
        'error': 'source not found',
        'code': 'SOURCE_ERROR',
      }, SyncMode.oneWay);

      expect(result.success, false);
      expect(result.error, 'source not found');
      expect(result.errorCode, 'SOURCE_ERROR');
    });

    test('parses bisync conflicts', () {
      final result = SyncResult.fromMap({
        'success': true,
        'data': {
          'mode': 'bisync',
          'files_checked': 200,
          'files_synced': 10,
          'conflicts': ['file1.txt', 'file2.txt'],
          'conflict_count': 2,
          'conflict_resolve': 'newer',
        },
      }, SyncMode.twoWay);

      expect(result.success, true);
      expect(result.conflicts.length, 2);
      expect(result.conflicts.first, 'file1.txt');
    });

    test('handles null data gracefully', () {
      final result = SyncResult.fromMap({'success': true}, SyncMode.backup);

      expect(result.success, true);
      expect(result.filesChecked, 0);
      expect(result.filesSynced, 0);
      expect(result.conflicts, []);
    });
  });

  group('SyncMode', () {
    test('helper properties', () {
      expect(SyncMode.backup.isBackup, true);
      expect(SyncMode.backup.isOneWay, false);
      expect(SyncMode.backup.isTwoWay, false);

      expect(SyncMode.oneWay.isBackup, false);
      expect(SyncMode.oneWay.isOneWay, true);
      expect(SyncMode.oneWay.isTwoWay, false);

      expect(SyncMode.twoWay.isBackup, false);
      expect(SyncMode.twoWay.isOneWay, false);
      expect(SyncMode.twoWay.isTwoWay, true);
    });
  });

  group('SyncDirection', () {
    test('helper properties', () {
      expect(SyncDirection.localToRemote.isLocalToRemote, true);
      expect(SyncDirection.localToRemote.isRemoteToLocal, false);
      expect(SyncDirection.remoteToLocal.isLocalToRemote, false);
      expect(SyncDirection.remoteToLocal.isRemoteToLocal, true);
    });
  });

  group('SyncJobStatus', () {
    test('isTerminal', () {
      expect(SyncJobStatus.done.isTerminal, true);
      expect(SyncJobStatus.failed.isTerminal, true);
      expect(SyncJobStatus.dead.isTerminal, true);
      expect(SyncJobStatus.queued.isTerminal, false);
      expect(SyncJobStatus.active.isTerminal, false);
      expect(SyncJobStatus.paused.isTerminal, false);
    });

    test('isRunning', () {
      expect(SyncJobStatus.active.isRunning, true);
      expect(SyncJobStatus.queued.isRunning, false);
      expect(SyncJobStatus.done.isRunning, false);
    });
  });

  group('NetworkConstraint', () {
    test('enum values', () {
      expect(NetworkConstraint.any.name, 'any');
      expect(NetworkConstraint.wifiOnly.name, 'wifiOnly');
      expect(NetworkConstraint.unmeteredOnly.name, 'unmeteredOnly');
    });
  });
}

/// Helper for status parsing (mirrors SyncJob._parseJobStatus)
SyncJobStatus statusFromMap(String? value) {
  switch (value) {
    case 'active':
      return SyncJobStatus.active;
    case 'done':
      return SyncJobStatus.done;
    case 'failed':
      return SyncJobStatus.failed;
    case 'dead':
      return SyncJobStatus.dead;
    case 'paused':
      return SyncJobStatus.paused;
    default:
      return SyncJobStatus.queued;
  }
}

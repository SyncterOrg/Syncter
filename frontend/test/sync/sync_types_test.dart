import 'package:test/test.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

void main() {
  group('SyncPolicy', () {
    test('defaults are correct', () {
      const policy = SyncPolicy();
      expect(policy.trigger, SyncTrigger.manual);
      expect(policy.batteryAware, true);
    });

    test('roundtrips through JSON', () {
      final policy = SyncPolicy(
        trigger: SyncTrigger.scheduled,
        cronExpression: '0 */4 * * *',
        retention: const RetentionPolicy(keepDaily: 7, keepWeekly: 4),
        batteryAware: true,
      );

      final json = policy.toJson();
      final restored = SyncPolicy.fromJson(json);
      expect(restored.trigger, policy.trigger);
      expect(restored.cronExpression, policy.cronExpression);
      expect(restored.retention.keepDaily, 7);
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

  group('SyncJob', () {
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

    test('a stopped job is over, and not a failure', () {
      expect(SyncJobStatus.cancelled.isTerminal, isTrue);
      expect(SyncJobStatus.interrupted.isTerminal, isTrue);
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

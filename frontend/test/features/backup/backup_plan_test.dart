import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:syncter/src/features/backup/domain/backup_plan.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

void main() {
  test('a plan round-trips through the stored policy', () {
    const old = SyncPolicy(retention: RetentionPolicy(keepDaily: 3));
    final plan = withBackupPlan(
      old,
      folders: ['/Users/me/Documents', '/Users/me/Desktop'],
      frequency: BackupFrequency.weekly,
    );

    expect(plan.trigger, SyncTrigger.scheduled);
    expect(plan.cronExpression, '@weekly');
    expect(plan.retention.keepDaily, 3, reason: 'other settings are kept');
    expect(BackupFrequency.of(plan), BackupFrequency.weekly);
    expect(backupPlanSummary(plan), '2 folders · Every week');
  });

  test('"Only when I choose" is a manual trigger', () {
    final plan = withBackupPlan(
      const SyncPolicy(),
      folders: ['/a'],
      frequency: BackupFrequency.manual,
    );
    expect(plan.trigger, SyncTrigger.manual);
    expect(BackupFrequency.of(plan), BackupFrequency.manual);
    expect(backupPlanSummary(plan), '1 folder · Only when I choose');
  });

  test('a trigger the plan does not offer is kept', () {
    for (final trigger in [SyncTrigger.onFileChange, SyncTrigger.onAppOpen]) {
      final policy = SyncPolicy(trigger: trigger, syncSources: const ['/a']);
      final frequency = BackupFrequency.of(policy);
      final plan = withBackupPlan(
        policy,
        folders: ['/a', '/b'],
        frequency: frequency,
      );
      expect(plan.trigger, trigger);
    }
  });

  test('a file change plan is not promised on a phone', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const plan = SyncPolicy(
      trigger: SyncTrigger.onFileChange,
      syncSources: ['/a'],
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(backupPlanSummary(plan), '1 folder · Does not run on this phone');
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(backupPlanSummary(plan), '1 folder · When files change');
  });

  test('a schedule the app does not know is shown as daily', () {
    const policy = SyncPolicy(
      trigger: SyncTrigger.scheduled,
      cronExpression: '0 */4 * * *',
    );
    expect(BackupFrequency.of(policy), BackupFrequency.daily);
  });

  test('no folders means no plan', () {
    expect(hasBackupPlan(const SyncPolicy()), isFalse);
    expect(backupPlanSummary(const SyncPolicy()), isNull);
  });

  group('sourceOverlapProblem', () {
    String? check(String source, String backup, {String type = 'local'}) =>
        sourceOverlapProblem(source, backupPath: backup, backupType: type);

    test('refuses the backup folder itself', () {
      expect(check('/data/Backups', '/data/Backups'), isNotNull);
      expect(check('/data/Backups/', '/data/Backups'), isNotNull);
    });

    test('refuses a folder that contains the backup', () {
      expect(check('/data', '/data/Backups'), contains('holds the backup'));
    });

    test('refuses a folder inside the backup', () {
      expect(check('/data/Backups/keys', '/data/Backups'), contains('inside'));
    });

    test('allows unrelated and sibling folders', () {
      expect(check('/data/Photos', '/data/Backups'), isNull);
      expect(check('/data/Backups-old', '/data/Backups'), isNull);
      expect(check('/data/Backups ', '/data/Backups'), isNull);
    });

    test('ignores cloud backups', () {
      expect(check('/data', 'bucket/data', type: 's3'), isNull);
    });
  });

  group('excludeBackupLocation', () {
    test('adds a local backup folder once', () {
      expect(
        excludeBackupLocation(
          const ['/tmp'],
          backupPath: '/data/Backups/',
          backupType: 'local',
        ),
        ['/tmp', '/data/Backups'],
      );
      expect(
        excludeBackupLocation(
          const ['/data/Backups'],
          backupPath: '/data/Backups',
          backupType: 'local',
        ),
        ['/data/Backups'],
      );
    });

    test('stores a Windows path in slash form', () {
      expect(
        excludeBackupLocation(
          const [],
          backupPath: r'C:\Data\Backups\',
          backupType: 'local',
          context: p.windows,
        ),
        ['C:/Data/Backups'],
      );
    });

    test('leaves a POSIX path unchanged', () {
      expect(
        excludeBackupLocation(
          const [],
          backupPath: '/data/Backups',
          backupType: 'local',
          context: p.posix,
        ),
        ['/data/Backups'],
      );
      expect(
        excludeBackupLocation(
          const [r'C:\Data\Backups'],
          backupPath: r'C:\Data\Backups',
          backupType: 'local',
          context: p.windows,
        ),
        [r'C:\Data\Backups'],
        reason:
            'a slash-form path added again under its Windows form is '
            'not appended twice',
      );
    });

    test('adds a mixed-slash Windows path only once', () {
      expect(
        excludeBackupLocation(
          const [r'C:\Data\Backups'],
          backupPath: 'C:/Data/Backups',
          backupType: 'local',
          context: p.windows,
        ),
        [r'C:\Data\Backups'],
      );
      expect(
        excludeBackupLocation(
          const ['C:/Data/Backups'],
          backupPath: r'C:\Data\Backups',
          backupType: 'local',
          context: p.windows,
        ),
        ['C:/Data/Backups'],
      );
    });

    test('leaves cloud backups alone', () {
      expect(
        excludeBackupLocation(
          const [],
          backupPath: 'bucket/x',
          backupType: 's3',
        ),
        isEmpty,
      );
    });
  });
}

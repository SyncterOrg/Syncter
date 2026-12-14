import 'package:test/test.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

void main() {
  group('RetentionPolicy JSON', () {
    test('toJson uses the lower-case keys read by the Go FFI layer', () {
      const policy = RetentionPolicy(
        keepHourly: 1,
        keepDaily: 2,
        keepWeekly: 3,
        keepMonthly: 4,
        keepYearly: 5,
        autoCleanup: false,
        autoCheck: false,
        checkIntervalHours: 24,
      );

      expect(policy.toJson(), {
        'hourly': 1,
        'daily': 2,
        'weekly': 3,
        'monthly': 4,
        'yearly': 5,
        'autoCleanup': false,
        'autoCheck': false,
        'checkIntervalHours': 24,
      });
      expect(policy.toJson().containsKey('keepHourly'), isFalse);
      expect(policy.toJson().containsKey('keepDaily'), isFalse);
      expect(policy.toJson().containsKey('keepWeekly'), isFalse);
      expect(policy.toJson().containsKey('keepMonthly'), isFalse);
      expect(policy.toJson().containsKey('keepYearly'), isFalse);
    });

    test('round-trips through JSON', () {
      const policy = RetentionPolicy(
        keepHourly: 48,
        keepDaily: 14,
        keepWeekly: 8,
        keepMonthly: 12,
        keepYearly: 3,
        autoCleanup: false,
        autoCheck: false,
        checkIntervalHours: 72,
      );

      final restored = RetentionPolicy.fromJson(policy.toJson());

      expect(restored.keepHourly, policy.keepHourly);
      expect(restored.keepDaily, policy.keepDaily);
      expect(restored.keepWeekly, policy.keepWeekly);
      expect(restored.keepMonthly, policy.keepMonthly);
      expect(restored.keepYearly, policy.keepYearly);
      expect(restored.autoCleanup, policy.autoCleanup);
      expect(restored.autoCheck, policy.autoCheck);
      expect(restored.checkIntervalHours, policy.checkIntervalHours);
    });

    test('fromJson still accepts legacy camelCase keys', () {
      final restored = RetentionPolicy.fromJson({
        'keepHourly': 11,
        'keepDaily': 12,
        'keepWeekly': 13,
        'keepMonthly': 14,
        'keepYearly': 15,
        'autoCleanup': false,
        'autoCheck': false,
        'checkIntervalHours': 96,
      });

      expect(restored.keepHourly, 11);
      expect(restored.keepDaily, 12);
      expect(restored.keepWeekly, 13);
      expect(restored.keepMonthly, 14);
      expect(restored.keepYearly, 15);
      expect(restored.autoCleanup, false);
      expect(restored.autoCheck, false);
      expect(restored.checkIntervalHours, 96);
    });

    test('fromJson prefers lower-case keys when both are present', () {
      final restored = RetentionPolicy.fromJson({
        'hourly': 1,
        'daily': 2,
        'weekly': 3,
        'monthly': 4,
        'yearly': 5,
        'keepHourly': 99,
        'keepDaily': 99,
        'keepWeekly': 99,
        'keepMonthly': 99,
        'keepYearly': 99,
      });

      expect(restored.keepHourly, 1);
      expect(restored.keepDaily, 2);
      expect(restored.keepWeekly, 3);
      expect(restored.keepMonthly, 4);
      expect(restored.keepYearly, 5);
    });

    test('missing autoCleanup defaults off', () {
      final restored = RetentionPolicy.fromJson({});
      expect(restored.autoCleanup, false);
    });
  });
}

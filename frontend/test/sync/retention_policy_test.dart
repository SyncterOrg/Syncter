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

    test('missing autoCleanup defaults off', () {
      final restored = RetentionPolicy.fromJson({});
      expect(restored.autoCleanup, false);
    });
  });
}

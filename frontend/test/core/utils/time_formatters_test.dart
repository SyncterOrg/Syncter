import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/utils/time_formatters.dart';

void main() {
  final now = DateTime(2026, 12, 15, 12, 0);

  test('today uses Today, HH:mm', () {
    expect(
      formatFriendlyDateTime(DateTime(2026, 12, 15, 9, 41), now: now),
      'Today, 09:41',
    );
  });

  test('yesterday and earlier days keep minute precision', () {
    expect(
      formatFriendlyDateTime(DateTime(2026, 12, 14, 9, 41), now: now),
      'Yesterday, 09:41',
    );
    expect(
      formatFriendlyDateTime(DateTime(2026, 12, 1, 9, 41), now: now),
      'Dec 1, 09:41',
    );
    expect(
      formatFriendlyDateTime(DateTime(2025, 12, 14, 9, 41), now: now),
      '2025-12-14 09:41',
    );
  });
}

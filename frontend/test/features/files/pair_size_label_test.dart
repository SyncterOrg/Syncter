import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/files/domain/entry_status.dart';

void main() {
  group('sync pair size refusal label', () {
    test('names the pair storage', () {
      expect(
        pairStatusLabel('error', error: 'too_large', storage: 'Drive'),
        'Too large for Drive',
      );
      expect(pairErrorDetail('error', 'too_large'), isNull);
    });

    test('reads Too large when no storage name is known', () {
      expect(pairStatusLabel('error', error: 'too_large'), 'Too large');
      expect(
        pairStatusLabel('error', error: 'too_large', storage: ''),
        'Too large',
      );
    });

    test('other refusals keep their own label and details line', () {
      expect(
        pairStatusLabel('error', error: 'quota_exceeded', storage: 'Drive'),
        'Storage refused this file',
      );
      expect(pairErrorDetail('error', 'quota_exceeded'), 'Storage is full');
    });

    test('other statuses ignore the storage name', () {
      expect(
        pairStatusLabel('conflict', storage: 'Drive'),
        'Conflict · Review',
      );
      expect(pairStatusLabel('synced'), 'Synced');
    });
  });
}

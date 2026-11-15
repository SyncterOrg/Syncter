import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';

void main() {
  group('sharingErrorMessage', () {
    test('keeps the signed-out instruction', () {
      expect(
        sharingErrorMessage(const SharingException('Sign in before sharing.')),
        'Sign in before sharing.',
      );
    });

    test('keeps an expired-link message', () {
      expect(
        sharingErrorMessage(
          const SharingException('Share is no longer available'),
        ),
        'Share is no longer available',
      );
    });

    test('maps an unknown server failure to the fallback', () {
      expect(
        sharingErrorMessage(
          const SharingException('unexpected_internal_code'),
          fallback: 'The file could not be shared.',
        ),
        'The file could not be shared.',
      );
    });

    test('maps a timeout to the shared network copy', () {
      expect(
        sharingErrorMessage(Exception('request timed out')),
        contains('timed out'),
      );
    });
  });
}

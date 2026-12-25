import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';

void main() {
  group('sharingErrorMessageChecked', () {
    test('Identity missing with a damaged file returns no text', () async {
      var probes = 0;

      final message = await sharingErrorMessageChecked(
        const SharingException('Identity missing'),
        damaged: () async {
          probes += 1;
          return true;
        },
      );

      expect(message, isNull, reason: 'the banner speaks instead');
      expect(probes, 1, reason: 'only this failure re-probes the file');
    });

    test('Identity missing with a readable file keeps the ordinary text', () async {
      final message = await sharingErrorMessageChecked(
        const SharingException('Identity missing'),
        damaged: () async => false,
      );

      expect(
        message,
        'Sharing could not be completed. Check your connection and try again.',
      );
    });

    test('a probe that cannot answer keeps the ordinary text', () async {
      final message = await sharingErrorMessageChecked(
        const SharingException('Identity missing'),
        damaged: () async => throw StateError('probe refused'),
      );

      expect(
        message,
        'Sharing could not be completed. Check your connection and try again.',
      );
    });

    test('another sharing error keeps its text and never probes', () async {
      var probes = 0;

      final message = await sharingErrorMessageChecked(
        const SharingException('Share not found'),
        damaged: () async {
          probes += 1;
          return true;
        },
      );

      expect(message, 'Share not found');
      expect(probes, 0);
    });

    test('a non-sharing error keeps its text and never probes', () async {
      var probes = 0;

      final message = await sharingErrorMessageChecked(
        Exception('nope'),
        damaged: () async {
          probes += 1;
          return true;
        },
        fallback: 'The file could not be shared. Check the connection and try again.',
      );

      expect(message, 'The file could not be shared. Check the connection and try again.');
      expect(probes, 0);
    });
  });

  test('the limit of shares with one person keeps the text of the server', () {
    const text = 'You have too many active shares with this person. '
        'Revoke one you no longer need, then try again.';
    expect(sharingErrorMessage(const SharingException(text)), text);
  });
}

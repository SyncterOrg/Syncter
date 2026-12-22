import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/settings/presentation/tone_form_widgets.dart';

void main() {
  test('known connection errors keep the specific message', () {
    final copy = connectErrorCopy(
      const FfiException('request timed out', code: 'TIMEOUT'),
      providerLabel: 'Google Drive',
    );
    expect(copy.title, "Couldn't connect to Google Drive");
    expect(copy.body, contains('timed out'));
    expect(copy.body, isNot(contains('request timed out')));
  });

  test('unknown connection errors use the generic design copy', () {
    final copy = connectErrorCopy(
      Exception('raw-boom token=super-secret'),
      providerLabel: 'Google Drive',
    );
    expect(copy.title, 'Something went wrong');
    expect(copy.body, 'An error occurred');
    expect(copy.body, isNot(contains('raw-boom')));
    expect(copy.body, isNot(contains('super-secret')));
  });
}

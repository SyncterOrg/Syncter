import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/restore/domain/incomplete_restore.dart';

void main() {
  test('a complete restore, also from an older engine, is not incomplete', () {
    expect(IncompleteRestore.from(const {}), isNull);
    expect(IncompleteRestore.from(const {'files_written': 4}), isNull);
    expect(
      IncompleteRestore.from(const {
        'status': 'restored',
        'failed_count': 0,
        'failed_files': <Object>[],
      }),
      isNull,
    );
  });

  test('names what is missing', () {
    final one = IncompleteRestore.from(const {
      'status': 'incomplete',
      'failed_count': 1,
      'failed_files': [
        {'path': '/Users/ada/a.txt', 'reason': 'permission denied'},
      ],
    })!;
    expect(one.title, '1 file could not be restored');
    expect(one.names, 'a.txt');

    final many = IncompleteRestore.from({
      'status': 'incomplete',
      'failed_count': 1200,
      'failed_files': [
        for (var i = 0; i < 200; i++)
          {'path': '/data/f$i.bin', 'reason': 'damaged'},
      ],
    })!;
    expect(many.title, '1200 files could not be restored');
    expect(many.names, 'f0.bin, f1.bin, f2.bin and 1197 more');
  });
}

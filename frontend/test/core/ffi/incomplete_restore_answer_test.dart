import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/restore/domain/incomplete_restore.dart';

void main() {
  tearDown(() => FFIBridge.debugSyncCallOverride = null);

  Future<Map<String, dynamic>> restore(Map<String, dynamic> answer) async {
    FFIBridge.debugSyncCallOverride = (name, input) =>
        name == 'RcloneRestoreAdvancedByBackup'
        ? answer
        : {'success': true, 'data': <String, dynamic>{}};
    final repository = FFIRepository();
    await repository.connect('', '/backups/first');
    return repository.restore('version', '/restored', 'backup');
  }

  test('a restore with missing files is not a failed restore', () async {
    final result = await restore({
      'success': true,
      'exit_code': 3,
      'code': 'INCOMPLETE_RESTORE',
      'error': '1 file could not be restored',
      'data': {
        'status': 'incomplete',
        'failed_count': 1,
        'failed_files': [
          {'path': '/a/b.bin', 'reason': 'damaged'},
        ],
      },
    });

    expect(IncompleteRestore.from(result)?.names, 'b.bin');
  });

  test('a restore that stopped is still an error', () async {
    await expectLater(
      restore({
        'success': false,
        'exit_code': 3,
        'code': 'INCOMPLETE_RESTORE',
        'error': 'stopped',
      }),
      throwsA(isA<FfiException>()),
    );
  });
}

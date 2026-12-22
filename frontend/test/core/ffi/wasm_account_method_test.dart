import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/wasm_account_method.dart';

void main() {
  test('web method names drop the capital on the first letter', () {
    expect(wasmAccountMethod('AccountStatus'), 'accountStatus');
    expect(wasmAccountMethod('AccountWorkspaceHandOver'), 'accountWorkspaceHandOver');
    expect(wasmAccountMethod('AccountDeleteProgress'), 'accountDeleteProgress');
  });

  test('account calls have a five minute limit', () {
    expect(wasmAccountTimeout('AccountSignIn'), const Duration(minutes: 5));
  });

  test('work that grows with a backup has no limit', () {
    for (final method in ['backup', 'prune', 'restoreSnapshotToDirectory']) {
      expect(wasmCallTimeout(method), isNull, reason: method);
    }
    expect(wasmCallTimeout('listSnapshots'), const Duration(seconds: 45));
  });

  test('AccountDelete has no limit', () {
    expect(wasmAccountTimeout('AccountDelete'), isNull);
  });
}

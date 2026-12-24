import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/wasm_account_method.dart';

void main() {
  test('web method names drop the capital on the first letter', () {
    expect(wasmAccountMethod('AccountStatus'), 'accountStatus');
    expect(
      wasmAccountMethod('AccountWorkspaceHandOver'),
      'accountWorkspaceHandOver',
    );
    expect(wasmAccountMethod('AccountDeleteProgress'), 'accountDeleteProgress');
  });

  test('account calls have a five minute limit', () {
    expect(wasmAccountTimeout('AccountSignIn'), const Duration(minutes: 5));
  });

  test('only connecting has a limit', () {
    expect(wasmCallTimeout('connect'), const Duration(seconds: 45));
    for (final method in [
      'backup',
      'listSnapshots',
      'listDir',
      'getSnapshot',
    ]) {
      expect(wasmCallTimeout(method), isNull, reason: method);
    }
  });

  test('AccountDelete has no limit', () {
    expect(wasmAccountTimeout('AccountDelete'), isNull);
  });
}

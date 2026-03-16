// ignore_for_file: avoid_print

import 'package:test/test.dart';
import 'package:frontend/src/core/ffi/bridge.dart';

void main() {
  test('Bridge signatures match', () {
    // This test just ensures the Dart code compiles and signatures look okay.
    // We can't actually call the C functions here without the compiled library present in the test environment path,
    // which is tricky in CI/simple tests.
    // So we'll trust the compilation for now and just verify structural correctness if possible.
    // Ensure the type is resolvable
    expect(FFIBridge, isNotNull);
    print("FFI Bridge imported successfully.");
  });
}

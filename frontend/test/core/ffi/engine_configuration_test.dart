import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';

void main() {
  test('the engine hears what this device calls itself', () {
    Map<String, Object> request(String? name) => FFIBridge.engineConfiguration(
      cacheRoot: '/cache',
      tempRoot: '/tmp',
      deviceName: name,
    );

    expect(request('Pixel 8')['device_name'], 'Pixel 8');
    // Without a name the field is absent, not empty: the engine keeps its own.
    expect(request(null).containsKey('device_name'), isFalse);
  });
}

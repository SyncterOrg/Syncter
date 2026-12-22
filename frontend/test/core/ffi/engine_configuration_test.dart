import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';

void main() {
  Map<String, Object> request(String? name) => FFIBridge.engineConfiguration(
    dataRoot: '/data',
    cacheRoot: '/cache',
    tempRoot: '/tmp',
    deviceName: name,
  );

  // Without it the engine guesses a desktop folder, which a phone cannot write.
  test('the engine hears where the app keeps its data', () {
    expect(request(null)['data_dir'], '/data');
  });

  test('only a phone has a folder for its own backup', () {
    expect(request(null).containsKey('phone_copy_dir'), isFalse);
    expect(
      FFIBridge.engineConfiguration(
        dataRoot: '/data',
        cacheRoot: '/cache',
        tempRoot: '/tmp',
        deviceName: null,
        phoneCopyDir: '/data/phone_copy',
      )['phone_copy_dir'],
      '/data/phone_copy',
    );
  });

  test('the engine hears what this device calls itself', () {
    expect(request('Pixel 8')['device_name'], 'Pixel 8');
    // Without a name the field is absent, not empty: the engine keeps its own.
    expect(request(null).containsKey('device_name'), isFalse);
  });
}

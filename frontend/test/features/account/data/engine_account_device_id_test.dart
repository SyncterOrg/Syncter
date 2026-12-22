import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';

/// Keeps the web device id in memory for the test.
class _MemoryDeviceIds implements WebDeviceIdStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String deviceId) async {
    value = deviceId;
  }
}

void main() {
  test('stores the newest id and sends it at the next sign-in', () async {
    final sent = <Map<String, dynamic>>[];
    final replies = ['dev-1', 'dev-2'];
    final ids = _MemoryDeviceIds();
    final account = EngineAccount(
      serverUrl: () async => 'https://sync.test',
      platform: 'web',
      webDeviceIds: ids,
      call: (export, input) async {
        expect(export, 'AccountSignIn');
        sent.add(input);
        return {
          'success': true,
          'exit_code': 0,
          'data': {
            'status': 'ok',
            'bundleOpen': true,
            'deviceId': replies[sent.length - 1],
          },
        };
      },
    );

    await account.signIn(
      email: 'user@example.com',
      password: 'correct horse battery',
      deviceName: 'Browser',
    );
    expect(sent[0].containsKey('deviceId'), isFalse);
    expect(ids.value, 'dev-1');

    await account.signIn(
      email: 'user@example.com',
      password: 'correct horse battery',
      deviceName: 'Browser',
    );
    expect(sent[1]['deviceId'], 'dev-1');
    expect(ids.value, 'dev-2');
  });

  test('a device without a store never sends a device id', () async {
    final sent = <Map<String, dynamic>>[];
    final account = EngineAccount(
      serverUrl: () async => 'https://sync.test',
      platform: 'macos',
      call: (export, input) async {
        sent.add(input);
        return {
          'success': true,
          'exit_code': 0,
          'data': {'status': 'ok', 'deviceId': 'dev-9'},
        };
      },
    );

    await account.signIn(
      email: 'user@example.com',
      password: 'correct horse battery',
      deviceName: 'Mac',
    );

    expect(sent.single.containsKey('deviceId'), isFalse);
  });
}

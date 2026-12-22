import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/features/dashboard/application/other_device_backups.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    FFIBridge.debugSyncCallOverride = (function, inputJson) {
      if (function != 'KeyStoreBackupsList') {
        return const {'success': true, 'data': {}};
      }
      return {
        'success': true,
        'data': {
          'backups': [
            {
              'id': 'mine',
              'name': 'Mine',
              'ownerDeviceName': 'This Mac',
              'storageType': 'local',
              'thisDevice': true,
              'lastStatus': {'result': 'ok'},
            },
            {
              'id': 'theirs',
              'name': 'Phone photos',
              'ownerDeviceName': 'Pixel 9',
              'storageType': 'drive',
              'storageName': 'Drive',
              'thisDevice': false,
              'lastStatus': {'result': 'warnings'},
            },
          ],
        },
      };
    };
    container = ProviderContainer();
  });

  tearDown(() {
    container.dispose();
    FFIBridge.debugSyncCallOverride = null;
  });

  test('only other devices backups are listed', () async {
    final backups = await container.read(otherDeviceBackupsProvider.future);

    expect(backups.map((b) => b.id), ['theirs']);
    expect(backups.single.ownerDeviceName, 'Pixel 9');
    expect(backups.single.lastResult, 'warnings');
  });

  test(
    'an other device backup opens with the remote and path the engine returns',
    () async {
      final backups = await container.read(otherDeviceBackupsProvider.future);
      final config = backups.single.toRepositoryConfig(
        remote: 'conn_theirs',
        path: 'restic-backups',
      );

      expect(config.id, 'theirs');
      expect(config.rcloneConfig, isNull);
      expect(config.remoteName, 'conn_theirs');
      expect(config.path, 'restic-backups');
      expect(jsonEncode(config.toJson()), isNot(contains('token')));
    },
  );
}

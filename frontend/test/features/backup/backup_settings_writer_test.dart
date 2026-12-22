import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/backup/data/backup_settings_writer.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

void main() {
  late List<(String, Map<String, dynamic>)> calls;
  late FFIRepository repository;

  setUp(() {
    calls = [];
    FFIBridge.debugSyncCallOverride = (function, inputJson) {
      calls.add((function, jsonDecode(inputJson) as Map<String, dynamic>));
      return const {'success': true, 'data': {}};
    };
    repository = FFIRepository(_NoSync());
  });

  tearDown(() {
    FFIBridge.debugSyncCallOverride = null;
  });

  test('settings carry the storage reference, never the login', () async {
    await writeBackupSettings(
      repository: repository,
      backupId: 'backup-1',
      name: 'Documents',
      policy: const SyncPolicy(
        syncSources: ['/Users/me/Documents'],
        trigger: SyncTrigger.scheduled,
        cronExpression: '@daily',
      ),
      storedConfig: jsonEncode({
        'type': 'drive',
        'user': 'someone',
        'loginToken': 'login-token-abc',
      }),
      storageName: 'Google Drive',
    );

    expect(calls.single.$1, 'KeyStoreBackupSettingsPut');
    final settings = calls.single.$2['settings'] as Map<String, dynamic>;
    expect(calls.single.$2['backupId'], 'backup-1');
    expect(settings['name'], 'Documents');
    expect(settings['connection'], 'login-token-abc');
    expect(settings['workspaceId'], '');
    expect(settings['sourceFolders'], ['/Users/me/Documents']);
    expect(settings['storageType'], 'drive');
    expect(settings['storageName'], 'Google Drive');
    expect(settings['schedule'], {
      'trigger': 'scheduled',
      'cronExpression': '@daily',
    });
    expect(settings.containsKey('password'), isFalse);
    expect(jsonEncode(settings), isNot(contains('someone')));
  });

  test('a local backup has no connection reference', () async {
    await writeBackupSettings(
      repository: repository,
      backupId: 'local-1',
      name: 'Local',
      policy: const SyncPolicy(),
    );

    final settings = calls.single.$2['settings'] as Map<String, dynamic>;
    expect(settings['connection'], '');
    expect(settings['storageType'], 'local');
  });
}

class _NoSync extends Fake implements SyncClientService {}

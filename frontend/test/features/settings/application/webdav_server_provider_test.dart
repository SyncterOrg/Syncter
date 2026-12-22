import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/settings/application/webdav_server_provider.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/backups/syncter',
);

class _OpenVault extends VaultGateController {
  @override
  VaultGateState build() => VaultGateState.unlocked;
}

void main() {
  tearDown(() => FFIBridge.debugSyncCallOverride = null);

  test('the server opens the backup by its ID, and stops', () async {
    final calls = <String, Map<String, dynamic>>{};
    FFIBridge.debugSyncCallOverride = (name, input) {
      if (name.startsWith('WebDAV')) {
        calls[name] = jsonDecode(input) as Map<String, dynamic>;
      }
      return {
        'success': true,
        'data': name == 'WebDAVStartByBackup'
            ? {'url': 'http://127.0.0.1:58942/', 'token': '7f3a9c'}
            : <String, dynamic>{},
      };
    };
    final container = ProviderContainer(
      overrides: [vaultGateControllerProvider.overrideWith(_OpenVault.new)],
    );
    addTearDown(container.dispose);
    final server = container.read(webDavServerProvider.notifier);

    await server.start(_repository);
    expect(calls, {
      'WebDAVStartByBackup': {
        'backupId': 'repo-1',
        'remote': '',
        'path': '/backups/syncter',
      },
    });
    final session = container.read(webDavServerProvider);
    expect(session?.backupId, 'repo-1');
    expect(session?.url, 'http://127.0.0.1:58942/?token=7f3a9c');

    await server.stop();
    expect(calls.keys, ['WebDAVStartByBackup', 'WebDAVStop']);
    expect(container.read(webDavServerProvider), isNull);

    // The bridge looks these up by name in the engine library.
    final exports = File('../go/cmd/ffi/exports.go').readAsStringSync();
    for (final name in calls.keys) {
      expect(exports, contains('//export $name\n'));
    }
  });
}

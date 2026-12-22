import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

/// Records each synchronous engine call and answers with [reply].
class _Engine {
  final List<(String, Map<String, dynamic>)> calls = [];
  Map<String, dynamic> reply = const {'success': true};

  Map<String, dynamic> call(String function, String inputJson) {
    calls.add((function, jsonDecode(inputJson) as Map<String, dynamic>));
    return reply;
  }
}

void main() {
  late _Engine engine;
  late FFIRepository repository;

  setUp(() {
    engine = _Engine();
    FFIBridge.debugSyncCallOverride = engine.call;
    repository = FFIRepository(_NoSync());
  });

  tearDown(() {
    FFIBridge.debugSyncCallOverride = null;
  });

  test(
    'connect with a password names the backup and sends the password once',
    () async {
      await repository.connectBackupKey(
        backupId: 'repo-1',
        password: 'typed-backup-password',
      );

      expect(engine.calls.single.$1, 'KeyStoreConnectBackup');
      expect(engine.calls.single.$2, {
        'backupId': 'repo-1',
        'password': 'typed-backup-password',
      });
    },
  );

  test(
    'connect with a recovery key names the backup and the storage',
    () async {
      await repository.connectBackupWithRecoveryKey(
        backupId: 'repo-2',
        recoveryKey: 'ABCD-EFGH-JKMN-PQRS-TUVW-XYZ2-3456-7889',
        remote: 'sftp-home',
        path: '/backups/syncter',
      );

      expect(engine.calls.single.$1, 'KeyStoreConnectWithRecoveryKey');
      expect(engine.calls.single.$2, {
        'backupId': 'repo-2',
        'recoveryKey': 'ABCD-EFGH-JKMN-PQRS-TUVW-XYZ2-3456-7889',
        'remote': 'sftp-home',
        'path': '/backups/syncter',
      });
    },
  );

  test('a refused recovery key surfaces the engine code', () async {
    engine.reply = const {
      'success': false,
      'error': 'That recovery key does not match this backup.',
      'code': 'recovery_key_wrong',
    };

    await expectLater(
      repository.connectBackupWithRecoveryKey(
        backupId: 'repo-2',
        recoveryKey: 'WRONG',
        remote: 'sftp-home',
        path: '/backups/syncter',
      ),
      throwsA(
        isA<FfiException>().having((e) => e.code, 'code', 'recovery_key_wrong'),
      ),
    );
  });
}

class _NoSync extends Fake implements SyncClientService {}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the removed server routes and the removed Dart vault from coming
/// back. The folder-sync documents route stays; every other route under
/// `/api/v1/sync` is gone.
void main() {
  final libFiles = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'));

  String textOf(File file) => file.readAsStringSync();

  test('the app calls no removed server route', () {
    const removed = [
      '/api/v1/vault',
      '/api/v1/recovery',
      '/api/v1/repositories',
      '/api/v1/sync',
    ];
    final offenders = <String>[];
    for (final file in libFiles) {
      final text = textOf(file);
      for (final route in removed) {
        for (final match in RegExp(RegExp.escape(route)).allMatches(text)) {
          final rest = text.substring(match.end);
          if (route == '/api/v1/sync' && rest.startsWith('/documents')) {
            continue;
          }
          offenders.add('${file.path}: $route');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('the Dart vault and Cloud Recovery files stay deleted', () {
    const removed = [
      'lib/src/core/vault/vault_service.dart',
      'lib/src/core/vault/vault_crypto.dart',
      'lib/src/core/vault/vault_models.dart',
      'lib/src/core/vault/passkey_vault_service.dart',
      'lib/src/core/vault/background_vault_store.dart',
      'lib/src/features/dashboard/data/mirrored_repository_sync_service.dart',
      'lib/src/features/sync/data/mirrored_repository_sync_service.dart',
      'lib/src/features/account/presentation/vault_create_screen.dart',
      'lib/src/features/account/presentation/vault_unlock_screen.dart',
      'lib/src/features/account/presentation/vault_restore_screen.dart',
      'lib/src/features/account/presentation/vault_security_screen.dart',
      'lib/src/features/account/presentation/vault_recovery_kit_screen.dart',
    ];
    final present = [
      for (final path in removed)
        if (File(path).existsSync()) path,
    ];
    expect(present, isEmpty);
    expect(Directory('lib/src/features/recovery').existsSync(), isFalse);
  });

  test('no removed vault or mirrored-sync symbol is referenced', () {
    const removed = [
      'VaultService',
      'VaultCrypto',
      'BackgroundVaultStore',
      'SchedulerVaultHandoff',
      'MirroredRepositorySyncService',
      'vaultSyncServiceProvider',
      'storeOAuthCredentials',
      'getOAuthCredentials',
      'deleteMirroredRepository',
      'keyFileDamagedProvider',
    ];
    final offenders = <String>[];
    for (final file in libFiles) {
      final text = textOf(file);
      for (final symbol in removed) {
        if (text.contains(symbol)) offenders.add('${file.path}: $symbol');
      }
    }
    expect(offenders, isEmpty);
  });

  test('every FFI export that takes a backup key is an ID twin', () {
    // Exports without a backup key: they take a remote, a path or nothing.
    const keyless = {
      'ResticCopyByBackups',
      'ResticCopyProgress',
      'ResticCopyCancel',
      'ResticRepositoryLayout',
      'ResticUpgradeRepositoryLayoutProgress',
      'RcloneBisync',
      'RcloneCancelBackup',
      'RcloneCheckRemote',
      'RcloneConnect',
      'RcloneDetectIgnoreFiles',
      'RcloneDisconnect',
      'RcloneGetBackupProgress',
      'RcloneGetExtractProgress',
      'RcloneGetSyncProgress',
      'RcloneListSnapshots',
      'RclonePublicShareLink',
      'RcloneRegisterRemoteByLogin',
      'RcloneSync',
      'RcloneUpdateOptimizationSettings',
    };
    final names = RegExp(r"'((?:Restic|Rclone)\w+)'")
        .allMatches(File('lib/src/core/ffi/bridge.dart').readAsStringSync())
        .map((m) => m.group(1)!)
        .toSet();
    final passwordExports = names.where(
      (name) =>
          !name.endsWith('ByBackup') &&
          !name.endsWith('ByBackups') &&
          !name.contains('ForBackup') &&
          !keyless.contains(name),
    );
    expect(passwordExports, isEmpty);
  });
}

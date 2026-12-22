import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../domain/repository_config.dart';

part 'other_device_backups.g.dart';

/// A backup of this account that another device made, as the key store lists
/// it. Other devices can browse and restore it; they never change it.
class OtherDeviceBackup {
  const OtherDeviceBackup({
    required this.id,
    required this.name,
    required this.ownerDeviceName,
    required this.storageType,
    required this.storageName,
    required this.lastResult,
  });

  factory OtherDeviceBackup.fromMap(Map<String, dynamic> row) {
    final status = row['lastStatus'];
    final result = status is Map ? status['result']?.toString() : null;
    return OtherDeviceBackup(
      id: (row['id'] ?? '').toString(),
      name: (row['name'] ?? '').toString(),
      ownerDeviceName: (row['ownerDeviceName'] ?? '').toString(),
      storageType: (row['storageType'] ?? '').toString(),
      storageName: (row['storageName'] ?? '').toString(),
      lastResult: result == null || result.isEmpty ? null : result,
    );
  }

  final String id;
  final String name;
  final String ownerDeviceName;
  final String storageType;
  final String storageName;

  /// `ok`, `warnings`, `cancelled` or `failed`; null when no run was recorded.
  final String? lastResult;

  /// The backup as a row for browsing and restoring it by [id], at the place
  /// the engine returned for it.
  RepositoryConfig toRepositoryConfig({
    required String remote,
    required String path,
  }) {
    return RepositoryConfig(
      id: id,
      name: name,
      path: path,
      type: storageType.isEmpty ? 'rclone' : storageType,
      remoteName: remote,
    );
  }
}

/// Backups of other devices on this account, from the key store.
@riverpod
Future<List<OtherDeviceBackup>> otherDeviceBackups(Ref ref) =>
    _listOtherDeviceBackups(ref.watch(ffiRepositoryProvider));

Future<List<OtherDeviceBackup>> _listOtherDeviceBackups(
  FFIRepository engine,
) async => [
  for (final row in await engine.listBackupSettings())
    if (row['thisDevice'] != true) OtherDeviceBackup.fromMap(row),
];

/// Opens another device's backup by [id], at the place the engine names for it
/// now. Null when the account has no such backup.
Future<RepositoryConfig?> openOtherDeviceBackup(
  FFIRepository engine,
  String id,
) async {
  final backup = (await _listOtherDeviceBackups(engine))
      .where((b) => b.id == id)
      .firstOrNull;
  if (backup == null) return null;
  final target = await engine.openBackup(id);
  return backup.toRepositoryConfig(remote: target.remote, path: target.path);
}

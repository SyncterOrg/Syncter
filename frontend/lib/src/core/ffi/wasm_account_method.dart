/// The web twin of an engine account export: the same name with a lower-case
/// first letter (`AccountStatus` is `accountStatus`).
String wasmAccountMethod(String export) {
  return '${export[0].toLowerCase()}${export.substring(1)}';
}

/// How long any other web call may run. Work that grows with the size of a
/// backup has no limit (null): the engine goes on after one, so a backup that
/// is still uploading would be reported as failed.
Duration? wasmCallTimeout(String method) =>
    _unlimited.contains(method) ? null : const Duration(seconds: 45);

const _unlimited = {
  'backup',
  'check',
  'diffSnapshots',
  'extractFile',
  'extractFileWithProgress',
  'extractSelection',
  'extractSnapshotArchive',
  'forgetByPolicy',
  'forgetSnapshots',
  'getRepoStats',
  'locationsReadFile',
  'prune',
  'pruneAdvanced',
  'restoreSnapshotToDirectory',
  'rewriteSnapshot',
  'stageBackupUploadSession',
  'upgradeRepositoryLayout',
};

/// How long a web account call may run. `AccountDelete` deletes backups at
/// storage and can take longer than any limit, so it has none (null).
Duration? wasmAccountTimeout(String export) {
  if (export == 'AccountDelete') return null;
  return const Duration(minutes: 5);
}

import '../../../core/ffi/storage_login.dart';
import 'repository_config.dart';

/// The storage a backup lives on: `local`, `google`, `onedrive`, `dropbox`,
/// `cloudflare`, `s3`, `b2`, `sftp`, `smb` or `webdav`.
///
/// Backups made on a connected storage carry the type `rclone`; which storage
/// it is stands in the fields their row shows. Null when nothing tells.
String? storageKindOf(RepositoryConfig repository) {
  final display = storageLoginDisplayOf(repository.rcloneConfig);
  final type = display['type'] ?? repository.type;
  if (type == 's3' && display['provider'] == 'Cloudflare') return 'cloudflare';
  if (type == 'drive') return 'google';
  return _labels.containsKey(type) ? type : null;
}

const _labels = {
  'local': 'This device',
  'google': 'Google Drive',
  'onedrive': 'OneDrive',
  'dropbox': 'Dropbox',
  'cloudflare': 'Cloudflare R2',
  's3': 'S3-compatible storage',
  'b2': 'Backblaze B2',
  'sftp': 'SFTP',
  'smb': 'SMB',
  'webdav': 'WebDAV',
};

/// The name people know the storage by.
String storageKindLabel(RepositoryConfig repository) =>
    _labels[storageKindOf(repository)] ??
    (repository.remoteName.isEmpty ? 'Backup' : 'Cloud storage');

/// The provider mark to draw, for the storages that have one.
String? storageKindBrand(RepositoryConfig repository) =>
    switch (storageKindOf(repository)) {
      'google' => 'google-drive',
      'onedrive' => 'onedrive',
      'dropbox' => 'dropbox',
      'cloudflare' => 'cloudflare',
      'b2' => 'backblaze',
      's3' => 'amazon-s3',
      _ => null,
    };

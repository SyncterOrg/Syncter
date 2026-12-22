import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/storage_kind.dart';

RepositoryConfig _backup(String type, [String? config]) => RepositoryConfig(
  id: 'backup',
  name: 'Photos',
  path: 'photos',
  type: type,
  remoteName: type == 'local' ? '' : 'remote',
  rcloneConfig: config,
);

void main() {
  test('a backup on a connected storage is named after that storage', () {
    String label(String config) => storageKindLabel(_backup('rclone', config));

    expect(label('{"type":"drive","loginToken":"t"}'), 'Google Drive');
    expect(label('{"type":"dropbox"}'), 'Dropbox');
    expect(label('{"type":"s3","provider":"Cloudflare"}'), 'Cloudflare R2');
    expect(label('{"type":"s3","provider":"AWS"}'), 'S3-compatible storage');
    expect(label('{"type":"sftp"}'), 'SFTP');
    expect(
      storageKindBrand(_backup('rclone', '{"type":"drive"}')),
      'google-drive',
    );
  });

  test('older rows and rows that say nothing still have a name', () {
    expect(storageKindLabel(_backup('local')), 'This device');
    expect(storageKindLabel(_backup('google')), 'Google Drive');
    expect(storageKindLabel(_backup('rclone')), 'Cloud storage');
    expect(storageKindBrand(_backup('rclone')), isNull);
  });
}

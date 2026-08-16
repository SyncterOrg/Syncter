import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/connections/domain/static_connection_config.dart';

void main() {
  group('StaticConnectionConfig', () {
    test('builds a MinIO-compatible S3 remote', () {
      const input = StaticConnectionConfig(
        provider: 's3',
        s3Provider: 'Minio',
        url: 'http://10.0.2.2:19000/',
        region: 'us-east-1',
        accessKey: 'minioadmin',
        secretKey: 'minio-secret',
      );

      expect(input.toRcloneConfig(), {
        'type': 's3',
        'provider': 'Minio',
        'access_key_id': 'minioadmin',
        'secret_access_key': 'minio-secret',
        'endpoint': 'http://10.0.2.2:19000',
        'region': 'us-east-1',
        'force_path_style': 'true',
      });
      expect(input.displayName, 'S3 — 10.0.2.2');
    });

    test('builds password-authenticated SFTP and SMB remotes', () {
      const sftp = StaticConnectionConfig(
        provider: 'sftp',
        host: '10.0.2.2',
        port: '12222',
        username: 'backup-user',
        password: 'backup123',
      );
      const smb = StaticConnectionConfig(
        provider: 'smb',
        host: '10.0.2.2',
        port: '1445',
        username: 'backup-user',
        password: 'backup123',
        domain: 'WORKGROUP',
      );

      expect(sftp.toRcloneConfig(), containsPair('shell_type', 'none'));
      expect(sftp.toRcloneConfig(), containsPair('pass', 'backup123'));
      expect(smb.toRcloneConfig(), containsPair('domain', 'WORKGROUP'));
      expect(smb.toRcloneConfig(), containsPair('port', '1445'));
    });

    test('supports key-authenticated SFTP', () {
      const input = StaticConnectionConfig(
        provider: 'sftp',
        host: 'sftp.example.test',
        username: 'backup-user',
        sftpKeyFile: '/tmp/id_ed25519',
        sftpKeyPassphrase: 'key-passphrase',
      );

      final config = input.toRcloneConfig();
      expect(config, containsPair('key_file', '/tmp/id_ed25519'));
      expect(config, containsPair('key_file_pass', 'key-passphrase'));
      expect(config, isNot(contains('pass')));
    });

    test('normalizes a WebDAV endpoint and optional basic auth', () {
      const input = StaticConnectionConfig(
        provider: 'webdav',
        url: 'http://10.0.2.2:18080',
        webdavVendor: 'rclone',
        username: 'webdav-user',
        password: 'webdav123',
      );

      expect(input.toRcloneConfig(), {
        'type': 'webdav',
        'url': 'http://10.0.2.2:18080/',
        'vendor': 'rclone',
        'user': 'webdav-user',
        'pass': 'webdav123',
      });
    });

    test('rejects invalid or incomplete connection details', () {
      expect(
        () => const StaticConnectionConfig(
          provider: 'sftp',
          host: 'example.test',
          username: 'backup-user',
        ).toRcloneConfig(),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => const StaticConnectionConfig(
          provider: 'smb',
          host: 'example.test',
          port: '70000',
          username: 'backup-user',
          password: 'secret',
        ).toRcloneConfig(),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => const StaticConnectionConfig(
          provider: 'webdav',
          url: 'not a URL',
        ).toRcloneConfig(),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

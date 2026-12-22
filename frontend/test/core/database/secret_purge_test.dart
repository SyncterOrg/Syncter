import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';

const _secret = 'SECRET-VALUE-do-not-store';

void main() {
  test('opening the database removes stored storage secrets', () async {
    final db = AppDatabase.test(NativeDatabase.memory());
    addTearDown(db.close);

    await db.customSelect('SELECT 1').get();
    await db.customStatement(
      'INSERT INTO connections (id, provider, display_name, rclone_config, '
      'refresh_token, created_at, updated_at) VALUES '
      "('c1', 'drive', 'Drive', '{\"type\":\"drive\",\"token\":\"$_secret\",\"user\":\"me\"}', "
      "'$_secret', 0, 0)",
    );
    await db.customStatement(
      'INSERT INTO repositories (id, name, path, password, rclone_config) VALUES '
      "('r1', 'Backup', '/b', 'typed', '{\"type\":\"s3\",\"secret_access_key\":\"$_secret\"}')",
    );

    await db.purgeStoredStorageSecrets();

    final connection = await db
        .customSelect('SELECT rclone_config, refresh_token FROM connections')
        .getSingle();
    expect(
      connection.read<String>('rclone_config'),
      '{"type":"drive","user":"me"}',
    );
    expect(connection.read<String?>('refresh_token'), isNull);

    final repository = await db
        .customSelect('SELECT rclone_config, password FROM repositories')
        .getSingle();
    expect(repository.read<String>('rclone_config'), '{"type":"s3"}');
    expect(repository.read<String>('password'), '');
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/observers/riverpod_observer.dart';

void main() {
  test('provider logs mask passwords, keys and tokens', () {
    const logged =
        'RepositoryConfig(id: 1, name: A, path: /a, password: hunter2, '
        'rcloneConfig: {"type":"s3","access_key_id":"AKIA","secret_access_key":"s3cr3t","token":"zzTOKzz"}, '
        'type: s3)';
    final redacted = SyncterRiverpodObserver.redactSecrets(logged);
    for (final secret in ['hunter2', 'AKIA', 's3cr3t', 'zzTOKzz']) {
      expect(redacted, isNot(contains(secret)), reason: secret);
    }
    expect(redacted, contains('name: A'));
    expect(redacted, contains('path: /a'));
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/storage_login.dart';

const _secret = 'SECRET-VALUE-do-not-store';
const _token = 'login-token-abc';

/// A fake engine: records each synchronous call and answers from [replies].
class _Engine {
  final List<(String, Map<String, dynamic>)> calls = [];
  final Map<String, Map<String, dynamic>> replies = {};

  Map<String, dynamic> call(String function, String inputJson) {
    calls.add((function, jsonDecode(inputJson) as Map<String, dynamic>));
    return replies[function] ?? const {'success': true, 'data': {}};
  }

  List<String> get functions => [for (final c in calls) c.$1];
}

void main() {
  late _Engine engine;
  late FFIRepository repository;

  setUp(() {
    engine = _Engine();
    FFIBridge.debugSyncCallOverride = engine.call;
    repository = FFIRepository();
    engine.replies['KeyStoreRegisterLogin'] = {
      'success': true,
      'data': {'token': _token},
    };
    engine.replies['KeyStoreLoginDisplay'] = {
      'success': true,
      'data': {
        'login': {'type': 'drive', 'user': 'someone'},
      },
    };
  });

  tearDown(() {
    FFIBridge.debugSyncCallOverride = null;
  });

  test('connection setup sends the login once and keeps no secret', () async {
    final stored = await repository.registerRemote('conn-1', {
      'type': 'drive',
      'token': _secret,
      'user': 'someone',
    });

    expect(engine.functions, ['KeyStoreRegisterLogin', 'KeyStoreLoginDisplay']);
    expect(engine.calls.first.$2['config'], {
      'type': 'drive',
      'token': _secret,
      'user': 'someone',
    });
    expect(engine.calls.first.$2, isNot(contains('reconnect')));
    expect(storageLoginTokenOf(stored), _token);
    expect(stored, isNot(contains(_secret)));
    expect(storageLoginDisplayOf(stored), {'type': 'drive', 'user': 'someone'});
  });

  test('signing in again says that the login may be replaced', () async {
    await repository.registerRemote('conn-1', {
      'type': 'drive',
    }, reconnect: true);

    expect(engine.calls.first.$2['reconnect'], isTrue);
  });

  test(
    'a connection re-registers from its login with no secret sent',
    () async {
      await repository.registerRemoteFromLogin('conn-1');

      expect(engine.calls.single.$1, 'RcloneRegisterRemoteByLogin');
      expect(engine.calls.single.$2, {'remoteName': 'conn-1'});
    },
  );

  test('an edit sends only the changed fields', () async {
    await repository.updateLogin(_token, {'user': 'new-user'});

    expect(engine.calls.single.$1, 'KeyStoreLoginUpdate');
    expect(engine.calls.single.$2, {
      'token': _token,
      'config': {'user': 'new-user'},
    });
  });

  test('a login missing from the stored row is reported as sign in again', () {
    expect(storageLoginTokenOf('{"type":"drive"}'), isNull);
    expect(storageLoginTokenOf(null), isNull);
    expect(storageLoginTokenOf('not json'), isNull);
  });

  test('purged rows keep the display fields and the token only', () {
    final purged = purgedStoredLoginConfig(
      jsonEncode({
        'type': 'sftp',
        'host': 'files.example.test',
        'pass': _secret,
        'key_pem': _secret,
        'loginToken': _token,
      }),
    );

    expect(purged, isNot(contains(_secret)));
    expect(jsonDecode(purged), {
      'type': 'sftp',
      'host': 'files.example.test',
      'loginToken': _token,
    });
  });

  test('a backup delete without forgetKey keeps its access key', () async {
    await repository.deleteBackupSettings('backup-1', forgetKey: false);

    expect(engine.calls.single.$1, 'KeyStoreBackupSettingsDelete');
    expect(engine.calls.single.$2, {
      'backupId': 'backup-1',
      'forgetKey': false,
    });
  });

  test('a backup delete with forgetKey also forgets its access key', () async {
    await repository.deleteBackupSettings('backup-1', forgetKey: true);

    expect(engine.calls.single.$2, {'backupId': 'backup-1', 'forgetKey': true});
  });
}

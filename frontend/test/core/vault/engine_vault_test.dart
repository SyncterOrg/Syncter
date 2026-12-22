import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/core/vault/engine_vault.dart';

const _accountPassword = 'account-password-for-test-only';
const _recoveryKey = 'ABCD-EFGH-JKMN-PQRS-TUVW-XYZ2-3456-7889';

/// Records every engine export the app calls, with its input, and answers
/// from [handlers]. Stands in for the engine's vault exports.
class _FakeEngine {
  final List<(String, Map<String, dynamic>)> calls = [];
  final Map<String, Map<String, dynamic>> handlers = {};

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    return handlers[export] ?? const {'success': true, 'data': {}};
  }

  Map<String, dynamic> get lastInput => calls.last.$2;
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

void main() {
  late _FakeEngine engine;
  late _MemorySecureStorage storage;

  setUp(() {
    engine = _FakeEngine();
    storage = _MemorySecureStorage();
  });

  EngineVault vault({required bool deviceKey}) =>
      EngineVault(storage: storage, deviceKey: deviceKey, call: engine.call);

  test('desktop creates the vault without sending any key', () async {
    engine.handlers['VaultCreateLocal'] = const {
      'success': true,
      'data': {'recoveryKey': _recoveryKey},
    };

    final key = await vault(deviceKey: true).createVault();

    expect(key, _recoveryKey);
    expect(engine.calls.single.$1, 'VaultCreateLocal');
    expect(engine.lastInput, isEmpty);
    expect(storage.values, isEmpty);
  });

  test('a phone stores its new vault key before the engine gets it', () async {
    engine.handlers['VaultCreateLocal'] = const {
      'success': true,
      'data': {'recoveryKey': _recoveryKey},
    };

    await vault(deviceKey: false).createVault();

    final sent = engine.lastInput['vaultKeyB64'] as String;
    expect(sent, isNotEmpty);
    expect(storage.values['syncter_vault_key'], sent);
  });

  test('desktop opens a passwordless vault with the device key only', () async {
    await vault(deviceKey: true).open();

    expect(engine.calls.single.$1, 'VaultOpenWithDeviceKey');
    expect(engine.lastInput, isEmpty);
  });

  test('a phone opens with the key in its secure storage', () async {
    storage.values['syncter_vault_key'] = 'stored-key';

    await vault(deviceKey: false).open();

    expect(engine.calls.single.$1, 'AccountOpenVault');
    expect(engine.lastInput, {'vaultKeyB64': 'stored-key'});
  });

  test('a phone without its stored key does not call the engine', () async {
    await expectLater(
      vault(deviceKey: false).open(),
      throwsA(
        isA<FfiException>().having((e) => e.code, 'code', 'DEVICE_KEY_MISSING'),
      ),
    );
    expect(engine.calls, isEmpty);
  });

  test('reopening sends only the recovery key on desktop', () async {
    await vault(deviceKey: true).reopenWithRecoveryKey(_recoveryKey);

    expect(engine.calls.single.$1, 'VaultReopenWithRecoveryKey');
    expect(engine.lastInput, {'recoveryKey': _recoveryKey});
  });

  test('reopening on a phone stores a new key for this device', () async {
    await vault(deviceKey: false).reopenWithRecoveryKey(_recoveryKey);

    final sent = engine.lastInput['newVaultKeyB64'] as String;
    expect(engine.lastInput['recoveryKey'], _recoveryKey);
    expect(storage.values['syncter_vault_key'], sent);
  });

  test('an old password vault converts once with the password', () async {
    engine.handlers['VaultConvertPasswordVault'] = const {
      'success': true,
      'data': {'recoveryKey': _recoveryKey},
    };

    final key = await vault(deviceKey: true)
        .convertPasswordVault(_accountPassword);

    expect(key, _recoveryKey);
    expect(engine.calls.single.$1, 'VaultConvertPasswordVault');
    expect(engine.lastInput, {'accountPassword': _accountPassword});
  });

  test('renewing returns the new recovery key', () async {
    engine.handlers['VaultRenewRecoveryKey'] = const {
      'success': true,
      'data': {'recoveryKey': _recoveryKey},
    };

    expect(await vault(deviceKey: true).renewRecoveryKey(), _recoveryKey);
    expect(engine.calls.single.$1, 'VaultRenewRecoveryKey');
  });

  test('a wrong recovery key keeps the engine code', () async {
    engine.handlers['VaultReopenWithRecoveryKey'] = const {
      'success': false,
      'error': 'That recovery key does not match this vault.',
      'code': 'recovery_key_wrong',
    };

    await expectLater(
      vault(deviceKey: true).reopenWithRecoveryKey('wrong'),
      throwsA(
        isA<FfiException>().having((e) => e.code, 'code', 'recovery_key_wrong'),
      ),
    );
  });

  test('only the conversion ever sends the account password', () async {
    engine.handlers['VaultCreateLocal'] = const {
      'success': true,
      'data': {'recoveryKey': _recoveryKey},
    };
    engine.handlers['VaultConvertPasswordVault'] = const {
      'success': true,
      'data': {'recoveryKey': _recoveryKey},
    };
    final client = vault(deviceKey: false);

    await client.createVault();
    await client.reopenWithRecoveryKey(_recoveryKey);
    await client.convertPasswordVault(_accountPassword);

    final carrying = [
      for (final (export, input) in engine.calls)
        if (input.values.contains(_accountPassword)) export,
    ];
    expect(carrying, ['VaultConvertPasswordVault']);
  });
}

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/core/vault/engine_vault.dart';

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
  final List<String> writes = [];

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
    writes.add('$key=$value');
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

  test('desktop opens the vault with the device key only', () async {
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

  group('a refused new key on a phone', () {
    const refused = {
      'success': false,
      'error': 'That recovery key does not match this vault.',
      'code': 'recovery_key_wrong',
    };

    test('a wrong recovery key keeps the key that opens the vault', () async {
      storage.values['syncter_vault_key'] = 'key-in-use';
      engine.handlers['VaultReopenWithRecoveryKey'] = refused;

      await expectLater(
        vault(deviceKey: false).reopenWithRecoveryKey('wrong'),
        throwsA(isA<FfiException>()),
      );

      expect(storage.values['syncter_vault_key'], 'key-in-use');
    });

    test('creating over an existing vault keeps its key', () async {
      storage.values['syncter_vault_key'] = 'key-in-use';
      engine.handlers['VaultCreateLocal'] = refused;

      await expectLater(
        vault(deviceKey: false).createVault(),
        throwsA(isA<FfiException>()),
      );

      expect(storage.values['syncter_vault_key'], 'key-in-use');
    });

    test('the right key after a wrong one takes the main place', () async {
      storage.values['syncter_vault_key'] = 'key-in-use';
      engine.handlers['VaultReopenWithRecoveryKey'] = refused;
      await expectLater(
        vault(deviceKey: false).reopenWithRecoveryKey('wrong'),
        throwsA(isA<FfiException>()),
      );
      final waiting = engine.lastInput['newVaultKeyB64'];

      engine.handlers.remove('VaultReopenWithRecoveryKey');
      await vault(deviceKey: false).reopenWithRecoveryKey(_recoveryKey);

      expect(engine.lastInput['newVaultKeyB64'], waiting);
      expect(storage.values, {'syncter_vault_key': waiting});
    });
  });

  test('a key that waits after a crash opens the vault and is kept', () async {
    storage.values['syncter_vault_key'] = 'old-key';
    storage.values['syncter_vault_key_next'] = 'new-key';
    final vaultWithNewKey = EngineVault(
      storage: storage,
      deviceKey: false,
      call: (export, input) async => input['vaultKeyB64'] == 'new-key'
          ? const {'success': true, 'data': {}}
          : const {'success': false, 'code': 'vault_key_invalid'},
    );

    await vaultWithNewKey.open();

    expect(storage.values, {'syncter_vault_key': 'new-key'});
  });

  test('an iPhone stores its key once more, so a locked one can read it', () async {
    storage.values['syncter_vault_key'] = 'stored-key';
    EngineVault iPhone() => EngineVault(
      storage: storage,
      deviceKey: false,
      iPhone: true,
      call: engine.call,
    );

    await iPhone().open();

    // The change of the level deletes the item for a moment: the key must be in
    // the other place by then.
    expect(storage.writes, [
      'syncter_vault_key_next=stored-key',
      'syncter_vault_key=stored-key',
      'syncter_vault_key_next=null',
      'syncter_vault_key_level=first_unlock',
    ]);

    storage.writes.clear();
    await iPhone().open();
    expect(storage.writes, isEmpty);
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

  group("the copy for a phone's own backup", () {
    test('a phone asks the engine, and a failure stops nothing', () async {
      await vault(deviceKey: false).writePhoneCopy();
      expect(engine.calls.single.$1, 'PhoneCopyWrite');

      engine.handlers['PhoneCopyWrite'] = const {
        'success': false,
        'code': 'PHONE_COPY_FAILED',
        'error': 'no',
      };
      await vault(deviceKey: false).writePhoneCopy();
    });

    test('a computer has none', () async {
      await vault(deviceKey: true).writePhoneCopy();
      expect(engine.calls, isEmpty);
    });
  });

  group('putting a vault aside', () {
    test('a phone keeps the old keys under a dated name', () async {
      storage.values['syncter_vault_key'] = 'old-key';
      storage.values['syncter_vault_key_next'] = 'waiting-key';

      await vault(deviceKey: false).setAside();

      expect(engine.calls.single.$1, 'VaultSetAside');
      expect(storage.values, isNot(contains('syncter_vault_key')));
      expect(storage.values, isNot(contains('syncter_vault_key_next')));
      expect(storage.values.values, containsAll(['old-key', 'waiting-key']));
      expect(storage.values.keys, everyElement(endsWith('.old')));
    });

    test('a refusal leaves the keys where they are', () async {
      storage.values['syncter_vault_key'] = 'old-key';
      engine.handlers['VaultSetAside'] = const {
        'success': false,
        'code': 'INTERNAL',
        'error': 'no',
      };

      await expectLater(
        vault(deviceKey: false).setAside(),
        throwsA(isA<FfiException>()),
      );

      expect(storage.values['syncter_vault_key'], 'old-key');
    });

    test('a computer leaves its key to the engine', () async {
      await vault(deviceKey: true).setAside();

      expect(engine.calls.single.$1, 'VaultSetAside');
      expect(engine.lastInput, isEmpty);
      expect(storage.values, isEmpty);
    });
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/vault/secure_storage.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';

/// Windows has no chmod: the owner-only step is a no-op there so the tests
/// still cover the identity logic. Linux and macOS keep the real chmod 600.
Future<void> _noOwnerStepOnWindows(String path) async {}

/// A keyring that fails the test the moment anything calls it: on Linux the
/// identity must never reach the system keyring.
class _FailsIfCalled extends FlutterSecureStorage {
  int calls = 0;

  Never _called(String method) {
    calls += 1;
    return fail('the keyring must not be called on Linux ($method)');
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _called('read');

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
  }) async => _called('write');

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _called('delete');
}

/// A keyring that answers every call the way a locked Secret Service does.
class _LockedSecureStorage extends FlutterSecureStorage {
  int writeAttempts = 0;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: 'KeyringLocked');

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
    writeAttempts += 1;
    throw PlatformException(code: 'KeyringLocked');
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: 'KeyringLocked');
}

/// A keyring that works: every value lives in memory.
class _WorkingSecureStorage extends FlutterSecureStorage {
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

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

const _privateKey = 'syncter_share_identity_private';
const _publicKey = 'syncter_share_identity_public';
const _identityMissing = 'Identity missing';

/// Gives the test database a real directory: a widget-test binding answers
/// no platform channels, and the private file itself always comes from the
/// `file` seam.
class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

Matcher throwsIdentityMissing() => throwsA(
  isA<SharingException>().having((e) => e.message, 'message', _identityMissing),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase database;
  late PathProviderPlatform previousPathProvider;

  File identityFile() => File('${tempDir.path}/syncter-background-key.json');

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('syncter-sharing-identity');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPathProvider(tempDir.path);
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPathProvider;
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    database = AppDatabase();
    await database.customSelect('SELECT 1').get();
    final stale = identityFile();
    if (await stale.exists()) await stale.delete();
  });

  tearDown(() async {
    await database.close();
  });

  SharingService fileService({FlutterSecureStorage? keyring}) => SharingService(
    SyncClientService(database: database),
    storage: createSecureStorage(
      linux: true,
      keyring: keyring,
      file: () async => identityFile(),
      restrictToOwner: Platform.isWindows ? _noOwnerStepOnWindows : null,
    ),
  );

  SharingService keyringService(FlutterSecureStorage storage) =>
      SharingService(SyncClientService(database: database), storage: storage);

  test('on Linux the identity lives in the file and the keyring is never '
      'called', () async {
    final keyring = _FailsIfCalled();
    final service = fileService(keyring: keyring);

    final public = await service.ensureIdentity();

    expect(public, isNotEmpty);
    expect(keyring.calls, 0, reason: 'no keyring call at all');
    final file = identityFile();
    expect(file.existsSync(), isTrue);
    final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(raw.keys, containsAll([_privateKey, _publicKey]));
    expect(raw[_publicKey], public);

    final contentKey = List<int>.generate(32, (index) => index + 1);
    final wrapped = await service.wrapForRecipient(contentKey, [public]);
    expect(await service.unwrapForRecipient(wrapped), contentKey);
    expect(keyring.calls, 0, reason: 'wrap and unwrap read the file only');
  });

  test(
    'the identity file is owner-only',
    () async {
      await fileService().ensureIdentity();

      // Dart has no octal literals: 0600 is 0x180, 0777 is 0x1FF.
      expect(
        (await identityFile().stat()).mode & 0x1FF,
        0x180,
        reason: 'the identity file must be readable only by the owner',
      );
    },
    skip: Platform.isWindows
        ? 'POSIX mode bits do not exist on Windows'
        : false,
  );

  test(
    'a fresh file makes one identity and later starts read the same one',
    () async {
      final first = await fileService().ensureIdentity();

      // A new service instance over the same file: the next start.
      final second = await fileService().ensureIdentity();

      expect(second, first);
      final raw = jsonDecode(
        await identityFile().readAsString(),
      ) as Map<String, dynamic>;
      expect(raw[_publicKey], first);
      expect(raw[_privateKey], isNotEmpty);
    },
  );

  test('a damaged file is an error, never a missing identity, and is not '
      'replaced', () async {
    await identityFile().writeAsString('not json at all');
    final service = fileService();

    await expectLater(service.ensureIdentity(), throwsIdentityMissing());

    final contentKey = List<int>.filled(32, 1);
    await expectLater(
      service.wrapForRecipient(contentKey, ['recipient-key']),
      throwsIdentityMissing(),
    );
    await expectLater(
      service.unwrapForRecipient('{"sender":""}'),
      throwsIdentityMissing(),
    );

    expect(
      await identityFile().readAsString(),
      'not json at all',
      reason: 'a damaged record must never be overwritten',
    );
    expect(
      File('${identityFile().path}.tmp').existsSync(),
      isFalse,
      reason: 'no write may have been attempted',
    );
  });

  test('a private key without its public key stays one identity', () async {
    final pair = await X25519().newKeyPair();
    final privateBytes = await pair.extractPrivateKeyBytes();
    final expectedPublic = base64Encode((await pair.extractPublicKey()).bytes);
    // The crash the review found: the private key landed, the public key
    // write never ran.
    await identityFile().writeAsString(
      jsonEncode({_privateKey: base64Encode(privateBytes)}),
    );
    final service = fileService();

    final public = await service.ensureIdentity();

    expect(public, expectedPublic, reason: 'no second identity is created');
    final raw =
        jsonDecode(await identityFile().readAsString()) as Map<String, dynamic>;
    expect(raw[_privateKey], base64Encode(privateBytes));
    expect(raw[_publicKey], public);

    final contentKey = List<int>.filled(32, 7);
    final wrapped = await service.wrapForRecipient(contentKey, [public]);
    expect(await service.unwrapForRecipient(wrapped), contentKey);
  });

  test('off Linux a read that fails never generates a new identity', () async {
    final storage = _LockedSecureStorage();
    final service = keyringService(storage);

    await expectLater(service.ensureIdentity(), throwsIdentityMissing());
    expect(storage.writeAttempts, 0, reason: 'nothing may be generated');
    expect(identityFile().existsSync(), isFalse);
  });

  test(
    'off Linux a locked keyring reads as a missing identity when wrapping',
    () async {
      final service = keyringService(_LockedSecureStorage());

      await expectLater(
        service.wrapForRecipient(List<int>.filled(32, 1), ['recipient-key']),
        throwsIdentityMissing(),
      );
      await expectLater(
        service.unwrapForRecipient('{"sender":""}'),
        throwsIdentityMissing(),
      );
      expect(identityFile().existsSync(), isFalse);
    },
  );

  test(
    'off Linux a working keyring keeps the identity and creates no file',
    () async {
      final storage = _WorkingSecureStorage();
      final first = await keyringService(storage).ensureIdentity();

      expect(storage.values[_publicKey], first);
      expect(storage.values[_privateKey], isNotEmpty);
      expect(identityFile().existsSync(), isFalse);

      // A second service over the same keyring reads the same identity.
      final second = await keyringService(storage).ensureIdentity();
      expect(second, first);
    },
  );
}

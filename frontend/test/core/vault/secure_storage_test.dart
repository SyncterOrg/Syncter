import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/file_secure_storage.dart';
import 'package:syncter/src/core/vault/secure_storage.dart';

/// A keyring that fails the test the moment anything calls it: on Linux
/// Syncter must never reach the system keyring.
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
class _LockedStorage extends FlutterSecureStorage {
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
  }) async => throw PlatformException(code: 'KeyringLocked');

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

/// Windows has no chmod: the owner-only step is a no-op there so the tests
/// still cover the file logic. Linux and macOS keep the real chmod 600.
Future<void> _noOwnerStepOnWindows(String path) async {}

void main() {
  const keyA = 'store-key-a';
  const keyB = 'store-key-b';

  late Directory tempDir;
  late File file;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('syncter-secure-storage');
    file = File('${tempDir.path}/${FileSecureStorage.fileName}');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  FileSecureStorage fileStorage({
    Future<void> Function(String path)? restrictToOwner,
  }) => FileSecureStorage(
    file: () async => file,
    restrictToOwner:
        restrictToOwner ?? (Platform.isWindows ? _noOwnerStepOnWindows : null),
  );

  Map<String, dynamic> fileValues() =>
      jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

  group('createSecureStorage', () {
    test('Linux mode answers from the file and never calls the keyring', () async {
      final keyring = _FailsIfCalled();
      final storage = createSecureStorage(
        linux: true,
        keyring: keyring,
        file: () async => file,
        restrictToOwner:
            Platform.isWindows ? _noOwnerStepOnWindows : null,
      );

      expect(storage, isA<FileSecureStorage>());
      await storage.write(key: keyA, value: 'value-a');
      expect(await storage.read(key: keyA), 'value-a');
      await storage.delete(key: keyA);

      expect(keyring.calls, 0, reason: 'no keyring call at all');
    });

    test('off Linux the caller\'s keyring is returned unchanged', () {
      final keyring = _FailsIfCalled();

      final storage = createSecureStorage(linux: false, keyring: keyring);

      expect(identical(storage, keyring), isTrue);
      expect(keyring.calls, 0);
    });

    test('off Linux the default is the plain platform keyring', () {
      final storage = createSecureStorage(linux: false);

      expect(storage, isA<FlutterSecureStorage>());
      expect(storage, isNot(isA<FileSecureStorage>()));
    });
  });

  group('the private file', () {
    test('values round-trip through an owner-only file', () async {
      final storage = fileStorage();

      await storage.write(key: keyA, value: 'value-a');
      await storage.write(key: keyB, value: 'value-b');

      expect(await storage.read(key: keyA), 'value-a');
      expect(await storage.read(key: keyB), 'value-b');
      expect(await storage.read(key: 'unknown-key'), isNull);
      expect(file.existsSync(), isTrue);
      expect(fileValues(), {keyA: 'value-a', keyB: 'value-b'});

      await storage.delete(key: keyA);
      expect(await storage.read(key: keyA), isNull);
      expect(fileValues(), {keyB: 'value-b'});

      await storage.delete(key: keyB);
      expect(file.existsSync(), isFalse, reason: 'an empty record is removed');
    });

    test(
      'the file is owner-only',
      () async {
        await fileStorage().write(key: keyA, value: 'value-a');

        // Dart has no octal literals: 0600 is 0x180, 0777 is 0x1FF.
        expect(
          (await file.stat()).mode & 0x1FF,
          0x180,
          reason: 'the file must be readable only by the owner',
        );
      },
      skip: Platform.isWindows ? 'POSIX mode bits do not exist on Windows' : false,
    );

    test('a missing file reads as no values', () async {
      final storage = fileStorage();

      expect(await storage.read(key: keyA), isNull);
      expect(await storage.readAll(), isEmpty);
      expect(await storage.containsKey(key: keyA), isFalse);
      expect(file.existsSync(), isFalse);
    });

    test('two instances keep both stores\' values', () async {
      final storeA = fileStorage();
      final storeB = fileStorage();

      await storeA.write(key: keyA, value: 'value-a');
      await storeB.write(key: keyB, value: 'value-b');

      expect(await storeA.read(key: keyA), 'value-a');
      expect(await storeB.read(key: keyB), 'value-b');
      expect(fileValues(), {keyA: 'value-a', keyB: 'value-b'});

      // One store's delete takes its own key out and leaves the other's.
      await storeA.delete(key: keyA);
      expect(await storeB.read(key: keyB), 'value-b');
      expect(fileValues(), {keyB: 'value-b'});
    });

    test('concurrent writes by two instances never drop a value', () async {
      final storeA = fileStorage();
      final storeB = fileStorage();

      await Future.wait([
        storeA.write(key: keyA, value: 'value-a'),
        storeB.write(key: keyB, value: 'value-b'),
      ]);

      expect(fileValues(), {keyA: 'value-a', keyB: 'value-b'});
    });

    test('a damaged file is an error, never empty, and is not replaced', () async {
      await file.writeAsString('not json at all');
      final storage = fileStorage();

      await expectLater(
        storage.read(key: keyA),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        storage.write(key: keyA, value: 'value-a'),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        storage.delete(key: keyA),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        storage.readAll(),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        storage.containsKey(key: keyA),
        throwsA(isA<FileSystemException>()),
      );

      expect(await file.readAsString(), 'not json at all');
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    });

    test('deleteAll has no owner and never reaches the keyring', () async {
      final storage = fileStorage();

      await expectLater(
        storage.deleteAll(),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('a refused owner-only restriction fails the write and leaves no temp',
        () async {
      final storage = fileStorage(
        restrictToOwner: (path) async => throw FileSystemException(
          'The background key file could not be made private.',
          path,
        ),
      );

      await expectLater(
        storage.write(key: keyA, value: 'value-a'),
        throwsA(isA<FileSystemException>()),
      );
      expect(file.existsSync(), isFalse, reason: 'no record was committed');
      expect(
        File('${file.path}.tmp').existsSync(),
        isFalse,
        reason: 'a failed write must not leave a half-written temp file',
      );
    });

    test('off Linux a keyring error is rethrown unchanged', () async {
      final storage = createSecureStorage(linux: false, keyring: _LockedStorage());

      await expectLater(
        storage.write(key: keyA, value: 'value-a'),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        storage.read(key: keyA),
        throwsA(isA<PlatformException>()),
      );
      expect(file.existsSync(), isFalse);
    });
  });

  group('every store builds its storage through the factory', () {
    // The folder-sync background dispatcher only runs under WorkManager, so
    // its construction is guarded here instead of by running it: no store
    // may build a FlutterSecureStorage of its own.
    const callSites = [
      'lib/src/core/vault/engine_vault.dart',
      'lib/src/features/sharing/data/sharing_service.dart',
      'lib/src/features/settings/data/backup_defaults_service.dart',
      'lib/src/features/dashboard/data/repository_config_service.dart',
      'lib/src/features/folder_sync/application/folder_sync_background.dart',
    ];

    File sourceOf(String relativePath) {
      final direct = File(relativePath);
      return direct.existsSync() ? direct : File('frontend/$relativePath');
    }

    for (final path in callSites) {
      test('$path uses createSecureStorage only', () {
        final source = sourceOf(path).readAsStringSync();

        expect(
          source,
          contains('createSecureStorage('),
          reason: 'every store takes its storage from the factory',
        );
        expect(
          source,
          isNot(contains('FlutterSecureStorage()')),
          reason: 'no store may build the platform keyring itself',
        );
      });
    }
  });
}

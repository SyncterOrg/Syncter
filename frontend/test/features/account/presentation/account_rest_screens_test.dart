import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/account/presentation/devices_screen.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/change_password_screen.dart';
import 'package:syncter/src/features/account/presentation/delete_account_screen.dart';
import 'package:syncter/src/features/account/presentation/hand_over_screen.dart';
import 'package:syncter/src/features/app_lock/application/app_lock_controller.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_biometrics.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_store.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A fake engine: records each export and answers from [responses]. An export
/// with a `code` answer is a refusal.
class _Engine {
  _Engine([Map<String, Map<String, dynamic>>? responses])
    : responses = responses ?? {};

  final Map<String, Map<String, dynamic>> responses;
  final List<(String, Map<String, dynamic>)> calls = [];

  /// When set, `AccountDelete` waits until this completes, so a test can read
  /// progress while the deletion runs.
  Completer<void>? deleteGate;

  List<String> exports() => [for (final c in calls) c.$1];

  Map<String, dynamic>? input(String export) {
    for (final c in calls.reversed) {
      if (c.$1 == export) return c.$2;
    }
    return null;
  }

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    if (export == 'VaultStatus') {
      return {
        'success': true,
        'data': {'exists': true, 'open': true, 'deviceKeyPresent': true},
      };
    }
    if (export == 'AccountDelete' && deleteGate != null) {
      await deleteGate!.future;
    }
    final answer = responses[export];
    if (answer != null) return answer;
    return {'success': true, 'data': <String, dynamic>{}};
  }
}

Map<String, dynamic> _refuse(String code, {Map<String, dynamic>? data}) => {
  'success': false,
  'code': code,
  'error': 'engine refused',
  if (data != null) 'data': data,
};

Map<String, dynamic> _ok(Map<String, dynamic> data) => {
  'success': true,
  'data': data,
};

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

class _NoBiometrics implements AppLockBiometrics {
  const _NoBiometrics();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> authenticate(String reason) async => false;
}

ProviderContainer _container(
  _Engine engine, {
  RepositoryConfigService? configs,
  _MemorySecureStorage? lockStorage,
}) {
  return ProviderContainer(
    overrides: [
      appLockStoreProvider.overrideWithValue(
        SecureAppLockStore(storage: lockStorage ?? _MemorySecureStorage()),
      ),
      appLockBiometricsProvider.overrideWithValue(const _NoBiometrics()),
      appDatabaseProvider.overrideWithValue(
        AppDatabase.test(NativeDatabase.memory()),
      ),
      repositoryConfigServiceProvider.overrideWith(
        (ref) =>
            configs ?? RepositoryConfigService(ref.watch(appDatabaseProvider)),
      ),
      engineVaultProvider.overrideWith(
        (ref) => EngineVault(
          storage: _MemorySecureStorage(),
          deviceKey: true,
          call: engine.call,
        ),
      ),
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: engine.call,
        ),
      ),
      locationsServiceProvider.overrideWithValue(
        LocationsService((method, payload) async {
          engine.calls.add(('files.$method', const {}));
          return {'success': true, 'data': <String, dynamic>{}};
        }),
      ),
    ],
  );
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget home, {
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: home,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Opens [screen] on top of a plain page, so pops can be checked.
Widget _host(Widget Function() screen) {
  return Builder(
    builder: (context) => Scaffold(
      key: rootToastAnchorKey,
      body: Center(
        child: TextButton(
          key: const ValueKey('host.open'),
          onPressed: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute<Object?>(builder: (_) => screen())),
          child: const Text('Open'),
        ),
      ),
    ),
  );
}

Future<void> _openHost(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('host.open')));
  await tester.pumpAndSettle();
}

void main() {
  group('EngineAccount wrappers', () {
    test('changePassword sends both passwords and no other field', () async {
      final engine = _Engine();
      final account = EngineAccount(
        serverUrl: () async => 'https://server.test',
        platform: 'macos',
        call: engine.call,
      );
      await account.changePassword(
        currentPassword: 'old-password-for-test',
        newPassword: 'new-password-for-test',
      );
      expect(engine.exports(), ['AccountChangePassword']);
      expect(engine.input('AccountChangePassword'), {
        'accountPassword': 'old-password-for-test',
        'newAccountPassword': 'new-password-for-test',
      });
    });

    test('status reads hasPassword, false when absent', () async {
      final withPassword = EngineAccountStatus.fromJson({
        'signedIn': true,
        'hasPassword': true,
      });
      final without = EngineAccountStatus.fromJson({'signedIn': true});
      expect(withPassword.hasPassword, isTrue);
      expect(without.hasPassword, isFalse);
    });

    test('deleteCheck reads owned workspaces and counts', () async {
      final engine = _Engine({
        'AccountDeleteCheck': _ok({
          'ownedWorkspaces': [
            {'id': 'ws-1', 'name': 'Acme Design'},
          ],
          'storages': ['Google Drive', 'Cloudflare R2'],
          'backupsAtStorage': 3,
          'backupsOnOtherDevices': 1,
        }),
      });
      final account = EngineAccount(
        serverUrl: () async => 'https://server.test',
        platform: 'macos',
        call: engine.call,
      );
      final check = await account.deleteCheck();
      expect(check.ownedWorkspaces.single.name, 'Acme Design');
      expect(check.storages, ['Google Drive', 'Cloudflare R2']);
      expect(check.backupsAtStorage, 3);
      expect(check.backupsOnOtherDevices, 1);
    });

    test('deleteAccount sends the choice and returns deletedIds', () async {
      final engine = _Engine({
        'AccountDelete': _ok({
          'deleted': true,
          'deletedIds': ['b1', 'b2'],
        }),
      });
      final account = EngineAccount(
        serverUrl: () async => 'https://server.test',
        platform: 'macos',
        call: engine.call,
      );
      final ids = await account.deleteAccount(deleteBackups: true);
      expect(engine.input('AccountDelete'), {'deleteBackups': true});
      expect(ids, ['b1', 'b2']);
    });

    test('deleteAccount keeps the names when a backup stays', () async {
      final engine = _Engine({
        'AccountDelete': _refuse(
          'BACKUPS_NOT_DELETED',
          data: {
            'names': ['Photos on Drive'],
            'deletedIds': ['b1'],
          },
        ),
      });
      final account = EngineAccount(
        serverUrl: () async => 'https://server.test',
        platform: 'macos',
        call: engine.call,
      );
      await expectLater(
        account.deleteAccount(deleteBackups: true),
        throwsA(
          isA<BackupsNotDeletedException>()
              .having((e) => e.names, 'names', ['Photos on Drive'])
              .having((e) => e.deletedIds, 'deletedIds', ['b1']),
        ),
      );
    });

    test(
      'workspaceMembers and workspaceHandOver use the workspace id',
      () async {
        final engine = _Engine({
          'AccountWorkspaceMembers': _ok({
            'members': [
              {
                'userId': 'u-1',
                'email': 'priya@example.test',
                'roleName': 'Admin',
                'status': 'active',
              },
            ],
          }),
        });
        final account = EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: engine.call,
        );
        final members = await account.workspaceMembers('ws-1');
        expect(members.single.role, 'Admin');
        await account.workspaceHandOver(workspaceId: 'ws-1', userId: 'u-1');
        expect(engine.input('AccountWorkspaceHandOver'), {
          'workspaceId': 'ws-1',
          'userId': 'u-1',
        });
      },
    );
  });

  group('ChangePasswordScreen', () {
    testWidgets('mismatch and short passwords are refused before the engine', (
      tester,
    ) async {
      final engine = _Engine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const ChangePasswordScreen()));
      await _openHost(tester);

      await tester.enterText(
        find.byKey(ChangePasswordKeys.current),
        'old-password-for-test',
      );
      await tester.enterText(find.byKey(ChangePasswordKeys.next), 'short');
      await tester.enterText(find.byKey(ChangePasswordKeys.repeat), 'short');
      await tester.tap(find.byKey(ChangePasswordKeys.save));
      await tester.pump();
      expect(
        find.text('Use at least 12 characters for your password.'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(ChangePasswordKeys.next),
        'new-password-for-test',
      );
      await tester.enterText(
        find.byKey(ChangePasswordKeys.repeat),
        'other-password-here',
      );
      await tester.tap(find.byKey(ChangePasswordKeys.save));
      await tester.pump();
      expect(find.text("The passwords don't match."), findsOneWidget);
      expect(engine.exports(), isNot(contains('AccountChangePassword')));
    });

    testWidgets('a wrong current password shows the engine text', (
      tester,
    ) async {
      final engine = _Engine({
        'AccountChangePassword': _refuse('password_wrong'),
      });
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const ChangePasswordScreen()));
      await _openHost(tester);

      await tester.enterText(
        find.byKey(ChangePasswordKeys.current),
        'wrong-password-here',
      );
      await tester.enterText(
        find.byKey(ChangePasswordKeys.next),
        'new-password-for-test',
      );
      await tester.enterText(
        find.byKey(ChangePasswordKeys.repeat),
        'new-password-for-test',
      );
      await tester.tap(find.byKey(ChangePasswordKeys.save));
      await tester.pumpAndSettle();
      expect(
        find.text("That password doesn't open your account keys."),
        findsOneWidget,
      );
    });

    testWidgets('success sends the change and pops', (tester) async {
      final engine = _Engine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const ChangePasswordScreen()));
      await _openHost(tester);

      await tester.enterText(
        find.byKey(ChangePasswordKeys.current),
        'old-password-for-test',
      );
      await tester.enterText(
        find.byKey(ChangePasswordKeys.next),
        'new-password-for-test',
      );
      await tester.enterText(
        find.byKey(ChangePasswordKeys.repeat),
        'new-password-for-test',
      );
      await tester.tap(find.byKey(ChangePasswordKeys.save));
      await tester.pumpAndSettle();
      expect(engine.exports(), contains('AccountChangePassword'));
      expect(find.byKey(ChangePasswordKeys.save), findsNothing);
    });
  });

  group('DeleteAccountScreen', () {
    Map<String, Map<String, dynamic>> base({
      List<Map<String, dynamic>> owned = const [],
      List<String> storages = const ['Google Drive'],
      int backups = 2,
    }) {
      return {
        'AccountDeleteCheck': _ok({
          'ownedWorkspaces': owned,
          'storages': storages,
          'backupsAtStorage': backups,
          'backupsOnOtherDevices': 0,
        }),
      };
    }

    testWidgets('an owned workspace blocks the row and shows hand over', (
      tester,
    ) async {
      final engine = _Engine(
        base(
          owned: [
            {'id': 'ws-1', 'name': 'Acme Design'},
          ],
        ),
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const DeleteAccountScreen());
      await tester.pumpAndSettle();

      expect(find.text('Hand over ownership first'), findsOneWidget);
      expect(
        find.text(
          'You own Acme Design. Choose a new owner before you delete your account.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(DeleteAccountKeys.row));
      await tester.pumpAndSettle();
      expect(find.text('Delete account?'), findsNothing);
    });

    testWidgets('deleting with backups at storage sends deleteBackups true', (
      tester,
    ) async {
      final engine = _Engine({
        ...base(),
        'AccountDelete': _ok({
          'deleted': true,
          'deletedIds': ['b1', 'b2'],
        }),
      });
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const DeleteAccountScreen()));
      await _openHost(tester);

      await tester.tap(find.byKey(DeleteAccountKeys.row));
      await tester.pumpAndSettle();
      expect(find.text('Delete account?'), findsOneWidget);
      expect(find.text('Google Drive copies.'), findsOneWidget);

      await tester.tap(find.byKey(DeleteAccountKeys.deleteBackups));
      await tester.pump();
      await tester.tap(find.byKey(DeleteAccountKeys.confirm));
      await tester.pumpAndSettle();

      expect(engine.input('AccountDelete'), {'deleteBackups': true});
    });

    testWidgets('a backup that stays keeps the account and names it', (
      tester,
    ) async {
      final engine = _Engine({
        ...base(),
        'AccountDelete': _refuse(
          'BACKUPS_NOT_DELETED',
          data: {
            'names': ['Photos on Drive'],
            'deletedIds': [],
          },
        ),
      });
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const DeleteAccountScreen()));
      await _openHost(tester);

      await tester.tap(find.byKey(DeleteAccountKeys.row));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(DeleteAccountKeys.confirm));
      await tester.pumpAndSettle();

      expect(find.textContaining('Photos on Drive'), findsOneWidget);
      expect(find.byKey(DeleteAccountKeys.row), findsOneWidget);
    });

    for (final (name, answer, text) in [
      ('a success ends the account in the app', _ok({'deleted': true}), null),
      (
        'a backup that stays is told',
        _refuse(
          'BACKUPS_NOT_DELETED',
          data: {
            'names': ['Photos on Drive'],
            'deletedIds': <String>[],
          },
        ),
        'Photos on Drive',
      ),
      (
        'a refusal is told',
        _refuse('keys_not_moved'),
        "Some backups on this device aren't in your account yet.",
      ),
    ]) {
      testWidgets('leaving while it deletes: $name', (tester) async {
        final engine = _Engine({...base(), 'AccountDelete': answer})
          ..deleteGate = Completer<void>();
        final container = _container(
          engine,
          lockStorage: _MemorySecureStorage()
            ..values['syncter.app-lock.mode'] = AppLockMode.pin.name,
        );
        addTearDown(container.dispose);
        // As the gate of the app does.
        container.listen(appLockControllerProvider, (_, _) {});
        await container.read(appLockControllerProvider.notifier).ready;
        await _pump(
          tester,
          container,
          _host(() => const DeleteAccountScreen()),
        );
        await _openHost(tester);
        await tester.tap(find.byKey(DeleteAccountKeys.row));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(DeleteAccountKeys.confirm));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(DeleteAccountScreen), findsNothing);
        final asked = engine.exports().where((e) => e == 'VaultStatus').length;

        engine.deleteGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.takeException(), isNull);
        final deleted = text == null;
        expect(
          find.text('Your account was not deleted'),
          deleted ? findsNothing : findsOneWidget,
        );
        if (!deleted) expect(find.textContaining(text), findsOneWidget);
        // The gate reads the device again, so the app leaves the account.
        expect(
          engine.exports().where((e) => e == 'VaultStatus').length,
          deleted ? greaterThan(asked) : asked,
        );
        expect(
          container.read(appLockControllerProvider).mode,
          deleted ? AppLockMode.off : AppLockMode.pin,
        );
        await tester.pumpAndSettle(const Duration(seconds: 1));
      });
    }
  });

  testWidgets('a device list that did not load can load again', (tester) async {
    final engine = _Engine({
      'AccountListDevices': {'success': false, 'code': 'x', 'error': ''},
    });
    final container = _container(engine);
    addTearDown(container.dispose);
    await _pump(tester, container, const DevicesScreen());
    await tester.pumpAndSettle();
    expect(find.text("Couldn't finish that. Try again."), findsOneWidget);

    engine.responses['AccountListDevices'] = _ok({'devices': <Object>[]});
    await tester.tap(find.text('TRY AGAIN'));
    await tester.pumpAndSettle();
    expect(find.text('TRY AGAIN'), findsNothing);
  });

  group('HandOverScreen', () {
    testWidgets('says when nobody can take over, and loads again', (
      tester,
    ) async {
      final engine = _Engine({
        'AccountWorkspaceMembers': {'success': false, 'code': 'x', 'error': ''},
      });
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const HandOverScreen(workspaces: [(id: 'ws-1', name: 'Acme Design')]),
      );
      await tester.pumpAndSettle();
      engine.responses['AccountWorkspaceMembers'] = _ok({
        'members': [
          {
            'userId': 'u-owner',
            'email': 'me@example.test',
            'roleName': 'Owner',
            'status': 'active',
          },
        ],
      });
      await tester.tap(find.text('TRY AGAIN'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nobody can take over yet.'), findsOneWidget);
    });

    testWidgets('picks an active member and hands over', (tester) async {
      final engine = _Engine({
        'AccountWorkspaceMembers': _ok({
          'members': [
            {
              'userId': 'u-owner',
              'email': 'me@example.test',
              'roleName': 'Owner',
              'status': 'active',
            },
            {
              'userId': 'u-priya',
              'email': 'priya@example.test',
              'roleName': 'Admin',
              'status': 'active',
            },
            {
              'userId': 'u-lee',
              'email': 'lee@example.test',
              'roleName': 'Member',
              'status': 'pending',
            },
          ],
        }),
      });
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const HandOverScreen(workspaces: [(id: 'ws-1', name: 'Acme Design')]),
      );
      await tester.pumpAndSettle();

      expect(find.text('priya@example.test'), findsOneWidget);
      expect(find.text('me@example.test'), findsNothing);
      expect(find.text('lee@example.test'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('account.hand-over.u-priya')));
      await tester.pump();
      await tester.tap(find.byKey(HandOverKeys.continueButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(HandOverKeys.confirm));
      await tester.pumpAndSettle();

      expect(engine.input('AccountWorkspaceHandOver'), {
        'workspaceId': 'ws-1',
        'userId': 'u-priya',
      });
    });
  });

  group('layout', () {
    for (final width in [360.0, 1280.0]) {
      testWidgets('delete screen fits at $width wide', (tester) async {
        final engine = _Engine({
          'AccountDeleteCheck': _ok({
            'ownedWorkspaces': [
              {
                'id': 'ws-1',
                'name': 'Acme Design with a long name for wrapping',
              },
            ],
            'storages': ['Google Drive', 'Cloudflare R2'],
            'backupsAtStorage': 2,
            'backupsOnOtherDevices': 0,
          }),
        });
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pump(
          tester,
          container,
          const DeleteAccountScreen(),
          size: Size(width, 800),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('DeleteAccountScreen backups list and progress', () {
    Future<({AppDatabase db, RepositoryConfigService configs})> seed(
      WidgetTester tester,
    ) async {
      final db = AppDatabase.test(NativeDatabase.memory());
      final configs = RepositoryConfigService(db);
      await tester.runAsync(() async {
        await configs.addRepository(
          const RepositoryConfig(id: 'b1', name: 'One', path: '/backups/one'),
        );
        await configs.addRepository(
          const RepositoryConfig(id: 'b2', name: 'Two', path: '/backups/two'),
        );
      });
      addTearDown(() => tester.runAsync(db.close));
      return (db: db, configs: configs);
    }

    Future<void> openReview(WidgetTester tester) async {
      await tester.tap(find.byKey(DeleteAccountKeys.row));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(DeleteAccountKeys.deleteBackups));
      await tester.pump();
      await tester.tap(find.byKey(DeleteAccountKeys.confirm));
    }

    testWidgets('keys not moved asks for internet, not sign-out wording', (
      tester,
    ) async {
      final engine = _Engine({
        'AccountDeleteCheck': _ok({
          'ownedWorkspaces': <Map<String, dynamic>>[],
          'storages': ['Google Drive'],
          'backupsAtStorage': 1,
          'backupsOnOtherDevices': 0,
        }),
        'AccountDelete': _refuse('keys_not_moved'),
      });
      final seeded = await seed(tester);
      final container = _container(engine, configs: seeded.configs);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const DeleteAccountScreen()));
      await _openHost(tester);
      await openReview(tester);
      await tester.pumpAndSettle();

      expect(
        find.text(
          "Some backups on this device aren't in your account yet. "
          'Connect to the internet, then delete your account.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('sign out'), findsNothing);
    });

    testWidgets('a stop half way removes only the deleted backups', (
      tester,
    ) async {
      final engine = _Engine({
        'AccountDeleteCheck': _ok({
          'ownedWorkspaces': <Map<String, dynamic>>[],
          'storages': ['Google Drive'],
          'backupsAtStorage': 2,
          'backupsOnOtherDevices': 0,
        }),
        'AccountDelete': _refuse(
          'BACKUPS_NOT_DELETED',
          data: {
            'names': ['Two'],
            'deletedIds': ['b1'],
          },
        ),
      });
      final seeded = await seed(tester);
      final container = _container(engine, configs: seeded.configs);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const DeleteAccountScreen()));
      await _openHost(tester);
      await openReview(tester);
      await tester.pumpAndSettle();

      final left = await tester.runAsync(
        () => seeded.configs.getRepositories(),
      );
      expect([for (final r in left!) r.id], ['b2']);
    });

    testWidgets('a finished deletion takes the deleted backups off the list', (
      tester,
    ) async {
      final engine = _Engine({
        'AccountDeleteCheck': _ok({
          'ownedWorkspaces': <Map<String, dynamic>>[],
          'storages': ['Google Drive'],
          'backupsAtStorage': 1,
          'backupsOnOtherDevices': 0,
        }),
        'AccountDelete': _ok({
          'success': true,
          'deletedIds': ['b1'],
        }),
      });
      final seeded = await seed(tester);
      final container = _container(engine, configs: seeded.configs);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const DeleteAccountScreen()));
      await _openHost(tester);
      await openReview(tester);
      await tester.pumpAndSettle();

      final left = await tester.runAsync(
        () => seeded.configs.getRepositories(),
      );
      expect([for (final r in left!) r.id], ['b2']);
      expect(engine.calls.map((call) => call.$1), contains('files.forget'));
    });

    testWidgets('progress is read while the deletion runs', (tester) async {
      final engine = _Engine({
        ...{
          'AccountDeleteCheck': _ok({
            'ownedWorkspaces': <Map<String, dynamic>>[],
            'storages': ['Google Drive'],
            'backupsAtStorage': 2,
            'backupsOnOtherDevices': 0,
          }),
          'AccountDeleteProgress': _ok({'total': 2, 'done': 1}),
        },
      });
      engine.deleteGate = Completer<void>();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const DeleteAccountScreen()));
      await _openHost(tester);
      await openReview(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(
        find.text('Deleting your backups at storage… 1 of 2'),
        findsOneWidget,
      );
      expect(engine.exports(), contains('AccountDeleteProgress'));

      engine.deleteGate!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('a cancelled deletion keeps the account and says so', (
      tester,
    ) async {
      final engine = _Engine({
        'AccountDeleteCheck': _ok({
          'ownedWorkspaces': <Map<String, dynamic>>[],
          'storages': ['Google Drive'],
          'backupsAtStorage': 2,
          'backupsOnOtherDevices': 0,
        }),
        'AccountDelete': _refuse(
          'CANCELLED',
          data: {'names': <String>[], 'deletedIds': <String>[]},
        ),
      });
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, _host(() => const DeleteAccountScreen()));
      await _openHost(tester);
      await openReview(tester);
      await tester.pumpAndSettle();

      expect(
        find.text('Deleting was cancelled. Your account was kept.'),
        findsOneWidget,
      );
    });
  });
}

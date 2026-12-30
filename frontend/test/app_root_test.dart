import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/app.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/application/opened_invites.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/first_run_screen.dart';
import 'package:syncter/src/features/account/presentation/team_join_screens.dart';
import 'package:syncter/src/features/app_lock/application/app_lock_controller.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_store.dart';
import 'package:syncter/src/features/app_lock/presentation/app_lock_screens.dart';
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/welcome/presentation/welcome_screen.dart';

/// An open vault, with an account or without one.
class _Engine {
  _Engine({this.signedIn = false, this.recoveryKeyWorks = false});

  bool signedIn;
  bool vaultOpen = true;
  final bool recoveryKeyWorks;
  final calls = <String>[];

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add(export);
    if (export == 'VaultOpenWithDeviceKey' && !vaultOpen) {
      return {'success': false, 'code': 'IO_ERROR', 'error': 'closed'};
    }
    return {'success': true, 'data': _answer(export)};
  }

  Map<String, dynamic> _answer(String export) => switch (export) {
    'VaultStatus' => {
      'exists': true,
      'open': vaultOpen,
      'deviceKeyPresent': true,
    },
    'KeyStoreLocalRecoveryKeyStatus' => {'working': recoveryKeyWorks},
    'AccountStatus' => {
      'signedIn': signedIn,
      'email': signedIn ? 'sam@example.com' : '',
      'emailVerified': signedIn,
    },
    _ => <String, dynamic>{},
  };
}

class _Scheduler extends Fake implements SchedulerTransport {
  _Scheduler(this.lease);

  final String lease;

  @override
  SchedulerState state() => SchedulerState.fromJson({'lease': lease});
}

/// Counts the sharing keys that reached the server; the first [failures] do not.
class _Sharing extends Fake implements SharingService {
  _Sharing(this.failures);

  int failures;
  int published = 0;

  @override
  Future<void> publishIdentity() async {
    if (failures-- > 0) throw const SharingException('offline');
    published++;
  }
}

class _Transfers extends Fake implements TransfersService {
  int starts = 0;

  @override
  Future<void> start() async => starts++;
}

/// Opens the picked folders when [open] completes.
class _Folders extends FolderPermissionService {
  _Folders(super.database, this.open);

  final Future<void> open;

  @override
  Future<void> holdAll() => open;
}

/// [prepare] runs before the first screen is up.
Future<_Transfers> _pump(
  WidgetTester tester,
  _Engine engine, {
  String lease = 'held',
  _Sharing? sharing,
  Future<void>? foldersOpen,
  Stream<String> invites = const Stream.empty(),
  Future<void> Function(ProviderContainer container)? prepare,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  FlutterSecureStorage.setMockInitialValues({});
  final database = AppDatabase.test(NativeDatabase.memory());
  final transfers = _Transfers();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      // The Linux store reads a real file, and that never ends in fake time.
      appLockStoreProvider.overrideWithValue(
        SecureAppLockStore(storage: const FlutterSecureStorage()),
      ),
      engineVaultProvider.overrideWith(
        (ref) => EngineVault(
          storage: const FlutterSecureStorage(),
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
      schedulerTransportProvider.overrideWithValue(_Scheduler(lease)),
      transfersServiceProvider.overrideWithValue(transfers),
      sharingServiceProvider.overrideWithValue(sharing ?? _Sharing(0)),
      openedInvitesProvider.overrideWithValue(invites),
      if (foldersOpen != null)
        folderPermissionServiceProvider.overrideWithValue(
          _Folders(database, foldersOpen),
        ),
    ],
  );
  await prepare?.call(container);
  await container.read(vaultGateControllerProvider.notifier).start();
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const MyApp()),
  );
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(seconds: 1));
    await database.close();
  });
  return transfers;
}

void main() {
  testWidgets('an account without backups here opens the app', (tester) async {
    await _pump(tester, _Engine(signedIn: true));
    expect(find.byType(ThreeTabShell), findsOneWidget);
    expect(find.byType(FirstRunScreen), findsNothing);
  });

  testWidgets('a vault without an account shows the first-run choices', (
    tester,
  ) async {
    await _pump(tester, _Engine());
    expect(find.byType(FirstRunScreen), findsOneWidget);
    expect(find.byType(ThreeTabShell), findsNothing);
  });

  testWidgets('a device used without an account goes on with its setup', (
    tester,
  ) async {
    await _pump(tester, _Engine(recoveryKeyWorks: true));
    expect(find.byType(WelcomeScreen), findsOneWidget);
  });

  testWidgets('an invite link opens the join screen, also a second time', (
    tester,
  ) async {
    final invites = StreamController<String>();
    addTearDown(invites.close);
    await _pump(tester, _Engine(), invites: invites.stream);
    expect(find.byType(JoinInviteScreen), findsNothing);
    for (var opened = 1; opened <= 2; opened++) {
      invites.add('tok-1');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final screens = tester.widgetList<JoinInviteScreen>(
        find.byType(JoinInviteScreen, skipOffstage: false),
      );
      expect(
        screens.map((screen) => screen.token),
        List.filled(opened, 'tok-1'),
      );
    }
  });

  testWidgets('a signed-in device sends its sharing key at start', (
    tester,
  ) async {
    final sharing = _Sharing(0);
    await _pump(tester, _Engine(signedIn: true), sharing: sharing);
    expect(sharing.published, 1);
  });

  testWidgets('a sharing key that did not get through is sent again', (
    tester,
  ) async {
    final sharing = _Sharing(1);
    await _pump(tester, _Engine(signedIn: true), sharing: sharing);
    expect(sharing.published, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without an account no sharing key is sent', (tester) async {
    final sharing = _Sharing(0);
    await _pump(tester, _Engine(recoveryKeyWorks: true), sharing: sharing);
    expect(sharing.published, 0);
  });

  testWidgets('replaced recovery keys that are left are removed at start', (
    tester,
  ) async {
    final engine = _Engine(signedIn: true);
    await _pump(tester, engine);
    expect(engine.calls, contains('VaultFinishRecoveryKeyRemovals'));
  });

  testWidgets('waiting transfers start once the vault and folders are open', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      expect((await _pump(tester, _Engine(signedIn: true))).starts, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('waiting transfers wait for the picked folders of an iPhone', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final folders = Completer<void>();
      final transfers = await _pump(
        tester,
        _Engine(signedIn: true),
        foldersOpen: folders.future,
      );
      expect(transfers.starts, 0);

      folders.complete();
      await tester.pump();
      await tester.pump();
      expect(transfers.starts, isPositive);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('a notification that opened the app on a phone', () {
    Future<void> tapped(ProviderContainer container) async {
      final database = container.read(appDatabaseProvider);
      await database
          .into(database.repositories)
          .insert(
            RepositoriesCompanion.insert(
              id: 'repo-1',
              name: 'Photos',
              path: '/repo',
              password: '',
            ),
          );
      container
          .read(localNotificationServiceProvider)
          .holdTapPayload(backupNotificationPayload('repo-1'));
    }

    testWidgets('leads to the backup that failed', (tester) async {
      await _pump(tester, _Engine(signedIn: true), prepare: tapped);
      expect(
        tester
            .widget<RepositoryDetailScreen>(find.byType(RepositoryDetailScreen))
            .repository
            .id,
        'repo-1',
      );
    });

    testWidgets('shows the app lock first', (tester) async {
      await _pump(
        tester,
        _Engine(signedIn: true),
        prepare: (container) async {
          await tapped(container);
          await container
              .read(appLockStoreProvider)
              .writeMode(AppLockMode.biometric);
        },
      );
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(find.byType(RepositoryDetailScreen), findsNothing);
      expect(
        find.byType(RepositoryDetailScreen, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('finds the handler of the stopped syncs', (tester) async {
      await _pump(tester, _Engine(signedIn: true));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppRoot)),
      );
      expect(
        container.read(localNotificationServiceProvider).onNotificationTap,
        isNotNull,
      );
    });
  });

  testWidgets('waiting transfers go on when the vault opens again', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final engine = _Engine(signedIn: true);
      final transfers = await _pump(tester, engine);
      final gate = ProviderScope.containerOf(
        tester.element(find.byType(ThreeTabShell)),
      ).read(vaultGateControllerProvider.notifier);
      engine.vaultOpen = false;
      await gate.start();
      await tester.pump();
      expect(transfers.starts, 1);

      engine.vaultOpen = true;
      await gate.start();
      await tester.pump();
      expect(transfers.starts, 2);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('waiting transfers go on after a sign-in', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final engine = _Engine();
      final transfers = await _pump(tester, engine);
      expect(transfers.starts, 1);

      engine.signedIn = true;
      ProviderScope.containerOf(tester.element(find.byType(AppRoot)))
          .invalidate(engineAccountStatusProvider);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(transfers.starts, 2);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('another process that holds the queue keeps the transfers', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final transfers = await _pump(
        tester,
        _Engine(signedIn: true),
        lease: 'waiting',
      );
      expect(transfers.starts, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

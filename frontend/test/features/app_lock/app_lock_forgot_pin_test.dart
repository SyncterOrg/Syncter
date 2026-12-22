import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/app_lock/application/app_lock_controller.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_biometrics.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_store.dart';
import 'package:syncter/src/features/app_lock/presentation/app_lock_screens.dart';

class _MemoryLockStore implements AppLockStore {
  AppLockMode mode = AppLockMode.off;
  AppLockAutoLock autoLock = AppLockAutoLock.oneMinute;
  String? secret;

  @override
  Future<AppLockMode> readMode() async => mode;

  @override
  Future<void> writeMode(AppLockMode value) async => mode = value;

  @override
  Future<AppLockAutoLock> readAutoLock() async => autoLock;

  @override
  Future<void> writeAutoLock(AppLockAutoLock value) async => autoLock = value;

  @override
  Future<void> writeSecret(AppLockMode mode, String value) async {
    secret = value;
  }

  @override
  Future<bool> matchesSecret(String value) async => value == secret;
}

class _NoBiometrics implements AppLockBiometrics {
  const _NoBiometrics();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> authenticate(String reason) async => false;
}

/// The engine's account exports: the account password opens the bundle only
/// when it is [accountPassword].
class _FakeAccount {
  _FakeAccount({required this.signedIn});

  final bool signedIn;
  final passwordsTried = <String>[];

  EngineAccount account() => EngineAccount(
    serverUrl: () async => 'https://sync.test',
    platform: 'macos',
    call: (export, input) async {
      if (export == 'AccountUnlockWithPassword') {
        final password = input['accountPassword'] as String;
        passwordsTried.add(password);
        return {
          'success': true,
          'exit_code': 0,
          'data': {'bundleOpen': password == 'account-pw'},
        };
      }
      return {'success': true, 'exit_code': 0, 'data': <String, dynamic>{}};
    },
  );

  EngineAccountStatus status() => EngineAccountStatus(
    vaultOpen: true,
    signedIn: signedIn,
    email: signedIn ? 'user@example.com' : '',
    emailVerified: true,
    bundleOpen: false,
    setupPending: false,
    mfaPending: false,
    recoveryKeyUnconfirmed: false,
    hasPassword: signedIn,
  );
}

/// Records the recovery key the vault is reopened with. A wrong key throws.
class _FakeVaultGate extends VaultGateController {
  static final reopened = <String>[];

  @override
  VaultGateState build() => VaultGateState.unlocked;

  @override
  Future<void> reopenWithRecoveryKey(String recoveryKey) async {
    if (recoveryKey != 'recovery-key-1') {
      throw StateError('wrong recovery key');
    }
    reopened.add(recoveryKey);
  }
}

/// Pumps a fixed number of frames; the lock screen keeps an animation running,
/// so pumpAndSettle never ends.
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required Widget home,
  required _MemoryLockStore store,
  required _FakeAccount account,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final List<Override> overrides = [
    appLockStoreProvider.overrideWithValue(store),
    appLockBiometricsProvider.overrideWithValue(const _NoBiometrics()),
    engineAccountProvider.overrideWithValue(account.account()),
    engineAccountStatusProvider.overrideWith((ref) async => account.status()),
    vaultGateControllerProvider.overrideWith(_FakeVaultGate.new),
  ];
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: home,
      ),
    ),
  );
  await _settle(tester);
}

void main() {
  setUp(_FakeVaultGate.reopened.clear);

  testWidgets('forgot PIN with the account password turns the lock off', (
    tester,
  ) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.pin
      ..secret = '123456';
    final account = _FakeAccount(signedIn: true);
    await _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: account,
    );

    await tester.tap(find.byKey(AppLockKeys.forgot));
    await _settle(tester);
    await tester.enterText(find.byKey(AppLockKeys.forgotField), 'account-pw');
    await tester.tap(find.byKey(AppLockKeys.forgotContinue));
    await _settle(tester);

    expect(account.passwordsTried, ['account-pw']);
    expect(store.mode, AppLockMode.off);
    expect(_lockState(tester).mode, AppLockMode.off);
    expect(_lockState(tester).locked, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('forgot PIN without an account uses the recovery key', (
    tester,
  ) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.password
      ..secret = 'app password here';
    final account = _FakeAccount(signedIn: false);
    await _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: account,
    );

    await tester.tap(find.byKey(AppLockKeys.forgot));
    await _settle(tester);
    await tester.enterText(
      find.byKey(AppLockKeys.forgotField),
      'recovery-key-1',
    );
    await tester.tap(find.byKey(AppLockKeys.forgotContinue));
    await _settle(tester);

    expect(_FakeVaultGate.reopened, ['recovery-key-1']);
    expect(account.passwordsTried, isEmpty);
    expect(store.mode, AppLockMode.off);
    expect(_lockState(tester).locked, isFalse);
  });

  testWidgets('a wrong account password keeps the lock on', (tester) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.pin
      ..secret = '123456';
    final account = _FakeAccount(signedIn: true);
    await _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: account,
    );

    await tester.tap(find.byKey(AppLockKeys.forgot));
    await _settle(tester);
    await tester.enterText(find.byKey(AppLockKeys.forgotField), 'wrong');
    await tester.tap(find.byKey(AppLockKeys.forgotContinue));
    await _settle(tester);

    expect(find.text("That password isn't right. Try again."), findsOneWidget);
    expect(store.mode, AppLockMode.pin);
    expect(_lockState(tester).mode, AppLockMode.pin);
  });

  testWidgets('turning the lock off asks for the current PIN first', (
    tester,
  ) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.pin
      ..secret = '123456';
    final account = _FakeAccount(signedIn: true);
    await _pump(
      tester,
      home: const AppLockSettingsScreen(),
      store: store,
      account: account,
    );

    await tester.tap(find.byKey(AppLockKeys.off));
    await _settle(tester);
    expect(find.byKey(AppLockKeys.confirmField), findsOneWidget);
    expect(store.mode, AppLockMode.pin);

    await tester.enterText(find.byKey(AppLockKeys.confirmField), '000000');
    await tester.tap(find.byKey(AppLockKeys.confirmContinue));
    await _settle(tester);
    expect(find.text("That PIN isn't right. Try again."), findsOneWidget);
    expect(store.mode, AppLockMode.pin);

    await tester.enterText(find.byKey(AppLockKeys.confirmField), '123456');
    await tester.tap(find.byKey(AppLockKeys.confirmContinue));
    await _settle(tester);
    expect(store.mode, AppLockMode.off);
    expect(find.byKey(AppLockKeys.confirmField), findsNothing);
  });
}

AppLockState _lockState(WidgetTester tester) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
    listen: false,
  );
  return container.read(appLockControllerProvider);
}

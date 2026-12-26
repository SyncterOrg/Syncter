import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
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
  Completer<void>? readGate;
  bool unreadable = false;

  @override
  Future<AppLockMode> readMode() async {
    await readGate?.future;
    if (unreadable) throw StateError('storage');
    return mode;
  }

  @override
  Future<void> writeMode(AppLockMode value) async => mode = value;

  @override
  Future<AppLockAutoLock> readAutoLock() async => autoLock;

  @override
  Future<void> writeAutoLock(AppLockAutoLock value) async => autoLock = value;

  @override
  Future<void> writeSecret(AppLockMode mode, String value) async {
    secret = value;
    this.mode = mode;
  }

  @override
  Future<bool> matchesSecret(String value) async => value == secret;

  AppLockTries tries = const AppLockTries();

  @override
  Future<AppLockTries> readTries() async => tries;

  @override
  Future<void> writeTries(AppLockTries value) async => tries = value;

  @override
  Future<bool> wasOn() async => mode != AppLockMode.off;
}

/// Biometrics that never pass, or pass while the system's window has the focus.
class _Biometrics implements AppLockBiometrics {
  _Biometrics({this.onAsk, this.passes = false});

  final void Function()? onAsk;
  final bool passes;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> authenticate(String reason) async {
    onAsk?.call();
    return passes;
  }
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
  bool sessionExpired = false;

  final exports = <String>[];
  final passwordsTried = <String>[];

  EngineAccount account() => EngineAccount(
    serverUrl: () async => 'https://sync.test',
    platform: 'macos',
    call: (export, input) async {
      exports.add(export);
      if (export == 'AccountUnlockWithPassword' || export == 'AccountSignIn') {
        final password = input['accountPassword'] as String;
        passwordsTried.add(password);
        if (password != 'account-pw') {
          return {
            'success': false,
            'exit_code': 1,
            'error': 'Wrong password.',
            'code': export == 'AccountSignIn'
                ? 'invalid_credentials'
                : 'password_wrong',
          };
        }
        return {
          'success': true,
          'exit_code': 0,
          'data': {'bundleOpen': true, 'signedIn': true},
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
    sessionExpired: sessionExpired,
  );
}

/// Records the recovery key the vault is reopened with. A wrong key throws.
class _FakeVaultGate extends VaultGateController {
  static final reopened = <String>[];

  /// The code with which the engine refuses each recovery key.
  static String? refusal;

  @override
  VaultGateState build() => VaultGateState.unlocked;

  @override
  Future<void> reopenWithRecoveryKey(String recoveryKey) async {
    if (refusal != null) throw FfiException('refused', code: refusal);
    if (recoveryKey != 'recovery-key-1') {
      throw StateError('wrong recovery key');
    }
    reopened.add(recoveryKey);
  }
}

/// A gate that still waits for the engine at the start of the app.
class _StartingVaultGate extends VaultGateController {
  EngineVaultStatus? _answer;

  @override
  VaultGateState build() => VaultGateState.checking;

  @override
  EngineVaultStatus? get status => _answer;

  void answer(VaultGateState next, {required bool exists}) {
    _answer = EngineVaultStatus(
      exists: exists,
      open: false,
      deviceKeyPresent: false,
    );
    state = next;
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
  AppLockBiometrics biometrics = const _NoBiometrics(),
  Size size = const Size(390, 844),
  VaultGateController Function() gate = _FakeVaultGate.new,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final List<Override> overrides = [
    appLockStoreProvider.overrideWithValue(store),
    appLockBiometricsProvider.overrideWithValue(biometrics),
    engineAccountProvider.overrideWithValue(account.account()),
    engineAccountStatusProvider.overrideWith((ref) async => account.status()),
    vaultGateControllerProvider.overrideWith(gate),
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
  setUp(() {
    _FakeVaultGate.reopened.clear();
    _FakeVaultGate.refusal = null;
  });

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

  testWidgets('a wrong account password does not pass or close the keys', (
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
    await tester.enterText(find.byKey(AppLockKeys.forgotField), 'any word');
    await tester.tap(find.byKey(AppLockKeys.forgotContinue));
    await _settle(tester);

    expect(find.text("That password isn't right. Try again."), findsOneWidget);
    expect(store.mode, AppLockMode.pin);
    expect(account.exports, isNot(contains('AccountLock')));
  });

  testWidgets('forgot PIN after the session ended signs in to prove it', (
    tester,
  ) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.pin
      ..secret = '123456';
    final account = _FakeAccount(signedIn: true)..sessionExpired = true;
    await _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: account,
    );
    await tester.tap(find.byKey(AppLockKeys.forgot));
    await _settle(tester);
    for (final (password, mode) in [
      ('wrong', AppLockMode.pin),
      ('account-pw', AppLockMode.off),
    ]) {
      await tester.enterText(find.byKey(AppLockKeys.forgotField), password);
      await tester.tap(find.byKey(AppLockKeys.forgotContinue));
      await _settle(tester);
      expect(store.mode, mode, reason: password);
    }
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

  testWidgets('a recovery key that cannot be checked is not called wrong', (
    tester,
  ) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.pin
      ..secret = '123456';
    await _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: _FakeAccount(signedIn: false),
    );
    await tester.tap(find.byKey(AppLockKeys.forgot));
    await _settle(tester);
    for (final (code, text) in [
      ('session_ended', 'Your session ended'),
      ('UNSUPPORTED_PLATFORM', 'Nobody is signed in here'),
      ('vault_bad_credentials', "That recovery key isn't right"),
    ]) {
      _FakeVaultGate.refusal = code;
      await tester.enterText(find.byKey(AppLockKeys.forgotField), 'any key');
      await tester.tap(find.byKey(AppLockKeys.forgotContinue));
      await _settle(tester);
      expect(find.textContaining(text), findsOneWidget, reason: code);
      expect(store.mode, AppLockMode.pin);
    }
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

  group('the gate', () {
    Widget app(FocusNode focus) => AppLockGate(
      child: Scaffold(
        body: Column(
          children: [
            const Text('app content'),
            TextField(focusNode: focus),
          ],
        ),
      ),
    );

    /// Leaves the app and comes back, as [states] say.
    void leave(WidgetTester tester, List<AppLifecycleState> states) {
      for (final state in [...states, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    testWidgets('a window that lost the focus locks; a phone needs a pause', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      for (final (platform, states, locks) in [
        (TargetPlatform.macOS, [AppLifecycleState.inactive], true),
        (
          TargetPlatform.windows,
          [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
          ],
          true,
        ),
        (TargetPlatform.iOS, [AppLifecycleState.inactive], false),
        (
          TargetPlatform.iOS,
          [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
          ],
          true,
        ),
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        final store = _MemoryLockStore()
          ..mode = AppLockMode.pin
          ..autoLock = AppLockAutoLock.immediately
          ..secret = '123456';
        await tester.pumpWidget(const SizedBox());
        await _pump(
          tester,
          home: app(focus),
          store: store,
          account: _FakeAccount(signedIn: true),
        );
        expect(await _controller(tester).unlockWithSecret('123456'), isTrue);
        await tester.pump();
        leave(tester, states);
        await tester.pump();
        expect(_lockState(tester).locked, locks, reason: '$platform $states');
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('an iPhone with a lock covers the app while it is away', (
      tester,
    ) async {
      final cover = find.byKey(AppLockKeys.cover);
      for (final (platform, mode, covers) in [
        (TargetPlatform.iOS, AppLockMode.pin, true),
        (TargetPlatform.android, AppLockMode.pin, false),
        (TargetPlatform.iOS, AppLockMode.off, false),
        (TargetPlatform.macOS, AppLockMode.pin, false),
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        final reason = '$platform $mode';
        await tester.pumpWidget(const SizedBox());
        await _pump(
          tester,
          home: AppLockGate(
            child: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('app content')),
              ),
            ),
          ),
          store: _MemoryLockStore()
            ..mode = mode
            ..secret = '123456',
          account: _FakeAccount(signedIn: true),
        );
        if (mode != AppLockMode.off) {
          await _controller(tester).unlockWithSecret('123456');
          await tester.pump();
        }
        unawaited(
          showDialog<void>(
            context: tester.element(find.text('app content')),
            useRootNavigator: false,
            builder: (_) =>
                const AlertDialog(content: TextField(autofocus: true)),
          ),
        );
        await _settle(tester);
        await tester.enterText(find.byType(TextField), 'half typed');
        expect(cover, findsNothing, reason: reason);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(cover, covers ? findsOneWidget : findsNothing, reason: reason);
        expect(
          find.text('half typed').hitTestable(),
          covers ? findsNothing : findsOneWidget,
          reason: reason,
        );

        for (final state in [
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump();
        expect(cover, covers ? findsOneWidget : findsNothing, reason: reason);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(cover, findsNothing, reason: reason);
        expect(find.text('half typed').hitTestable(), findsOneWidget);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
          reason: reason,
        );
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Android hides its app switcher picture while a lock is on', (
      tester,
    ) async {
      const channel = MethodChannel('org.syncter/app_lock');
      final hidden = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        hidden.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _pump(
        tester,
        home: const AppLockGate(child: Text('app content')),
        store: _MemoryLockStore()
          ..mode = AppLockMode.pin
          ..secret = '123456',
        account: _FakeAccount(signedIn: true),
      );
      expect(hidden.last, isTrue);
    });

    testWidgets('the cover leaves the biometric check of the lock alone', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _pump(
        tester,
        home: app(focus),
        store: _MemoryLockStore()..mode = AppLockMode.biometric,
        account: _FakeAccount(signedIn: true),
        biometrics: _Biometrics(
          passes: true,
          onAsk: () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          ),
        ),
      );
      // The lock screen asked on its own and the check passed; the system's
      // window still has the focus.
      expect(_lockState(tester).locked, isFalse);
      expect(find.byKey(AppLockKeys.cover), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(find.byKey(AppLockKeys.cover), findsNothing);
      expect(find.text('app content').hitTestable(), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the time runs from the first sign of leaving', (tester) async {
      final store = _MemoryLockStore()
        ..mode = AppLockMode.pin
        ..autoLock = AppLockAutoLock.fiveMinutes
        ..secret = '123456';
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _pump(
        tester,
        home: app(focus),
        store: store,
        account: _FakeAccount(signedIn: true),
      );
      final controller = _controller(tester);
      await controller.unlockWithSecret('123456');
      final start = DateTime(2026, 12, 22, 9);
      controller.onPaused(start);
      controller.onPaused(start.add(const Duration(minutes: 4)));
      controller.onResumed(start.add(const Duration(minutes: 5)));
      expect(_lockState(tester).locked, isTrue);
    });

    testWidgets('a clock that was set back meanwhile locks', (tester) async {
      final store = _MemoryLockStore()
        ..mode = AppLockMode.pin
        ..autoLock = AppLockAutoLock.fiveMinutes
        ..secret = '123456';
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _pump(
        tester,
        home: app(focus),
        store: store,
        account: _FakeAccount(signedIn: true),
      );
      final controller = _controller(tester);
      await controller.unlockWithSecret('123456');
      final start = DateTime(2026, 12, 22, 9);
      controller.onPaused(start);
      controller.onResumed(start.subtract(const Duration(days: 1)));
      expect(_lockState(tester).locked, isTrue);
    });

    testWidgets('a lock without a vault behind it goes away', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      for (final (state, exists, stays) in [
        // A new installation on an iPhone, whose Keychain kept the lock.
        (VaultGateState.uninitialized, false, false),
        // A vault that is there but does not open never removes the lock.
        (VaultGateState.locked, true, true),
        (VaultGateState.uninitialized, true, true),
        (VaultGateState.unlocked, true, true),
      ]) {
        final store = _MemoryLockStore()
          ..mode = AppLockMode.pin
          ..secret = '123456';
        await tester.pumpWidget(const SizedBox());
        await _pump(
          tester,
          home: app(focus),
          store: store,
          account: _FakeAccount(signedIn: false),
          gate: _StartingVaultGate.new,
        );
        expect(_lockState(tester).locked, isTrue);

        final gate = ProviderScope.containerOf(
          tester.element(find.byType(MaterialApp)),
          listen: false,
        ).read(vaultGateControllerProvider.notifier) as _StartingVaultGate;
        gate.answer(state, exists: exists);
        await _settle(tester);

        final reason = '$state, vault exists: $exists';
        expect(_lockState(tester).locked, stays, reason: reason);
        expect(store.mode == AppLockMode.pin, stays, reason: reason);
      }
    });

    testWidgets('nothing of the app shows until the settings are read', (
      tester,
    ) async {
      final store = _MemoryLockStore()..readGate = Completer<void>();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _pump(
        tester,
        home: app(focus),
        store: store,
        account: _FakeAccount(signedIn: true),
      );
      expect(find.text('app content'), findsNothing);
      store.readGate!.complete();
      await _settle(tester);
      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('the locked app keeps its state, but no focus', (tester) async {
      final store = _MemoryLockStore()
        ..mode = AppLockMode.pin
        ..autoLock = AppLockAutoLock.immediately
        ..secret = '123456';
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        home: app(focus),
        store: store,
        account: _FakeAccount(signedIn: true),
      );
      final controller = _controller(tester);
      await controller.unlockWithSecret('123456');
      await tester.pump();
      focus.requestFocus();
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'half typed');
      expect(focus.hasFocus, isTrue);
      expect(find.bySemanticsLabel('app content'), findsOneWidget);

      controller.onPaused(DateTime.now());
      controller.onResumed(DateTime.now());
      await tester.pump();
      expect(focus.hasFocus, isFalse);
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasFocus, isFalse);
      expect(find.bySemanticsLabel('app content'), findsNothing);

      await controller.unlockWithSecret('123456');
      await tester.pump();
      expect(find.text('half typed'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the system biometric window does not lock the app again', (
      tester,
    ) async {
      final store = _MemoryLockStore()
        ..mode = AppLockMode.biometric
        ..autoLock = AppLockAutoLock.immediately;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      late AppLockController controller;
      await _pump(
        tester,
        home: app(focus),
        store: store,
        account: _FakeAccount(signedIn: true),
        biometrics: _Biometrics(
          passes: true,
          onAsk: () {
            controller = _controller(tester);
            controller.onPaused(DateTime.now());
          },
        ),
      );
      controller.onResumed(DateTime.now());
      expect(_lockState(tester).locked, isFalse);
      await controller.verifyBiometrics();
      controller.onResumed(DateTime.now());
      expect(_lockState(tester).locked, isFalse);
    });
  });

  testWidgets('biometrics that fail leave another way in', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = _MemoryLockStore()..mode = AppLockMode.biometric;
    await _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: _FakeAccount(signedIn: true),
      biometrics: _Biometrics(),
      size: const Size(320, 640),
    );
    await tester.tap(find.byKey(AppLockKeys.unlock));
    await _settle(tester);
    expect(find.text('Use your recovery key or sign in'), findsOneWidget);
    await tester.tap(find.byKey(AppLockKeys.forgot));
    await _settle(tester);
    await tester.enterText(find.byKey(AppLockKeys.forgotField), 'account-pw');
    await tester.tap(find.byKey(AppLockKeys.forgotContinue));
    await _settle(tester);
    expect(store.mode, AppLockMode.off);
    expect(tester.takeException(), isNull);
  });

  testWidgets('five wrong PINs start a wait that a restart does not end', (
    tester,
  ) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.pin
      ..secret = '123456';
    Future<void> start() => _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: _FakeAccount(signedIn: true),
      size: const Size(320, 640),
    );
    await start();
    for (var i = 0; i < 5; i++) {
      expect(find.textContaining('Too many tries'), findsNothing);
      await tester.enterText(find.byKey(AppLockKeys.secret), '000000');
      await tester.tap(find.byKey(AppLockKeys.unlock));
      await _settle(tester);
    }
    expect(find.textContaining('Too many tries. Try again in'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await start();
    expect(find.textContaining('Too many tries. Try again in'), findsOneWidget);
    expect(await _controller(tester).unlockWithSecret('123456'), isFalse);
    expect(tester.takeException(), isNull);

    store.tries = AppLockTries(failed: 5, waitUntil: DateTime(2020));
    await tester.pumpWidget(const SizedBox());
    await start();
    expect(await _controller(tester).unlockWithSecret('123456'), isTrue);
    expect(store.tries.failed, 0);
  });

  test('the wait grows with each wrong try', () {
    final now = DateTime(2026, 12, 22);
    var tries = const AppLockTries();
    final waits = <int?>[];
    for (var i = 0; i < 9; i++) {
      tries = tries.wrong(now);
      waits.add(tries.waitAt(now)?.inSeconds);
    }
    expect(waits, [null, null, null, null, 30, 60, 300, 900, 900]);
    expect(
      tries.waitAt(now.subtract(const Duration(days: 9))),
      const Duration(minutes: 15),
      reason: 'a clock that went back does not make the wait longer',
    );
  });

  testWidgets('settings that cannot be read keep a lock that was on', (
    tester,
  ) async {
    final store = _MemoryLockStore()
      ..mode = AppLockMode.pin
      ..secret = '123456'
      ..unreadable = true;
    await _pump(
      tester,
      home: const AppLockScreen(),
      store: store,
      account: _FakeAccount(signedIn: true),
      size: const Size(320, 640),
    );
    expect(_lockState(tester).locked, isTrue);
    expect(find.text('Use your recovery key or sign in'), findsOneWidget);
    store.unreadable = false;
    await tester.tap(find.byKey(AppLockKeys.unlock));
    await _settle(tester);
    expect(find.byKey(AppLockKeys.secret), findsOneWidget);
  });

  test(
    'settings that cannot be read do not lock an app without a lock',
    () async {
      final container = ProviderContainer(
        overrides: [
          appLockStoreProvider.overrideWithValue(
            _MemoryLockStore()..unreadable = true,
          ),
          appLockBiometricsProvider.overrideWithValue(const _NoBiometrics()),
        ],
      );
      addTearDown(container.dispose);
      container.listen(appLockControllerProvider, (_, _) {});
      await container.read(appLockControllerProvider.notifier).ready;
      expect(container.read(appLockControllerProvider).covered, isFalse);
    },
  );

  test('the store remembers a lock outside the secure storage', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    FlutterSecureStorage.setMockInitialValues({});
    final store = SecureAppLockStore(
      storage: const FlutterSecureStorage(),
      database: database,
    );
    expect(await store.wasOn(), isFalse);
    await store.writeMode(AppLockMode.pin);
    expect(await store.wasOn(), isTrue);
    await store.writeMode(AppLockMode.off);
    expect(await store.wasOn(), isFalse);

    final until = DateTime(2020);
    await store.writeTries(AppLockTries(failed: 6, waitUntil: until));
    final tries = await store.readTries();
    expect((tries.failed, tries.waitUntil), (6, until));
  });

  test('a clock that was set back does not keep the lock closed', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = SecureAppLockStore(storage: const FlutterSecureStorage());
    final started = DateTime.now();
    await store.writeTries(
      AppLockTries(
        failed: 9,
        waitUntil: started.add(const Duration(days: 400)),
      ),
    );

    final tries = await store.readTries();

    expect(tries.waitAt(started), isNotNull);
    expect(
      tries.waitAt(started.add(const Duration(minutes: 16))),
      isNull,
      reason: 'the wait ends without the clock reaching the old time',
    );
  });
}

AppLockController _controller(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(MaterialApp)),
  listen: false,
).read(appLockControllerProvider.notifier);

AppLockState _lockState(WidgetTester tester) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
    listen: false,
  );
  return container.read(appLockControllerProvider);
}

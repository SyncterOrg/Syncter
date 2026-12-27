import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/platform_detection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_password_strength.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../account/application/account_status_provider.dart';
import '../../account/data/engine_account.dart';
import '../../account/presentation/gate_ui.dart';
import '../application/app_lock_controller.dart';
import '../data/app_lock_biometrics.dart';
import '../data/app_lock_store.dart';

abstract final class AppLockKeys {
  static const pin = ValueKey('app-lock.pin');
  static const secret = ValueKey('app-lock.secret');
  static const confirm = ValueKey('app-lock.confirm');
  static const unlock = ValueKey('app-lock.unlock');
  static const save = ValueKey('app-lock.save');
  static const autoLock = ValueKey('app-lock.auto-lock');
  static const off = ValueKey('app-lock.off');
  static const biometric = ValueKey('app-lock.biometric');
  static const pinOption = ValueKey('app-lock.pin-option');
  static const passwordOption = ValueKey('app-lock.password-option');
  static const forgot = ValueKey('app-lock.forgot');
  static const forgotField = ValueKey('app-lock.forgot-field');
  static const forgotContinue = ValueKey('app-lock.forgot-continue');
  static const forgotBack = ValueKey('app-lock.forgot-back');
  static const confirmField = ValueKey('app-lock.confirm-field');
  static const confirmContinue = ValueKey('app-lock.confirm-continue');
  static const confirmBiometrics = ValueKey('app-lock.confirm-biometrics');
  static const cover = ValueKey('app-lock.cover');
}

/// Shown when the device's key store refuses a change of the lock.
const _notSaved = "Couldn't save the app lock. Try again.";

/// Covers the app's screens while the lock is on and locked. The app keeps
/// running underneath, so backups carry on.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  /// The iPhone shows something else, such as the app switcher.
  bool _away = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(
      appLockControllerProvider.select((lock) => lock.mode != AppLockMode.off),
      (_, on) => unawaited(_hidePreview(on)),
      fireImmediately: true,
    );
  }

  /// Android leaves Syncter out of the picture in its app switcher. That works
  /// also when the app is gone before it can draw a cover.
  Future<void> _hidePreview(bool hide) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const MethodChannel('org.syncter/app_lock')
          .invokeMethod<void>('hidePreview', hide);
    } on Object catch (error) {
      debugPrint('[AppLockGate] preview not hidden: ${error.runtimeType}');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = ref.read(appLockControllerProvider.notifier);
    // A window never pauses; it loses the focus or is hidden. A phone is
    // inactive under a system panel too, so only a pause counts there.
    final left = switch (state) {
      AppLifecycleState.inactive ||
      AppLifecycleState.hidden => kIsWeb || isDesktopPlatform(),
      AppLifecycleState.paused => true,
      AppLifecycleState.resumed || AppLifecycleState.detached => false,
    };
    if (left) {
      controller.onPaused(DateTime.now());
    } else if (state == AppLifecycleState.resumed) {
      controller.onResumed(DateTime.now());
    }
    // From the first sign of leaving: a hidden app draws no more frames.
    final away =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        state != AppLifecycleState.resumed;
    if (away != _away) setState(() => _away = away);
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockControllerProvider);
    ref.listen(vaultGateControllerProvider, (_, next) {
      final vault = ref.read(vaultGateControllerProvider.notifier).status;
      if (next == VaultGateState.uninitialized && vault?.exists == false) {
        unawaited(
          ref.read(appLockControllerProvider.notifier).clearWithoutVault(),
        );
      }
    });
    return Stack(
      fit: StackFit.expand,
      children: [
        // The app stays alive below, but keys and screen readers do not reach
        // it, and it is not painted.
        Offstage(
          offstage: lock.covered,
          child: ExcludeFocus(excluding: lock.covered, child: widget.child),
        ),
        if (!lock.loaded)
          Positioned.fill(child: ColoredBox(color: context.mono.canvas))
        else if (lock.locked)
          // The lock sits above the app's Navigator; its fields need an
          // overlay of their own.
          Positioned.fill(
            child: Overlay.wrap(
              child: const FocusScope(autofocus: true, child: AppLockScreen()),
            ),
          )
        else if (_away && lock.mode != AppLockMode.off)
          // Only drawn over the app: dialogs, typed text and focus stay.
          Positioned.fill(
            key: AppLockKeys.cover,
            child: ColoredBox(color: context.mono.canvas),
          ),
      ],
    );
  }
}

/// The lock screen: a PIN or app password, or the biometric check.
class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key});

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  final _secret = TextEditingController();
  final _forgotField = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _askedBiometrics = false;
  bool _forgot = false;
  // Counts the wait after too many tries down on the screen.
  Timer? _waitTick;

  @override
  void dispose() {
    _waitTick?.cancel();
    _secret.dispose();
    _forgotField.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoBiometrics());
  }

  AppLockState get _lock => ref.read(appLockControllerProvider);

  /// Biometrics prompt once on the lock screen; the button asks again.
  void _autoBiometrics() {
    if (!mounted || _askedBiometrics) return;
    if (_lock.mode != AppLockMode.biometric) return;
    _askedBiometrics = true;
    unawaited(_unlockWithBiometrics());
  }

  Future<void> _unlockWithBiometrics() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final passed = await ref
        .read(appLockControllerProvider.notifier)
        .unlockWithBiometrics();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!passed) _error = "Couldn't check your biometrics. Try again.";
    });
  }

  Future<void> _unlockWithSecret() async {
    if (_busy) return;
    final value = _secret.text;
    if (value.isEmpty) {
      setState(() => _error = 'Enter your PIN to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    var opened = false;
    String? error;
    try {
      opened = await ref
          .read(appLockControllerProvider.notifier)
          .unlockWithSecret(value);
    } on Object catch (failure) {
      debugPrint('[AppLockScreen] check failed: ${failure.runtimeType}');
      error = "Couldn't check that. Try again.";
    }
    if (!mounted) return;
    if (opened) {
      _secret.clear();
      return;
    }
    setState(() {
      _busy = false;
      _secret.clear();
      _error = error ?? _wrongSecretText(_lock);
    });
  }

  Future<void> _reload() async {
    if (_busy) return;
    setState(() => _busy = true);
    await ref.read(appLockControllerProvider.notifier).reload();
    if (mounted) setState(() => _busy = false);
  }

  void _openForgot() {
    setState(() {
      _forgot = true;
      _error = null;
      _secret.clear();
    });
  }

  void _closeForgot() {
    setState(() {
      _forgot = false;
      _error = null;
      _forgotField.clear();
    });
  }

  /// Proves the person with the account password when signed in, or with the
  /// recovery key when there is no account. The lock is then off.
  Future<void> _forgotContinue() async {
    if (_busy) return;
    final value = _forgotField.text;
    final status = await _status();
    if (!mounted) return;
    final signedIn = status.signedIn;
    // An account without a password proves itself with its recovery key.
    final usePassword = signedIn && status.hasPassword;
    if (value.isEmpty) {
      setState(() {
        _error = usePassword
            ? 'Enter your account password to continue.'
            : 'Enter your recovery key to continue.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final controller = ref.read(appLockControllerProvider.notifier);
    try {
      final bool opened;
      final account = ref.read(engineAccountProvider);
      if (usePassword && status.sessionExpired) {
        // Without a session only a new sign-in can check the password. A
        // second step that still waits does not matter here.
        await account.signIn(
          email: status.email,
          password: value,
          deviceName: accountDeviceName(account.platform),
        );
        ref.invalidate(engineAccountStatusProvider);
        opened = true;
      } else if (usePassword) {
        opened = await account.unlockWithPassword(value);
      } else if (signedIn) {
        opened = await account.unlockWithRecoveryKey(value);
      } else {
        await ref
            .read(vaultGateControllerProvider.notifier)
            .reopenWithRecoveryKey(value);
        opened = true;
      }
      if (!mounted) return;
      if (!opened) {
        setState(() {
          _busy = false;
          _forgotField.clear();
          _error = "That password isn't right. Try again.";
        });
        return;
      }
      await controller.clearAfterRecovery();
    } on Object catch (error) {
      final code = error is FfiException ? error.code : null;
      debugPrint(
        '[AppLockScreen] forgot check failed: ${code ?? error.runtimeType}',
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _forgotField.clear();
        _error = switch (code) {
          'password_wrong' ||
          'invalid_credentials' => "That password isn't right. Try again.",
          _ when usePassword => "Couldn't check your password. Try again.",
          'network_error' => "Couldn't check your recovery key. Try again.",
          'session_ended' =>
            "Your session ended, so your recovery key can't be checked. "
                'Unlock Syncter another way, then sign in again.',
          // The web build has no vault that the key could open.
          'UNSUPPORTED_PLATFORM' =>
            "Nobody is signed in here, so your recovery key can't be checked. "
                "Clear this site's data in your browser to start again.",
          _ => "That recovery key isn't right. Try again.",
        };
      });
    }
  }

  Future<EngineAccountStatus> _status() async {
    try {
      return await ref.read(engineAccountStatusProvider.future);
    } on Object {
      return const EngineAccountStatus(
        vaultOpen: false,
        signedIn: false,
        email: '',
        emailVerified: false,
        bundleOpen: false,
        setupPending: false,
        mfaPending: false,
        recoveryKeyUnconfirmed: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockControllerProvider);
    final mode = lock.mode;
    if (_forgot) return _forgotView();
    final biometric = mode == AppLockMode.biometric;
    final wait = lock.tries.waitAt(DateTime.now());
    if (wait != null) {
      _waitTick ??= Timer(const Duration(seconds: 1), () {
        _waitTick = null;
        if (mounted) setState(() {});
      });
    }
    final error = wait == null ? _error : _waitText(wait);
    return ToneGateScaffold(
      title: 'Syncter is locked',
      subtitle: 'Unlock to see your backups and settings.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (lock.unreadable) ...[
            const ToneErrorNote(
              "Your app lock couldn't be read on this device.",
              size: 13,
            ),
            const SizedBox(height: 16),
          ] else if (!biometric) ...[
            _SecretField(
              controller: _secret,
              fieldKey: AppLockKeys.secret,
              pin: mode == AppLockMode.pin,
              label: mode == AppLockMode.pin ? 'PIN' : 'Password',
              errorText: error,
              onSubmitted: _unlockWithSecret,
            ),
            const SizedBox(height: 24),
          ] else if (error != null) ...[
            ToneErrorNote(error, size: 13),
            const SizedBox(height: 16),
          ],
          ToneButton(
            key: AppLockKeys.unlock,
            label: lock.unreadable ? 'Try again' : 'Unlock',
            expand: true,
            loading: _busy,
            onPressed: _busy || (wait != null && !biometric)
                ? null
                : lock.unreadable
                ? _reload
                : (biometric ? _unlockWithBiometrics : _unlockWithSecret),
          ),
          if (lock.unreadable || !biometric || _error != null) ...[
            const SizedBox(height: 12),
            ToneLink(
              key: AppLockKeys.forgot,
              label: lock.unreadable || biometric
                  ? 'Use your recovery key or sign in'
                  : 'Forgot PIN?',
              centered: true,
              onTap: _busy ? null : _openForgot,
            ),
          ],
        ],
      ),
    );
  }

  /// Replaces the PIN or app password: the account password when signed in,
  /// else the recovery key.
  Widget _forgotView() {
    final status = ref.watch(engineAccountStatusProvider).asData?.value;
    final usePassword =
        (status?.signedIn ?? false) && (status?.hasPassword ?? true);
    final lock = ref.watch(appLockControllerProvider);
    return ToneGateScaffold(
      title: lock.unreadable || lock.mode == AppLockMode.biometric
          ? 'Unlock another way'
          : 'Forgot PIN?',
      subtitle: usePassword
          ? 'Enter your account password. The app lock is then off until you set a new one.'
          : 'Enter your recovery key. The app lock is then off until you set a new one.',
      onBack: _busy ? null : _closeForgot,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: AppLockKeys.forgotField,
            controller: _forgotField,
            label: usePassword ? 'Account password' : 'Recovery key',
            obscureText: true,
            autofocus: true,
            errorText: _error,
            onFieldSubmitted: (_) => _forgotContinue(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: AppLockKeys.forgotContinue,
            label: 'Continue',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _forgotContinue,
          ),
          const SizedBox(height: 12),
          ToneLink(
            key: AppLockKeys.forgotBack,
            label: 'Back to the lock',
            centered: true,
            onTap: _busy ? null : _closeForgot,
          ),
        ],
      ),
    );
  }
}

String _wrongSecretText(AppLockState lock) {
  final wait = lock.tries.waitAt(DateTime.now());
  if (wait != null) return _waitText(wait);
  return lock.mode == AppLockMode.pin
      ? "That PIN isn't right. Try again."
      : "That password isn't right. Try again.";
}

String _waitText(Duration wait) {
  final seconds = (wait.inMilliseconds / 1000).ceil();
  final time = seconds == 1
      ? '1 second'
      : seconds <= 60
      ? '$seconds seconds'
      : '${(seconds / 60).ceil()} minutes';
  return 'Too many tries. Try again in $time.';
}

/// A PIN or app password field. A PIN shows six dots; the keyboard types in
/// the same field.
class _SecretField extends StatelessWidget {
  const _SecretField({
    required this.controller,
    required this.fieldKey,
    required this.pin,
    required this.label,
    required this.onSubmitted,
    this.errorText,
  });

  final TextEditingController controller;
  final ValueKey<String> fieldKey;
  final bool pin;
  final String label;
  final String? errorText;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    if (!pin) {
      return ToneField(
        fieldKey: fieldKey,
        controller: controller,
        label: label,
        obscureText: true,
        autofocus: true,
        errorText: errorText,
        onFieldSubmitted: (_) => onSubmitted(),
      );
    }
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final typed = value.text.length;
            return Stack(
              alignment: Alignment.center,
              children: [
                Row(
                  children: [
                    for (var i = 0; i < 6; i++)
                      Expanded(
                        child: Container(
                          height: 52,
                          margin: EdgeInsets.only(left: i == 0 ? 0 : 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: i == typed && errorText == null
                                  ? mono.ink
                                  : mono.line,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: i < typed
                              ? Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: mono.ink,
                                    shape: BoxShape.circle,
                                  ),
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
                // Invisible so the keyboard opens from the dots; it still takes
                // the digits.
                Positioned.fill(
                  child: Opacity(
                    opacity: 0,
                    child: TextField(
                      key: fieldKey,
                      controller: controller,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      obscureText: true,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        counterText: '',
                        border: InputBorder.none,
                      ),
                      onSubmitted: (_) => onSubmitted(),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        if (errorText != null) ...[
          const SizedBox(height: 12),
          ToneErrorNote(errorText!, size: 13),
        ],
      ],
    );
  }
}

/// The App lock settings: Off, Biometrics, App PIN, App password and the
/// auto-lock time.
class AppLockSettingsScreen extends ConsumerStatefulWidget {
  const AppLockSettingsScreen({super.key});

  @override
  ConsumerState<AppLockSettingsScreen> createState() =>
      _AppLockSettingsScreenState();
}

class _AppLockSettingsScreenState extends ConsumerState<AppLockSettingsScreen> {
  String? _error;

  /// Asks for the current lock before it is turned off or changed. False when
  /// the person does not pass.
  Future<bool> _confirmCurrent() async {
    final passed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) =>
            _ConfirmLockScreen(mode: ref.read(appLockControllerProvider).mode),
      ),
    );
    return passed == true;
  }

  /// Runs a change of the lock. A key store can refuse it: a locked keyring on
  /// Linux, for example.
  Future<void> _save(Future<void> Function() change) async {
    setState(() => _error = null);
    try {
      await change();
    } on Object catch (error) {
      debugPrint('[AppLockSettings] not saved: ${error.runtimeType}');
      if (mounted) setState(() => _error = _notSaved);
    }
  }

  Future<void> _turnOff() async {
    if (!await _confirmCurrent() || !mounted) return;
    await _save(ref.read(appLockControllerProvider.notifier).turnOff);
  }

  Future<void> _turnOn(AppLockMode mode) async {
    final controller = ref.read(appLockControllerProvider.notifier);
    setState(() => _error = null);
    if (ref.read(appLockControllerProvider).mode != AppLockMode.off) {
      if (!await _confirmCurrent() || !mounted) return;
    }
    if (mode == AppLockMode.biometric) {
      final passed = await ref
          .read(appLockBiometricsProvider)
          .authenticate('Turn on the app lock');
      if (!mounted) return;
      if (!passed) {
        setState(() => _error = "Couldn't check your biometrics. Try again.");
        return;
      }
      await _save(() => controller.turnOn(mode));
      return;
    }
    if (mode == AppLockMode.pin) {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const _PinSetupScreen()),
      );
      return;
    }
    if (mode == AppLockMode.password) {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const _PasswordSetupScreen()),
      );
    }
  }

  Future<void> _pickAutoLock() async {
    final current = ref.read(appLockControllerProvider).autoLock;
    final picked = await showToneSheet<AppLockAutoLock>(
      context,
      title: 'Auto-lock',
      subtitle: 'Time before Syncter locks again.',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final option in AppLockAutoLock.values)
            ToneListRow(
              title: _autoLockLabel(option),
              trailing: option == current
                  ? const Icon(Icons.check, size: 18)
                  : null,
              trailingChevron: false,
              onTap: () => Navigator.of(sheetContext).pop(option),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final controller = ref.read(appLockControllerProvider.notifier);
    await _save(() => controller.setAutoLock(picked));
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockControllerProvider);
    final mode = lock.mode;
    return ToneGateScaffold(
      title: 'App lock',
      subtitle: "Lock Syncter's screens on this device. Backups keep running while it's locked.",
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      desktopTitleSize: 30,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneGroup(
            children: [
              _option(
                key: AppLockKeys.off,
                title: 'Off',
                subtitle: 'Default. Syncter opens with no prompt.',
                selected: mode == AppLockMode.off,
                onTap: _turnOff,
              ),
              if (lock.biometricsAvailable)
                _option(
                  key: AppLockKeys.biometric,
                  title: 'Biometrics',
                  subtitle: 'Face, fingerprint or Touch ID',
                  selected: mode == AppLockMode.biometric,
                  onTap: () => _turnOn(AppLockMode.biometric),
                ),
              _option(
                key: AppLockKeys.pinOption,
                title: 'App PIN',
                subtitle: 'A PIN for Syncter only',
                selected: mode == AppLockMode.pin,
                onTap: () => _turnOn(AppLockMode.pin),
              ),
              _option(
                key: AppLockKeys.passwordOption,
                title: 'App password',
                subtitle: 'A password for Syncter only',
                selected: mode == AppLockMode.password,
                onTap: () => _turnOn(AppLockMode.password),
              ),
            ],
          ),
          if (mode != AppLockMode.off) ...[
            const SizedBox(height: 16),
            ToneGroup(
              children: [
                ToneListRow(
                  key: AppLockKeys.autoLock,
                  title: 'Auto-lock',
                  subtitle: _autoLockLabel(lock.autoLock),
                  onTap: _pickAutoLock,
                ),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
        ],
      ),
    );
  }

  Widget _option({
    required ValueKey<String> key,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ToneListRow(
      key: key,
      title: title,
      subtitle: subtitle,
      trailingChevron: false,
      trailing: selected ? const Icon(Icons.check, size: 18) : null,
      onTap: selected ? null : onTap,
    );
  }
}

String _autoLockLabel(AppLockAutoLock value) {
  return switch (value) {
    AppLockAutoLock.immediately => 'Immediately',
    AppLockAutoLock.oneMinute => 'After 1 minute',
    AppLockAutoLock.fiveMinutes => 'After 5 minutes',
    AppLockAutoLock.fifteenMinutes => 'After 15 minutes',
  };
}

/// Asks for the current PIN, app password or biometrics. Pops true when the
/// person passes; the lock stays as it is either way.
class _ConfirmLockScreen extends ConsumerStatefulWidget {
  const _ConfirmLockScreen({required this.mode});

  final AppLockMode mode;

  @override
  ConsumerState<_ConfirmLockScreen> createState() => _ConfirmLockScreenState();
}

class _ConfirmLockScreenState extends ConsumerState<_ConfirmLockScreen> {
  final _secret = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _secret.dispose();
    super.dispose();
  }

  Future<void> _checkSecret() async {
    if (_busy) return;
    final value = _secret.text;
    final pin = widget.mode == AppLockMode.pin;
    if (value.isEmpty) {
      setState(() {
        _error = pin
            ? 'Enter your PIN to continue.'
            : 'Enter your password to continue.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    var matches = false;
    String? error;
    try {
      matches = await ref
          .read(appLockControllerProvider.notifier)
          .verifySecret(value);
    } on Object catch (failure) {
      debugPrint('[AppLock] check failed: ${failure.runtimeType}');
      error = "Couldn't check that. Try again.";
    }
    if (!mounted) return;
    if (matches) {
      Navigator.of(context).pop(true);
      return;
    }
    _secret.clear();
    setState(() {
      _busy = false;
      _error = error ?? _wrongSecretText(ref.read(appLockControllerProvider));
    });
  }

  Future<void> _checkBiometrics() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final passed = await ref
        .read(appLockControllerProvider.notifier)
        .verifyBiometrics();
    if (!mounted) return;
    if (passed) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = "Couldn't check your biometrics. Try again.";
    });
  }

  @override
  Widget build(BuildContext context) {
    final biometric = widget.mode == AppLockMode.biometric;
    return ToneGateScaffold(
      title: "Confirm it's you",
      subtitle: 'Confirm with your current lock before you change it.',
      onBack: () => Navigator.of(context).pop(false),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (biometric) ...[
            if (_error != null) ...[
              ToneErrorNote(_error!, size: 13),
              const SizedBox(height: 16),
            ],
            ToneButton(
              key: AppLockKeys.confirmBiometrics,
              label: 'Check biometrics',
              expand: true,
              loading: _busy,
              onPressed: _busy ? null : _checkBiometrics,
            ),
          ] else ...[
            _SecretField(
              controller: _secret,
              fieldKey: AppLockKeys.confirmField,
              pin: widget.mode == AppLockMode.pin,
              label: widget.mode == AppLockMode.pin ? 'PIN' : 'Password',
              errorText: _error,
              onSubmitted: _checkSecret,
            ),
            const SizedBox(height: 24),
            ToneButton(
              key: AppLockKeys.confirmContinue,
              label: 'Continue',
              expand: true,
              loading: _busy,
              onPressed: _busy ? null : _checkSecret,
            ),
          ],
        ],
      ),
    );
  }
}

/// Sets a 6-digit app PIN: entered twice, saved on the second entry.
class _PinSetupScreen extends ConsumerStatefulWidget {
  const _PinSetupScreen();

  @override
  ConsumerState<_PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends ConsumerState<_PinSetupScreen> {
  final _pin = TextEditingController();
  String? _first;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_busy) return;
    final value = _pin.text;
    if (value.length != 6) {
      setState(() => _error = 'Enter 6 digits.');
      return;
    }
    if (_first == null) {
      setState(() {
        _first = value;
        _error = null;
        _pin.clear();
      });
      return;
    }
    if (value != _first) {
      setState(() {
        _first = null;
        _error = "The PINs don't match. Start again.";
        _pin.clear();
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(appLockControllerProvider.notifier)
          .turnOn(AppLockMode.pin, secret: value);
    } on Object catch (error) {
      debugPrint('[AppLockSettings] PIN not saved: ${error.runtimeType}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _notSaved;
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final confirming = _first != null;
    return ToneGateScaffold(
      title: confirming ? 'Enter the PIN again' : 'Set an app PIN',
      subtitle: confirming
          ? 'Confirm the 6-digit PIN to save it.'
          : 'Six digits. You enter it to open Syncter on this device.',
      onBack: () => Navigator.of(context).maybePop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SecretField(
            controller: _pin,
            fieldKey: AppLockKeys.pin,
            pin: true,
            label: 'PIN',
            errorText: _error,
            onSubmitted: _next,
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: confirming ? AppLockKeys.save : null,
            label: confirming ? 'Save PIN' : 'Continue',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _next,
          ),
        ],
      ),
    );
  }
}

/// Sets an app password, entered twice.
class _PasswordSetupScreen extends ConsumerStatefulWidget {
  const _PasswordSetupScreen();

  @override
  ConsumerState<_PasswordSetupScreen> createState() =>
      _PasswordSetupScreenState();
}

class _PasswordSetupScreenState extends ConsumerState<_PasswordSetupScreen> {
  final _secret = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _secret.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final value = _secret.text;
    if (value.trim().length < 12) {
      setState(() => _error = 'Use at least 12 characters for your password.');
      return;
    }
    if (value != _confirm.text) {
      setState(() => _error = "The passwords don't match.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(appLockControllerProvider.notifier)
          .turnOn(AppLockMode.password, secret: value);
    } on Object catch (error) {
      debugPrint('[AppLockSettings] password not saved: ${error.runtimeType}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _notSaved;
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Set an app password',
      subtitle: 'At least 12 characters. You enter it to open Syncter on this device.',
      onBack: () => Navigator.of(context).maybePop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: AppLockKeys.secret,
            controller: _secret,
            label: 'Password',
            obscureText: true,
            autofocus: true,
            textInputAction: TextInputAction.next,
          ),
          TonePasswordStrength(controller: _secret),
          const SizedBox(height: 16),
          ToneField(
            fieldKey: AppLockKeys.confirm,
            controller: _confirm,
            label: 'Confirm password',
            obscureText: true,
            errorText: _error,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: AppLockKeys.save,
            label: 'Save password',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }
}

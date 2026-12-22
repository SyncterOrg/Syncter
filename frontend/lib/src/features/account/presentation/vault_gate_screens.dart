import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../settings/presentation/tone_form_widgets.dart';
import 'gate_ui.dart';

abstract final class VaultLockedKeys {
  static const tryAgain = ValueKey('vault.locked.try-again');
  static const useAccount = ValueKey('vault.locked.use-account');
  static const confirmUseAccount = ValueKey('vault.locked.use-account-confirm');
}

/// The vault exists but this device cannot open it. An old password vault
/// asks for its password once. A passwordless vault asks for its recovery key.
///
/// A vault made for an account has a recovery key nobody was shown, so the
/// person can also start again here and sign in; the old vault is kept.
class VaultLockedScreen extends ConsumerStatefulWidget {
  const VaultLockedScreen({super.key});

  @override
  ConsumerState<VaultLockedScreen> createState() => _VaultLockedScreenState();
}

class _VaultLockedScreenState extends ConsumerState<VaultLockedScreen> {
  final _secret = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _secret.dispose();
    super.dispose();
  }

  bool get _isPasswordVault =>
      ref.read(vaultGateControllerProvider.notifier).status?.isPasswordVault ??
      false;

  /// Opens the vault once more: the device's key store may answer now.
  Future<void> _tryAgain() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    await ref.read(vaultGateControllerProvider.notifier).start();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _useAccount() async {
    if (_busy) return;
    final confirmed = await showToneSheet<bool>(
      context,
      title: 'Sign in to your account instead?',
      subtitle:
          'Syncter starts again on this device. The old vault is kept, but '
          "backups that aren't in your account need its recovery key.",
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneButton(
            key: VaultLockedKeys.confirmUseAccount,
            label: 'Start again',
            expand: true,
            onPressed: () => Navigator.of(sheetContext).pop(true),
          ),
          const SizedBox(height: 8),
          ToneSheetGhostButton(
            label: 'Cancel',
            onPressed: () => Navigator.of(sheetContext).pop(false),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Moves the gate to the first-run screen, which replaces this one.
      await ref.read(vaultGateControllerProvider.notifier).setVaultAside();
    } on Object catch (error) {
      debugPrint('[VaultLockedScreen] not set aside: ${error.runtimeType}');
      if (!mounted) return;
      setState(() => _error = "Couldn't start again. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final value = _secret.text.trim();
    if (value.isEmpty) {
      setState(() => _error = 'Enter a value to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final notifier = ref.read(vaultGateControllerProvider.notifier);
    try {
      if (_isPasswordVault) {
        await notifier.convertPasswordVault(value);
      } else {
        await notifier.reopenWithRecoveryKey(value);
      }
    } on FfiException catch (error) {
      debugPrint('[VaultLockedScreen] open failed: ${error.code}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.code == 'recovery_key_wrong'
            ? "That recovery key doesn't match this vault."
            : "Couldn't open your vault. Check the value and try again.";
      });
    } on Object catch (error) {
      debugPrint('[VaultLockedScreen] open failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = "Couldn't open your vault. Try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final passwordVault = _isPasswordVault;
    final keyLost = ref.read(vaultGateControllerProvider.notifier).keyLost;
    return ToneGateScaffold(
      title: passwordVault ? 'Update your vault' : 'Open your vault',
      subtitle: passwordVault
          ? 'Enter your Syncter password once. Syncter then makes a recovery key.'
          : keyLost
          ? "This device doesn't have the key to your vault. Enter your recovery key."
          : "Syncter couldn't open your vault. Try again, or enter your recovery key.",
      wordmark: true,
      art: ToneIllustrationSubject.done,
      headerArt: ToneIllustrationSubject.done,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            label: passwordVault ? 'Syncter password' : 'Recovery key',
            controller: _secret,
            autofocus: true,
            obscureText: passwordVault,
            onFieldSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneButton(
            label: passwordVault ? 'Update vault' : 'Open vault',
            expand: true,
            onPressed: _busy ? null : _submit,
          ),
          if (!passwordVault && !keyLost) ...[
            const SizedBox(height: 12),
            ToneButton(
              key: VaultLockedKeys.tryAgain,
              label: 'Try again',
              kind: ToneButtonKind.secondary,
              expand: true,
              onPressed: _busy ? null : _tryAgain,
            ),
          ],
          const SizedBox(height: 20),
          ToneGateLink(
            key: VaultLockedKeys.useAccount,
            label: 'Sign in to your account instead',
            bottomGap: 0,
            onTap: _busy ? null : _useAccount,
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/passkey_vault_service.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../recovery/presentation/cloud_recovery_flow_screen.dart';
import 'vault_errors.dart';
import 'vault_keys.dart';
import 'vault_message.dart';
import 'vault_password_field.dart';

/// Locked vault: unlock with the account password or, if one was set up, a
/// recovery code.
class VaultUnlockScreen extends ConsumerStatefulWidget {
  const VaultUnlockScreen({super.key});

  @override
  ConsumerState<VaultUnlockScreen> createState() => _VaultUnlockScreenState();
}

class _VaultUnlockScreenState extends ConsumerState<VaultUnlockScreen> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();
  final _codeController = TextEditingController();
  bool _recoveryMode = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _setRecoveryMode(bool recovery) {
    if (_busy) return;
    _formKey.currentState?.reset();
    setState(() {
      _recoveryMode = recovery;
      _error = null;
    });
  }

  Future<void> _unlockWithPasskey() async {
    if (_busy) return;
    final passkey = ref.read(vaultServiceProvider).passkey;
    if (passkey == null) {
      setState(() => _error = 'No passkey is configured for this vault.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final secret = await ref
          .read(passkeyVaultServiceProvider)
          .authenticate(passkey);
      await ref
          .read(vaultGateControllerProvider.notifier)
          .unlockWithPasskeySecret(secret);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is PasskeyUnsupported
            ? error.message
            : 'The passkey could not unlock this vault. Use your password or '
                  'recovery code.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy) return;

    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() => _busy = true);
    final controller = ref.read(vaultGateControllerProvider.notifier);

    try {
      if (_recoveryMode) {
        await controller.unlockWithRecovery(_codeController.text.trim());
      } else {
        await controller.unlock(_passwordController.text);
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = vaultUnlockErrorCopy(error, recovery: _recoveryMode);
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 400,
      vertical: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const QuietWordmark(),
          const SizedBox(height: 52),
          Text('Unlock your backups', style: context.quietDisplay),
          const SizedBox(height: 10),
          Text(
            _recoveryMode
                ? 'Enter the recovery code you saved.'
                : 'Enter your account password.',
            style: context.quietBodySm.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 36),
          Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_recoveryMode)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const QuietFieldLabel('Recovery code'),
                      const SizedBox(height: 8),
                      TextFormField(
                        key: VaultKeys.unlockRecoveryCode,
                        controller: _codeController,
                        enabled: !_busy,
                        autofocus: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        textCapitalization: TextCapitalization.characters,
                        style: context.quietBody.copyWith(
                          fontSize: 14,
                          fontFamily: 'JetBrains Mono',
                          letterSpacing: 0.4,
                          color: context.quietInk,
                        ),
                        decoration: const InputDecoration(),
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _submit(),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Enter your recovery code.';
                          }
                          return null;
                        },
                      ),
                    ],
                  )
                else
                  VaultPasswordField(
                    fieldKey: VaultKeys.unlockPassword,
                    controller: _passwordController,
                    label: 'Password',
                    autofocus: true,
                    enabled: !_busy,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.password],
                    validator: (value) {
                      if (value == null || value.isEmpty) {
                        return 'Enter your password.';
                      }
                      return null;
                    },
                    onFieldSubmitted: (_) => _submit(),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  VaultMessage(message: _error!, isError: true),
                ],
                const SizedBox(height: 24),
                QuietPrimaryButton(
                  key: _recoveryMode
                      ? VaultKeys.unlockRecoverySubmit
                      : VaultKeys.unlockSubmit,
                  label: _recoveryMode ? 'Unlock with recovery code' : 'Unlock',
                  busy: _busy,
                  onPressed: _submit,
                ),
                const SizedBox(height: 10),
                if (ref.watch(vaultServiceProvider).hasPasskey)
                  QuietLink(
                    label: 'Use passkey',
                    onTap: _busy ? null : _unlockWithPasskey,
                  ),
                QuietLink(
                  key: _recoveryMode
                      ? VaultKeys.unlockUsePassword
                      : VaultKeys.unlockUseRecovery,
                  label: _recoveryMode ? 'Use password' : 'Use recovery code',
                  onTap: _busy ? null : () => _setRecoveryMode(!_recoveryMode),
                ),
                QuietLink(
                  label: 'Use Cloud Recovery',
                  onTap: _busy
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const CloudRecoveryFlowScreen(),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

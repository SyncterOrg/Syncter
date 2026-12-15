import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_text.dart';
import 'gate_ui.dart';
import 'passkey_vault_setup_screen.dart';
import 'vault_errors.dart';
import 'vault_keys.dart';
import 'vault_message.dart';
import 'vault_password_field.dart';
import 'vault_recovery_kit_screen.dart';
import 'vault_restore_screen.dart';

/// First run: choose the one password that unlocks every backup on this
/// device.
class VaultCreateScreen extends ConsumerStatefulWidget {
  const VaultCreateScreen({super.key});

  @override
  ConsumerState<VaultCreateScreen> createState() => _VaultCreateScreenState();
}

class _VaultCreateScreenState extends ConsumerState<VaultCreateScreen> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _withRecovery = false;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) {
      return 'Enter a password.';
    }
    if (value.trim().length < 12) {
      return 'Use at least 12 characters.';
    }
    return null;
  }

  String? _validateConfirmation(String? value) {
    if (value == null || value.isEmpty) {
      return 'Confirm your password.';
    }
    if (value != _passwordController.text) {
      return "Passwords don't match.";
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting) return;

    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final navigator = Navigator.of(context);
    final controller = ref.read(vaultGateControllerProvider.notifier);
    setState(() => _submitting = true);

    try {
      final recoveryCode = await controller.createAccount(
        password: _passwordController.text,
        withRecovery: _withRecovery,
      );
      if (recoveryCode != null) {
        // The gate flips to unlocked as soon as the vault exists, so the kit
        // is pushed onto the root navigator and sits above the app.
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => VaultRecoveryKitScreen(code: recoveryCode),
            ),
          ),
        );
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = vaultCreateErrorCopy(error));
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Create your Syncter password',
      subtitle: 'One password unlocks all your backups on this device.',
      wordmark: true,
      art: ToneIllustrationSubject.first,
      headerArt: ToneIllustrationSubject.first,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Form(
            key: _formKey,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VaultPasswordField(
                  fieldKey: VaultKeys.createPassword,
                  controller: _passwordController,
                  enabled: !_submitting,
                  helper: 'At least 12 characters.',
                  autofillHints: const [AutofillHints.newPassword],
                  validator: _validatePassword,
                ),
                const SizedBox(height: 14),
                VaultPasswordField(
                  fieldKey: VaultKeys.createConfirm,
                  controller: _confirmController,
                  label: 'Confirm password',
                  enabled: !_submitting,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.newPassword],
                  validator: _validateConfirmation,
                  onFieldSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 18),
                ToneCheckboxRow(
                  value: _withRecovery,
                  checkboxKey: VaultKeys.createRecovery,
                  label: 'Add a recovery code (optional)',
                  subtitle: 'You can add one later.',
                  onChanged: _submitting
                      ? (_) {}
                      : (value) => setState(() => _withRecovery = value),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  VaultMessage(message: _error!, isError: true),
                ],
                const SizedBox(height: 16),
                QuietPrimaryButton(
                  key: VaultKeys.createSubmit,
                  // A local password, not an account: "account" means
                  // Sign in to sync elsewhere in the app.
                  label: 'Create password',
                  busy: _submitting,
                  onPressed: _submit,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (!_withRecovery) ...[
            const ToneHint(
              "No recovery code? You can still use your password. We can't "
              'reset it.',
            ),
            const SizedBox(height: 4),
          ],
          ToneLink(
            fontWeight: FontWeight.w500,
            label: 'Use a passkey instead',
            chevron: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const PasskeyVaultSetupScreen(),
              ),
            ),
          ),
          ToneLink(
            fontWeight: FontWeight.w500,
            label: 'I already use Syncter on another device',
            chevron: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const VaultRestoreScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

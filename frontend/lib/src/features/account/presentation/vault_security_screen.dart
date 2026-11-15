import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../recovery/data/recovery_providers.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import 'vault_errors.dart';
import 'vault_keys.dart';
import 'vault_message.dart';
import 'vault_password_field.dart';
import 'vault_recovery_kit_screen.dart';
import '../../../core/vault/passkey_vault_service.dart';

/// Vault administration: status, password change, recovery code and locking.
///
/// This screen is intentionally not linked from settings yet; it is ready for
/// the settings shell to route to when the entry point lands.
class VaultSecurityScreen extends ConsumerStatefulWidget {
  const VaultSecurityScreen({super.key});

  @override
  ConsumerState<VaultSecurityScreen> createState() =>
      _VaultSecurityScreenState();
}

class _VaultSecurityScreenState extends ConsumerState<VaultSecurityScreen> {
  final _formKey = GlobalKey<FormState>();
  final _newPasswordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _changingPassword = false;
  bool _recoveryBusy = false;
  bool _passkeyBusy = false;
  bool _backgroundUnlock = false;
  String? _passwordMessage;
  String? _passwordError;
  String? _recoveryError;
  String? _passkeyError;

  bool get _busy => _changingPassword || _recoveryBusy || _passkeyBusy;

  @override
  void initState() {
    super.initState();
    _loadBackgroundUnlock();
  }

  Future<void> _loadBackgroundUnlock() async {
    final enabled = await ref
        .read(vaultServiceProvider)
        .backgroundUnlockEnabled();
    if (mounted) setState(() => _backgroundUnlock = enabled);
  }

  Future<void> _toggleBackgroundUnlock(bool value) async {
    try {
      final vault = ref.read(vaultServiceProvider);
      if (value) {
        await vault.enableBackgroundUnlock();
      } else {
        await vault.disableBackgroundUnlock();
      }
      await _loadBackgroundUnlock();
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _passkeyError = uiErrorMessage(
          error,
          fallback: 'The background sync key could not be changed. Try again.',
        ),
      );
    }
  }

  @override
  void dispose() {
    _newPasswordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  String? _validateNewPassword(String? value) {
    if (value == null || value.isEmpty) {
      return 'Enter a new password.';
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
    if (value != _newPasswordController.text) {
      return "Passwords don't match.";
    }
    return null;
  }

  Future<void> _changePassword() async {
    if (_busy) return;

    setState(() {
      _passwordMessage = null;
      _passwordError = null;
    });
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() => _changingPassword = true);
    try {
      await ref
          .read(vaultGateControllerProvider.notifier)
          .changePassword(_newPasswordController.text);
      if (!mounted) return;
      _formKey.currentState?.reset();
      setState(() => _passwordMessage = 'Password changed.');
      unawaited(_syncVault());
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _passwordError = vaultPasswordChangeErrorCopy(error));
    } finally {
      if (mounted) {
        setState(() => _changingPassword = false);
      }
    }
  }

  Future<void> _enableRecovery() async {
    if (_busy) return;

    final navigator = Navigator.of(context);
    setState(() {
      _recoveryBusy = true;
      _recoveryError = null;
    });

    try {
      final code = await ref
          .read(vaultGateControllerProvider.notifier)
          .enableRecovery();
      if (!mounted) return;
      setState(() => _recoveryBusy = false);
      unawaited(_syncVault());
      if (code != null) {
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => VaultRecoveryKitScreen(code: code),
            ),
          ),
        );
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _recoveryBusy = false;
        _recoveryError = vaultRecoveryErrorCopy(error, enabling: true);
      });
    }
  }

  Future<void> _addPasskey() async {
    if (_passkeyBusy) return;
    setState(() {
      _passkeyBusy = true;
      _passkeyError = null;
    });
    try {
      final service = ref.read(passkeyVaultServiceProvider);
      final registration = await service.create(rpId: service.defaultRpId);
      await ref
          .read(vaultGateControllerProvider.notifier)
          .addPasskey(
            credentialId: registration.credentialId,
            rpId: registration.rpId,
            prfSalt: registration.prfSalt,
            secret: registration.secret,
          );
      if (!mounted) return;
      setState(() => _passkeyBusy = false);
      unawaited(_syncVault());
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _passkeyBusy = false;
        _passkeyError = error is PasskeyUnsupported
            ? error.message
            : 'The passkey could not be added. Check the platform passkey '
                  'domain configuration.';
      });
    }
  }

  Future<void> _removePasskey() async {
    if (_passkeyBusy) return;
    setState(() {
      _passkeyBusy = true;
      _passkeyError = null;
    });
    try {
      await ref.read(vaultGateControllerProvider.notifier).removePasskey();
      if (!mounted) return;
      setState(() => _passkeyBusy = false);
      unawaited(_syncVault());
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _passkeyBusy = false;
        _passkeyError = uiErrorMessage(
          error,
          fallback: 'The passkey could not be removed. Try again.',
        );
      });
    }
  }

  Future<void> _confirmDisableRecovery() async {
    if (_busy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove recovery code?'),
        content: const Text(
          'After this, only your account password can unlock your backups. '
          "Syncter can't reset it.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: VaultKeys.securityConfirmRemove,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _recoveryBusy = true;
      _recoveryError = null;
    });
    try {
      await ref.read(vaultGateControllerProvider.notifier).disableRecovery();
      if (!mounted) return;
      setState(() => _recoveryBusy = false);
      unawaited(_syncVault());
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _recoveryBusy = false;
        _recoveryError = vaultRecoveryErrorCopy(error, enabling: false);
      });
    }
  }

  Future<void> _syncVault() async {
    final vault = ref.read(vaultServiceProvider);
    final record = vault.currentRecord;
    if (!vault.isUnlocked || record == null) return;
    try {
      await ref.read(vaultSyncServiceProvider).upload(record);
    } on Object {
      // The local vault is authoritative; upload retries on next sign-in.
    }
  }

  void _lock() {
    if (_busy) return;
    final navigator = Navigator.of(context);
    ref.read(vaultGateControllerProvider.notifier).lock();
    // If this screen was pushed, drop back to the gate's unlock view.
    navigator.popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final gateState = ref.watch(vaultGateControllerProvider);
    final vaultController = ref.read(vaultGateControllerProvider.notifier);
    final hasRecovery = vaultController.hasRecovery;
    final hasPasskey = vaultController.hasPasskey;
    final passkeyOnly = vaultController.passkeyOnly;
    final unlocked = gateState == VaultGateState.unlocked;
    final canPop = Navigator.of(context).canPop();
    final busy = _busy;

    final status = switch (gateState) {
      VaultGateState.uninitialized => 'Not set up',
      VaultGateState.locked => 'Locked',
      VaultGateState.unlocked => 'Unlocked',
    };

    final recoveryAction = hasRecovery
        ? _confirmDisableRecovery
        : _enableRecovery;

    return QuietPage(
      maxWidth: 560,
      vertical: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Account password',
            subtitle: 'One password protects every backup on this device.',
            onBack: canPop ? () => Navigator.of(context).maybePop() : null,
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Vault'),
          QuietRow(
            title: status,
            subtitle: unlocked
                ? 'Ready to back up and restore.'
                : 'Unlock your backups to manage them.',
            leading: QuietGlyph('lock', size: 18, color: context.quietMuted),
            trailingChevron: false,
          ),
          QuietRow(
            title: 'Recovery code',
            subtitle: hasRecovery
                ? 'Set up. Keep it somewhere safe.'
                : 'Not set up. You can add one anytime.',
            leading: QuietGlyph('key', size: 18, color: context.quietMuted),
            trailing: QuietLink(
              key: VaultKeys.securityRecoveryAction,
              label: hasRecovery ? 'Remove' : 'Add',
              onTap: unlocked && !busy ? recoveryAction : null,
            ),
            trailingChevron: false,
          ),
          QuietRow(
            title: 'Passkey',
            subtitle: hasPasskey
                ? (passkeyOnly
                      ? 'This vault unlocks only with a passkey. Set a password '
                            'before removing it.'
                      : 'This device can unlock with its passkey.')
                : 'Not set up. Add a passkey for this device.',
            leading: QuietGlyph('key', size: 18, color: context.quietMuted),
            trailing: QuietLink(
              key: VaultKeys.securityPasskeyAction,
              label: hasPasskey ? 'Remove' : 'Add',
              onTap: unlocked && !busy && !passkeyOnly
                  ? (hasPasskey ? _removePasskey : _addPasskey)
                  : null,
            ),
            trailingChevron: false,
          ),
          QuietRow(
            title: 'Background sync key',
            subtitle: _backgroundUnlock
                ? 'Stored in Keychain/Keystore. Best-effort background sync.'
                : 'Off. Background sync cannot decrypt backups.',
            leading: QuietGlyph('key', size: 18, color: context.quietMuted),
            trailing: Switch(
              value: _backgroundUnlock,
              onChanged: unlocked && !busy ? _toggleBackgroundUnlock : null,
            ),
            trailingChevron: false,
          ),
          QuietRow(
            title: 'Lock now',
            subtitle: 'Return to the unlock screen.',
            leading: QuietGlyph('lock', size: 18, color: context.quietMuted),
            trailing: QuietLink(
              key: VaultKeys.securityLock,
              label: 'Lock',
              onTap: unlocked && !busy ? _lock : null,
            ),
            trailingChevron: false,
          ),
          if (_recoveryError != null) ...[
            const SizedBox(height: 12),
            VaultMessage(message: _recoveryError!, isError: true),
          ],
          if (_passkeyError != null) ...[
            const SizedBox(height: 12),
            VaultMessage(message: _passkeyError!, isError: true),
          ],
          const SizedBox(height: 44),
          const QuietSectionLabel('Change password'),
          const SizedBox(height: 12),
          Form(
            key: _formKey,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VaultPasswordField(
                  fieldKey: VaultKeys.securityNewPassword,
                  controller: _newPasswordController,
                  label: 'New password',
                  helper: 'At least 12 characters.',
                  enabled: unlocked && !busy,
                  autofillHints: const [AutofillHints.newPassword],
                  validator: _validateNewPassword,
                ),
                const SizedBox(height: 20),
                VaultPasswordField(
                  fieldKey: VaultKeys.securityConfirmPassword,
                  controller: _confirmController,
                  label: 'Confirm new password',
                  enabled: unlocked && !busy,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.newPassword],
                  validator: _validateConfirmation,
                  onFieldSubmitted: (_) => _changePassword(),
                ),
                if (_passwordError != null) ...[
                  const SizedBox(height: 16),
                  VaultMessage(message: _passwordError!, isError: true),
                ],
                if (_passwordMessage != null) ...[
                  const SizedBox(height: 16),
                  VaultMessage(message: _passwordMessage!),
                ],
                const SizedBox(height: 24),
                QuietPrimaryButton(
                  key: VaultKeys.securityChangePassword,
                  label: 'Change password',
                  busy: _changingPassword,
                  onPressed: unlocked && !busy ? _changePassword : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

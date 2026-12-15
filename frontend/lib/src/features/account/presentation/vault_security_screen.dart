import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/vault/passkey_vault_service.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/vault/vault_service.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle.dart';
import '../../recovery/data/recovery_providers.dart';
import '../../recovery/data/vault_sync_service.dart';
import 'vault_errors.dart';
import 'vault_keys.dart';
import 'vault_message.dart';
import 'vault_recovery_kit_screen.dart';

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
  final _newPasswordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _recoveryBusy = false;
  bool _passkeyBusy = false;
  bool _backgroundUnlock = false;
  bool _recoveryRemovedPending = false;
  String? _passwordMessage;
  String? _passwordError;
  String? _recoveryError;
  String? _passkeyError;

  bool get _busy => _recoveryBusy || _passkeyBusy || _recoveryRemovedPending;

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

  Future<void> _openChangePasswordSheet() async {
    if (_busy) return;
    _newPasswordController.clear();
    _confirmController.clear();
    _passwordMessage = null;
    _passwordError = null;

    final unlocked =
        ref.read(vaultGateControllerProvider) == VaultGateState.unlocked;
    var obscureNew = true;
    var obscureConfirm = true;
    var busy = false;
    String? newError;
    String? confirmError;
    String? sheetError;
    String? sheetMessage;

    await showToneSheet<void>(
      context,
      title: 'Change password',
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          Future<void> submit() async {
            if (busy) return;
            final newValue = (_validateNewPassword(
              _newPasswordController.text,
            ));
            final confirmValue = (_validateConfirmation(
              _confirmController.text,
            ));
            setSheetState(() {
              newError = newValue;
              confirmError = confirmValue;
            });
            if (newValue != null || confirmValue != null) return;
            setSheetState(() {
              busy = true;
              sheetError = null;
              sheetMessage = null;
            });
            try {
              await ref
                  .read(vaultGateControllerProvider.notifier)
                  .changePassword(_newPasswordController.text);
              if (!mounted) return;
              _newPasswordController.clear();
              _confirmController.clear();
              setSheetState(() {
                busy = false;
                sheetMessage = 'Password changed.';
              });
              unawaited(_syncVault());
            } on Object catch (error) {
              if (!mounted) return;
              setSheetState(() {
                busy = false;
                sheetError = vaultPasswordChangeErrorCopy(error);
              });
            }
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ToneField(
                controller: _newPasswordController,
                fieldKey: VaultKeys.securityNewPassword,
                label: 'New password',
                note: 'At least 12 characters.',
                errorText: newError,
                obscureText: obscureNew,
                enabled: unlocked && !busy,
                autofillHints: const [AutofillHints.newPassword],
                textInputAction: TextInputAction.next,
                trailing: IconButton(
                  tooltip: obscureNew ? 'Show password' : 'Hide password',
                  onPressed: () =>
                      setSheetState(() => obscureNew = !obscureNew),
                  icon: QuietGlyph(
                    'eye',
                    size: 18,
                    color: sheetContext.mono.muted,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ToneField(
                controller: _confirmController,
                fieldKey: VaultKeys.securityConfirmPassword,
                label: 'Confirm new password',
                errorText: confirmError,
                obscureText: obscureConfirm,
                enabled: unlocked && !busy,
                autofillHints: const [AutofillHints.newPassword],
                textInputAction: TextInputAction.done,
                trailing: IconButton(
                  tooltip: obscureConfirm ? 'Show password' : 'Hide password',
                  onPressed: () =>
                      setSheetState(() => obscureConfirm = !obscureConfirm),
                  icon: QuietGlyph(
                    'eye',
                    size: 18,
                    color: sheetContext.mono.muted,
                  ),
                ),
                onFieldSubmitted: (_) => submit(),
              ),
              if (sheetError != null) ...[
                const SizedBox(height: 12),
                VaultMessage(message: sheetError!, isError: true),
              ],
              if (sheetMessage != null) ...[
                const SizedBox(height: 12),
                VaultMessage(message: sheetMessage!),
              ],
              const SizedBox(height: 20),
              ToneButton(
                key: VaultKeys.securityChangePassword,
                label: 'Change password',
                loading: busy,
                expand: true,
                onPressed: unlocked ? submit : null,
              ),
              const SizedBox(height: 8),
              ToneButton(
                label: 'Cancel',
                kind: ToneButtonKind.quiet,
                expand: true,
                onPressed: busy ? null : () => Navigator.of(sheetContext).pop(),
              ),
            ],
          );
        },
      ),
    );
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

  void _removeRecoveryWithUndo() {
    if (_busy) return;
    final disableRecovery = ref
        .read(vaultGateControllerProvider.notifier)
        .disableRecovery;
    final vault = ref.read(vaultServiceProvider);
    final syncService = ref.read(vaultSyncServiceProvider);
    setState(() {
      _recoveryRemovedPending = true;
      _recoveryError = null;
    });
    unawaited(
      showUndoToast(
        context,
        message: 'Recovery code removed',
        icon: 'trash',
        duration: const Duration(seconds: 5),
        onCommit: () => unawaited(
          _commitRemoveRecovery(
            disableRecovery: disableRecovery,
            vault: vault,
            syncService: syncService,
          ),
        ),
        onUndo: () {
          if (mounted) setState(() => _recoveryRemovedPending = false);
        },
      ),
    );
  }

  Future<void> _commitRemoveRecovery({
    required Future<void> Function() disableRecovery,
    required VaultService vault,
    required VaultSyncService syncService,
  }) async {
    if (mounted) {
      setState(() {
        _recoveryBusy = true;
        _recoveryError = null;
      });
    }
    try {
      await disableRecovery();
      if (mounted) {
        setState(() {
          _recoveryBusy = false;
          _recoveryRemovedPending = false;
        });
      }
      unawaited(_syncVaultRecord(vault, syncService));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _recoveryBusy = false;
        _recoveryRemovedPending = false;
        _recoveryError = vaultRecoveryErrorCopy(error, enabling: false);
      });
    }
  }

  Future<void> _syncVault() async {
    final vault = ref.read(vaultServiceProvider);
    final syncService = ref.read(vaultSyncServiceProvider);
    await _syncVaultRecord(vault, syncService);
  }

  Future<void> _syncVaultRecord(
    VaultService vault,
    VaultSyncService syncService,
  ) async {
    final record = vault.currentRecord;
    if (!vault.isUnlocked || record == null) return;
    try {
      await syncService.upload(record);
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
    final effectiveHasRecovery = hasRecovery && !_recoveryRemovedPending;

    final status = switch (gateState) {
      VaultGateState.uninitialized => 'Not set up',
      VaultGateState.locked => 'Locked',
      VaultGateState.unlocked => 'Unlocked',
    };

    final recoveryAction = effectiveHasRecovery
        ? _removeRecoveryWithUndo
        : _enableRecovery;

    return QuietPage(
      maxWidth: 560,
      vertical: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'Syncter password',
            subtitle: 'One password protects every backup on this device.',
            onBack: canPop ? () => Navigator.of(context).maybePop() : null,
          ),
          const SizedBox(height: 24),
          ToneGroup(
            label: 'Vault',
            children: [
              ToneListRow(
                title: status,
                subtitle: unlocked
                    ? 'Ready to back up and restore.'
                    : 'Unlock your backups to manage them.',
                leading: const ToneRowGlyph('lock'),
                trailingChevron: false,
              ),
              ToneListRow(
                title: 'Recovery code',
                subtitle: effectiveHasRecovery
                    ? 'Set up. Keep it somewhere safe.'
                    : 'Not set up. You can add one anytime.',
                leading: const ToneRowGlyph('key'),
                trailingChevron: false,
                trailing: ToneRowAction(
                  key: VaultKeys.securityRecoveryAction,
                  label: effectiveHasRecovery ? 'Remove' : 'Add',
                  onTap: unlocked && !busy ? recoveryAction : null,
                ),
              ),
              ToneListRow(
                title: 'Passkey',
                subtitle: hasPasskey
                    ? (passkeyOnly
                          ? 'This vault unlocks only with a passkey. Set a password '
                                'before removing it.'
                          : 'This device can unlock with its passkey.')
                    : 'Not set up. Add a passkey for this device.',
                leading: const ToneRowGlyph('key'),
                trailingChevron: false,
                trailing: ToneRowAction(
                  key: VaultKeys.securityPasskeyAction,
                  label: hasPasskey ? 'Remove' : 'Add',
                  onTap: unlocked && !busy && !passkeyOnly
                      ? (hasPasskey ? _removePasskey : _addPasskey)
                      : null,
                ),
              ),
              ToneListRow(
                title: 'Background sync key',
                subtitle: _backgroundUnlock
                    ? 'Stored in Keychain/Keystore. Best-effort background sync.'
                    : 'Off. Background sync cannot decrypt backups.',
                leading: const ToneRowGlyph('key'),
                trailingChevron: false,
                trailing: ToneToggle(
                  value: _backgroundUnlock,
                  onChanged: unlocked && !busy ? _toggleBackgroundUnlock : null,
                ),
              ),
              ToneListRow(
                title: 'Lock now',
                subtitle: 'Return to the unlock screen.',
                leading: const ToneRowGlyph('lock'),
                trailingChevron: false,
                trailing: ToneRowAction(
                  key: VaultKeys.securityLock,
                  label: 'Lock',
                  onTap: unlocked && !busy ? _lock : null,
                ),
              ),
            ],
          ),
          if (_recoveryError != null) ...[
            const SizedBox(height: 12),
            VaultMessage(message: _recoveryError!, isError: true),
          ],
          if (_passkeyError != null) ...[
            const SizedBox(height: 12),
            VaultMessage(message: _passkeyError!, isError: true),
          ],
          if (_passwordError != null) ...[
            const SizedBox(height: 12),
            VaultMessage(message: _passwordError!, isError: true),
          ],
          if (_passwordMessage != null) ...[
            const SizedBox(height: 12),
            VaultMessage(message: _passwordMessage!),
          ],
          const SizedBox(height: 44),
          ToneGroup(
            children: [
              ToneListRow(
                title: 'Change password',
                onTap: _openChangePasswordSheet,
              ),
            ],
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }
}

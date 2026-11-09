import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:passkeys/exceptions.dart';

import '../../../core/vault/passkey_vault_service.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import 'vault_checkbox_row.dart';
import 'vault_recovery_kit_screen.dart';

/// Creates a vault protected by a platform passkey + WebAuthn PRF instead of a
/// typed account password.
class PasskeyVaultSetupScreen extends ConsumerStatefulWidget {
  const PasskeyVaultSetupScreen({super.key});

  @override
  ConsumerState<PasskeyVaultSetupScreen> createState() =>
      _PasskeyVaultSetupScreenState();
}

class _PasskeyVaultSetupScreenState
    extends ConsumerState<PasskeyVaultSetupScreen> {
  bool _busy = false;
  bool _withRecovery = false;
  String? _error;

  Future<void> _create() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final passkeys = ref.read(passkeyVaultServiceProvider);
      final registration = await passkeys.create(rpId: passkeys.defaultRpId);
      final code = await ref
          .read(vaultGateControllerProvider.notifier)
          .createWithPasskey(
            credentialId: registration.credentialId,
            rpId: registration.rpId,
            prfSalt: registration.prfSalt,
            secret: registration.secret,
            withRecovery: _withRecovery,
          );
      if (!mounted) return;
      if (code != null) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => VaultRecoveryKitScreen(code: code),
          ),
        );
      }
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } on Object catch (error, stackTrace) {
      final kind = error is PasskeyAuthCancelledException
          ? 'cancelled'
          : error is DomainNotAssociatedException
          ? 'domain-not-associated'
          : error is DeviceNotSupportedException
          ? 'device-not-supported'
          : error is NoCreateOptionException
          ? 'no-create-option'
          : error is PasskeyUnsupportedException
          ? 'unsupported'
          : error is MissingGoogleSignInException
          ? 'missing-google-sign-in'
          : error.runtimeType.toString();
      debugPrint('[PasskeyVaultSetup] kind=$kind error=$error\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _error = switch (error) {
          PasskeyUnsupported(:final message) => message,
          _ =>
            'The passkey could not be created. This device needs a configured '
                'passkey domain, or you can use an account password instead.',
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 440,
      vertical: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const QuietWordmark(),
          const SizedBox(height: 52),
          Text('Use a passkey', style: context.quietDisplay),
          const SizedBox(height: 10),
          Text(
            'Your device creates a passkey and derives an encryption key that '
            'never leaves this vault. There is no account password to type.',
            style: context.quietBodySm.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 28),
          VaultCheckboxRow(
            value: _withRecovery,
            title: 'Add a recovery code (optional)',
            subtitle: 'Useful if this device or passkey is lost.',
            onChanged: _busy
                ? (_) {}
                : (value) => setState(() => _withRecovery = value),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: context.quietBodySm.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 24),
          QuietPrimaryButton(
            label: 'Create passkey vault',
            busy: _busy,
            onPressed: _busy ? null : _create,
          ),
          const SizedBox(height: 12),
          QuietLink(
            label: 'Use an account password instead',
            onTap: _busy ? null : () => Navigator.of(context).pop(),
          ),
          const SizedBox(height: 20),
          Text(
            'Requires a platform passkey with PRF support. On this build the '
            'relying-party domain must be configured for the app.',
            style: context.quietHint,
          ),
        ],
      ),
    );
  }
}

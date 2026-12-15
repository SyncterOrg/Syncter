import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:passkeys/exceptions.dart';

import '../../../core/vault/passkey_vault_service.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_text.dart';
import 'gate_ui.dart';
import 'vault_message.dart';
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
                'passkey domain, or you can use a Syncter password instead.',
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Use a passkey',
      subtitle:
          'Your device creates a passkey and derives an encryption key that '
          'never leaves this vault. There is no Syncter password to type.',
      wordmark: true,
      art: ToneIllustrationSubject.devices,
      headerArt: ToneIllustrationSubject.devices,
      headerArtWidth: 80,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneCheckboxRow(
            value: _withRecovery,
            label: 'Add a recovery code (optional)',
            subtitle: 'Useful if this device or passkey is lost.',
            onChanged: _busy
                ? (_) {}
                : (value) => setState(() => _withRecovery = value),
          ),
          const SizedBox(height: 16),
          if (_error != null) ...[
            VaultMessage(message: _error!, isError: true),
            const SizedBox(height: 12),
          ],
          QuietPrimaryButton(
            label: 'Create passkey vault',
            busy: _busy,
            onPressed: _busy ? null : _create,
          ),
          const SizedBox(height: 12),
          ToneLink(
            fontWeight: FontWeight.w500,
            label: 'Use a Syncter password instead',
            chevron: true,
            onTap: _busy ? null : () => Navigator.of(context).pop(),
          ),
          const SizedBox(height: 10),
          const ToneHint(
            'Requires a platform passkey with PRF support. On this build the '
            'relying-party domain must be configured for the app.',
          ),
        ],
      ),
    );
  }
}

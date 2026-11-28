import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/data/sync_client_service.dart';
import '../../auth/presentation/mfa_login_screen.dart';
import '../../recovery/data/recovery_providers.dart';
import '../../recovery/presentation/cloud_recovery_flow_screen.dart';

/// New-device flow: sign in to the account, fetch the encrypted vault from the
/// server, install it locked, then let the normal vault unlock screen ask for
/// the account password/recovery code.
class VaultRestoreScreen extends ConsumerStatefulWidget {
  const VaultRestoreScreen({super.key});

  @override
  ConsumerState<VaultRestoreScreen> createState() => _VaultRestoreScreenState();
}

class _VaultRestoreScreenState extends ConsumerState<VaultRestoreScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    if (!_email.text.contains('@') || _password.text.isEmpty) {
      setState(() => _error = 'Enter your account email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final outcome = await ref
          .read(authControllerProvider.notifier)
          .startLogin(_email.text.trim(), _password.text);
      if (!mounted) return;
      if (outcome is AuthLoginMfaRequired) {
        final verified = await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => MfaLoginScreen(challenge: outcome.challenge),
          ),
        );
        if (verified != true || !mounted) return;
      } else if (outcome is! AuthLoginSuccess) {
        throw const AuthApiException(
          statusCode: 401,
          message: 'Sign-in did not complete.',
        );
      }

      final record = await ref.read(vaultSyncServiceProvider).download();
      if (record == null) {
        throw const VaultRestoreException(
          'No encrypted vault is stored for this account yet.',
        );
      }
      await ref
          .read(vaultGateControllerProvider.notifier)
          .installRecord(record);
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is AuthApiException
            ? error.message
            : error is VaultRestoreException
            ? error.message
            : 'Could not restore this vault. Check your sign-in and try again.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Set up from your account',
            subtitle: 'Sign in on this device, then unlock your backups.',
            onBack: () => Navigator.maybePop(context),
          ),
          const SizedBox(height: 28),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Account password'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(
              _error!,
              style: context.quietBodySm.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 20),
          QuietPrimaryButton(
            label: _busy ? 'Restoring…' : 'Restore vault',
            onPressed: _busy ? null : _restore,
          ),
          const SizedBox(height: 12),
          QuietLink(
            label: 'Use Cloud Recovery instead',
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
    );
  }
}

class VaultRestoreException implements Exception {
  const VaultRestoreException(this.message);

  final String message;
}

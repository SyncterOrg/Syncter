import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import 'gate_ui.dart';

/// The vault exists but this device cannot open it. An old password vault
/// asks for its password once. A passwordless vault asks for its recovery key.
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
    return ToneGateScaffold(
      title: passwordVault ? 'Update your vault' : 'Open your vault',
      subtitle: passwordVault
          ? 'Enter your Syncter password once. Syncter then makes a recovery key.'
          : "This device doesn't have the key to your vault. Enter your recovery key.",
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
            errorText: _error,
            onFieldSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            label: passwordVault ? 'Update vault' : 'Open vault',
            expand: true,
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}

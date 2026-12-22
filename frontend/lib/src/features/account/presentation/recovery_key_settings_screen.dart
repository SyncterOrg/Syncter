import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/vault/engine_vault.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_text.dart';
import 'recovery_key_screen.dart';

/// Settings → Recovery key. Renewing makes a new key and retires the old one.
class RecoveryKeySettingsScreen extends ConsumerStatefulWidget {
  const RecoveryKeySettingsScreen({super.key});

  @override
  ConsumerState<RecoveryKeySettingsScreen> createState() =>
      _RecoveryKeySettingsScreenState();
}

class _RecoveryKeySettingsScreenState
    extends ConsumerState<RecoveryKeySettingsScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _renew() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final EngineVault vault = ref.read(engineVaultProvider);
    try {
      final key = await vault.renewRecoveryKey();
      if (!mounted) return;
      final navigator = Navigator.of(context);
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => RecoveryKeyScreen(
            recoveryKey: key,
            allowBack: true,
            onContinue: () async {
              await vault.confirmRecoveryKeySaved();
              navigator.pop();
            },
          ),
        ),
      );
    } on FfiException catch (error) {
      debugPrint('[RecoveryKeySettings] renew failed: ${error.code}');
      if (mounted) {
        setState(
          () => _error = "Couldn't create a new recovery key. Try again.",
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 640,
      vertical: 40,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'Recovery key',
            subtitle:
                'It opens your backups on a new device if you lose this one. '
                "Syncter can't reset it for you.",
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          ToneGroupCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Making a new recovery key replaces the current one. Save the '
                  'new key when it appears.',
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          ToneButton(
            label: 'Renew recovery key',
            onPressed: _busy ? null : _renew,
            loading: _busy,
            expand: true,
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            ToneErrorNote(_error!, size: 13),
          ],
        ],
      ),
    );
  }
}

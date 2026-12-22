import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/account_status_provider.dart';
import '../application/recovery_key_unsaved.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'recovery_key_screen.dart';

abstract final class RecoveryKeySettingsKeys {
  static const tryOldKey = ValueKey('account.recovery-key.try-old');
  static const oldKey = ValueKey('account.recovery-key.old-key');
}

/// Settings → Recovery key. Renewing makes a new key and retires the old one:
/// the account's key when signed in, else the key of this device's vault.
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
  String? _notice;

  EngineAccount get _account => ref.read(engineAccountProvider);

  Future<void> _run(Future<void> Function() action, String fallback) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await action();
    } on Object catch (error) {
      debugPrint('[RecoveryKeySettings] failed: ${error.runtimeType}');
      if (!mounted) return;
      setState(() => _error = accountErrorText(error, fallback: fallback));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renew() => _run(() async {
    final signedIn = (await _account.status()).signedIn;
    final vault = ref.read(engineVaultProvider);
    final key = signedIn
        ? await _account.renewRecoveryKey()
        : await vault.renewRecoveryKey();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => RecoveryKeyScreen(
          recoveryKey: key,
          allowBack: true,
          onContinue: () async {
            signedIn
                ? await _account.confirmRecoveryKeySaved()
                : await vault.confirmRecoveryKeySaved();
            navigator.pop();
          },
        ),
      ),
    );
    if (!mounted) return;
    ref.invalidate(engineAccountStatusProvider);
    ref.invalidate(recoveryKeyUnsavedProvider);
  }, "Couldn't create a new recovery key. Try again.");

  /// Checks a recovery key kept from before Start over. It reports how many
  /// older backups it opens.
  Future<void> _tryOldKey() async {
    final value = await showToneSheet<String>(
      context,
      title: 'Try an old recovery key',
      subtitle: 'Enter a recovery key from before Start over.',
      builder: (sheetContext) => _OldKeyForm(
        onSubmit: (value) => Navigator.of(sheetContext).pop(value),
      ),
    );
    if (value == null || value.isEmpty || !mounted) return;
    await _run(() async {
      final count = await _account.tryPreviousRecoveryKey(value);
      if (!mounted) return;
      setState(() {
        _notice = count == 1
            ? 'This key opens 1 older backup.'
            : 'This key opens $count older backups.';
      });
    }, "Couldn't check that key. Try again.");
  }

  @override
  Widget build(BuildContext context) {
    final signedIn =
        ref.watch(engineAccountStatusProvider).value?.signedIn ?? false;
    final unsaved = ref.watch(recoveryKeyUnsavedProvider).value ?? false;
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
                  unsaved
                      ? "You haven't saved a recovery key yet. Make a new one "
                            'and save it when it appears.'
                      : 'Making a new recovery key replaces the current one. '
                            'Save the new key when it appears.',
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
          if (_notice != null) ...[
            const SizedBox(height: 16),
            Text(_notice!, style: context.toneBody),
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            ToneErrorNote(_error!, size: 13),
          ],
          // Only an account keeps the older keys of a Start over.
          if (signedIn) ...[
            const SizedBox(height: 20),
            ToneGateLink(
              key: RecoveryKeySettingsKeys.tryOldKey,
              label: 'Try an old recovery key',
              alignEnd: true,
              bottomGap: 0,
              onTap: _busy ? null : _tryOldKey,
            ),
          ],
        ],
      ),
    );
  }
}

/// The old-key entry inside the sheet. It owns its controller.
class _OldKeyForm extends StatefulWidget {
  const _OldKeyForm({required this.onSubmit});

  final ValueChanged<String> onSubmit;

  @override
  State<_OldKeyForm> createState() => _OldKeyFormState();
}

class _OldKeyFormState extends State<_OldKeyForm> {
  final _key = TextEditingController();

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void submit() => widget.onSubmit(_key.text.trim());
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: RecoveryKeySettingsKeys.oldKey,
          controller: _key,
          label: 'Recovery key',
          autofocus: true,
          autocorrect: false,
          onFieldSubmitted: (_) => submit(),
        ),
        const SizedBox(height: 16),
        ToneButton(label: 'Check key', expand: true, onPressed: submit),
      ],
    );
  }
}

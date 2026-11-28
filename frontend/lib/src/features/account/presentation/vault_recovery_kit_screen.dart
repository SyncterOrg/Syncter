import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import 'vault_checkbox_row.dart';
import 'vault_keys.dart';

/// Shows the one-time recovery code after account creation.
///
/// The code is the only way back into the vault if the account password is
/// forgotten, so the screen stays until the user confirms they saved it.
class VaultRecoveryKitScreen extends ConsumerStatefulWidget {
  const VaultRecoveryKitScreen({super.key, required this.code});

  final String code;

  @override
  ConsumerState<VaultRecoveryKitScreen> createState() =>
      _VaultRecoveryKitScreenState();
}

class _VaultRecoveryKitScreenState
    extends ConsumerState<VaultRecoveryKitScreen> {
  bool _saved = false;
  bool _copied = false;

  Future<void> _copyCode() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.code));
      if (!mounted) return;
      setState(() => _copied = true);
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Could not copy. Select the code and copy it by hand.'),
        ),
      );
    }
  }

  void _continue() {
    ref.read(vaultGateControllerProvider.notifier).clearPendingRecoveryCode();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: QuietPage(
        maxWidth: 480,
        vertical: 56,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const QuietWordmark(),
            const SizedBox(height: 52),
            Text('Save your recovery code', style: context.quietDisplay),
            const SizedBox(height: 10),
            Text(
              'This is the only way back if you forget your Syncter password. '
              "Syncter can't reset it.",
              style: context.quietBodySm.copyWith(fontSize: 14),
            ),
            const SizedBox(height: 32),
            Container(
              key: VaultKeys.recoveryCode,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
              decoration: BoxDecoration(
                border: Border.all(color: context.quietHair),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Semantics(
                label: 'Recovery code',
                child: SelectionArea(
                  child: Text(
                    widget.code,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 16,
                      height: 1.7,
                      letterSpacing: 1.1,
                      fontWeight: FontWeight.w500,
                      color: context.quietInk,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            QuietLink(
              key: VaultKeys.recoveryCopy,
              label: _copied ? 'Copied' : 'Copy code',
              onTap: _copyCode,
            ),
            const SizedBox(height: 28),
            VaultCheckboxRow(
              value: _saved,
              checkboxKey: VaultKeys.recoverySaved,
              title: 'I saved it',
              subtitle: "Store it somewhere safe. It won't be shown again.",
              onChanged: (value) => setState(() => _saved = value),
            ),
            const SizedBox(height: 24),
            QuietPrimaryButton(
              key: VaultKeys.recoveryContinue,
              label: 'Continue',
              onPressed: _saved ? _continue : null,
            ),
          ],
        ),
      ),
    );
  }
}

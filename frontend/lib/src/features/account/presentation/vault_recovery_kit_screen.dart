import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import 'gate_ui.dart';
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
      showToneToast(
        context,
        message: 'Could not copy. Select the code and copy it by hand.',
        type: ToneToastType.error,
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

  /// Groups the 36-character code into two lines of five and four groups, as
  /// the design's recovery-code box draws it.
  String _displayCode(String code) {
    final compact = code.replaceAll(RegExp(r'[\s-]'), '');
    final groups = <String>[];
    for (var i = 0; i < compact.length; i += 4) {
      groups.add(
        compact.substring(i, compact.length < i + 4 ? compact.length : i + 4),
      );
    }
    if (groups.length <= 5) return groups.join('-');
    return '${groups.take(5).join('-')}\n${groups.skip(5).join('-')}';
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final code = _displayCode(widget.code);
    return PopScope(
      canPop: false,
      child: ToneGateScaffold(
        title: 'Save your recovery code',
        subtitle:
            'This is the only way back if you forget your Syncter password. '
            "Syncter can't reset it.",
        wordmark: true,
        art: ToneIllustrationSubject.done,
        headerArt: ToneIllustrationSubject.done,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 4),
            Container(
              key: VaultKeys.recoveryCode,
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 96),
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 20),
              decoration: BoxDecoration(
                color: mono.surface,
                border: Border.all(color: mono.line),
                borderRadius: BorderRadius.circular(ToneRadius.card),
              ),
              alignment: Alignment.center,
              child: Semantics(
                label: 'Recovery code',
                child: SelectionArea(
                  // Two fixed lines of whole groups, as the design draws it.
                  // On a narrow screen or at a large text scale the block
                  // shrinks instead of breaking a group across lines.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      code,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 16,
                        height: 27 / 16,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w500,
                        color: mono.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            ToneLink(
              fontWeight: FontWeight.w500,
              key: VaultKeys.recoveryCopy,
              label: _copied ? 'Copied' : 'Copy code',
              onTap: _copyCode,
            ),
            const SizedBox(height: 24),
            ToneCheckboxRow(
              value: _saved,
              checkboxKey: VaultKeys.recoverySaved,
              label: 'I saved it',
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

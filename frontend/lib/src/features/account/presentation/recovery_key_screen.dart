import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/secret_clipboard.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import 'gate_ui.dart';

/// Shows a recovery key once, as 8 groups of 4 characters.
///
/// The key opens the vault on a new device, and the backups with it, so the
/// person must tick "I saved my recovery key" before Continue turns on.
/// The key in 8 groups of 4, two rows of four, as the design draws it.
String formatRecoveryKey(String key) {
  final compact = key.replaceAll(RegExp(r'[\s-]'), '');
  final groups = <String>[];
  for (var i = 0; i < compact.length; i += 4) {
    groups.add(
      compact.substring(i, compact.length < i + 4 ? compact.length : i + 4),
    );
  }
  if (groups.length <= 4) return groups.join('  ');
  return '${groups.take(4).join('  ')}\n${groups.skip(4).join('  ')}';
}

class RecoveryKeyScreen extends StatefulWidget {
  const RecoveryKeyScreen({
    super.key,
    required this.recoveryKey,
    required this.onContinue,
    this.allowBack = false,
  });

  final String recoveryKey;

  /// Runs once the box is ticked and Continue is pressed. It records that the
  /// key was saved.
  final Future<void> Function() onContinue;

  /// Settings shows a renewed key on a pushed page, which can be left. The
  /// first-run screen cannot: the key is shown only here.
  final bool allowBack;

  @override
  State<RecoveryKeyScreen> createState() => _RecoveryKeyScreenState();
}

class _RecoveryKeyScreenState extends State<RecoveryKeyScreen> {
  bool _saved = false;
  String _copied = 'Copy';
  bool _busy = false;

  Future<void> _copyKey() async {
    try {
      final cleared = await copySecret(widget.recoveryKey);
      if (!mounted) return;
      setState(() => _copied = cleared ? 'Copied for 1 minute' : 'Copied');
    } on Object {
      if (!mounted) return;
      showToneToast(
        context,
        message: "Couldn't copy the key. Select it and copy it by hand.",
        type: ToneToastType.error,
      );
    }
  }

  Future<void> _saveKey() async {
    try {
      await FilePicker.saveFile(
        fileName: 'syncter-recovery-key.txt',
        bytes: Uint8List.fromList(
          utf8.encode('Syncter recovery key\n\n${widget.recoveryKey}\n'),
        ),
      );
    } on Object catch (error) {
      debugPrint('[RecoveryKeyScreen] save failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: "Couldn't save the file. Copy the key instead.",
        type: ToneToastType.error,
      );
    }
  }

  Future<void> _continue() async {
    setState(() => _busy = true);
    try {
      await widget.onContinue();
    } on Object catch (error) {
      debugPrint('[RecoveryKeyScreen] continue failed: $error');
      if (!mounted) return;
      setState(() => _busy = false);
      showToneToast(
        context,
        message: "Couldn't save your choice. Try again.",
        type: ToneToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final scaffold = ToneGateScaffold(
      title: 'Save your recovery key',
      subtitle:
          "It opens your backups on a new device if you lose this one. "
          "Syncter can't reset it for you.",
      wordmark: true,
      art: ToneIllustrationSubject.done,
      headerArt: ToneIllustrationSubject.done,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          Container(
            key: const ValueKey('recovery-key-box'),
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 96),
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 20),
            decoration: BoxDecoration(
              color: mono.surface,
              borderRadius: BorderRadius.circular(ToneRadius.card),
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: mono.line),
              borderRadius: BorderRadius.circular(ToneRadius.card),
            ),
            alignment: Alignment.center,
            child: Semantics(
              label: 'Recovery key',
              child: SelectionArea(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatRecoveryKey(widget.recoveryKey),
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
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 24,
            children: [
              ToneGateLink(label: _copied, onTap: _copyKey),
              ToneGateLink(label: 'Save as file', onTap: _saveKey),
            ],
          ),
          const SizedBox(height: 28),
          ToneCheckboxRow(
            value: _saved,
            checkboxKey: const ValueKey('recovery-key-saved'),
            label: 'I saved my recovery key',
            subtitle: "Store it somewhere safe. It won't be shown again.",
            onChanged: (value) => setState(() => _saved = value),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: const ValueKey('recovery-key-continue'),
            label: 'Continue',
            expand: true,
            onPressed: _saved && !_busy ? _continue : null,
          ),
        ],
      ),
    );
    if (!widget.allowBack) {
      return PopScope(canPop: false, child: scaffold);
    }
    return scaffold;
  }
}

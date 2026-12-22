import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'recovery_key_screen.dart';

abstract final class StartOverKeys {
  static const start = ValueKey('account.start-over.start');
  static const code = ValueKey('account.start-over.code');
  static const mfaCode = ValueKey('account.start-over.mfa-code');
  static const confirm = ValueKey('account.start-over.confirm');
  static const oldKey = ValueKey('account.start-over.old-key');
}

enum _StartOverStage { intro, code, recoveryKey }

/// Start over: fresh account keys beside the old ones, with nothing deleted.
/// Shown only when no way to open the keys is left. The key it makes is shown
/// once, then the person confirms it is saved.
class StartOverScreen extends ConsumerStatefulWidget {
  const StartOverScreen({super.key});

  @override
  ConsumerState<StartOverScreen> createState() => _StartOverScreenState();
}

class _StartOverScreenState extends ConsumerState<StartOverScreen> {
  final _code = TextEditingController();
  final _mfa = TextEditingController();

  _StartOverStage _stage = _StartOverStage.intro;
  bool _needsMfa = false;
  String? _recoveryKey;
  String? _error;
  String? _notice;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _mfa.dispose();
    super.dispose();
  }

  EngineAccount get _account => ref.read(engineAccountProvider);

  Future<void> _sendCode() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _account.startOverCode();
      if (!mounted) return;
      setState(() {
        _stage = _StartOverStage.code;
        _notice = 'We sent a code to your email.';
      });
    } on Object catch (error) {
      debugPrint('[StartOverScreen] code request failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't send a new code. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOver() async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    if (_needsMfa && _mfa.text.trim().isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = await _account.startOver(
        code: code,
        mfaMethod: _needsMfa ? 'totp' : null,
        mfaCode: _needsMfa ? _mfa.text.trim() : null,
      );
      if (!mounted) return;
      _code.clear();
      _mfa.clear();
      setState(() {
        _recoveryKey = key;
        _stage = _StartOverStage.recoveryKey;
      });
    } on Object catch (error) {
      debugPrint('[StartOverScreen] start over failed: $error');
      if (!mounted) return;
      if (error is FfiException && error.code == 'mfa_required') {
        setState(() {
          _needsMfa = true;
          _error = 'Enter a two-step code to continue.';
        });
        return;
      }
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't finish that. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Checks a recovery key kept from before Start over. It reports how many
  /// older backups it opens.
  Future<void> _tryOldKey() async {
    final value = await _askOldKey();
    if (value == null || value.isEmpty || !mounted) return;
    try {
      final count = await _account.tryPreviousRecoveryKey(value);
      if (!mounted) return;
      setState(() {
        _error = null;
        _notice = count == 1
            ? 'This key opens 1 older backup.'
            : 'This key opens $count older backups.';
      });
    } on Object catch (error) {
      debugPrint('[StartOverScreen] old key check failed: $error');
      if (!mounted) return;
      setState(() {
        _notice = null;
        _error = accountErrorText(
          error,
          fallback: "Couldn't check that key. Try again.",
        );
      });
    }
  }

  Future<String?> _askOldKey() {
    return showToneSheet<String>(
      context,
      title: 'Try an old recovery key',
      subtitle: 'Enter a recovery key from before Start over.',
      builder: (sheetContext) => _OldKeyForm(
        onSubmit: (value) => Navigator.of(sheetContext).pop(value),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _StartOverStage.intro => _buildIntro(),
      _StartOverStage.code => _buildCode(),
      _StartOverStage.recoveryKey => RecoveryKeyScreen(
        recoveryKey: _recoveryKey!,
        allowBack: false,
        onContinue: () async {
          final navigator = Navigator.of(context);
          await _account.confirmRecoveryKeySaved();
          await completeAccountFlow(ref, navigator);
        },
      ),
    };
  }

  Widget _buildIntro() {
    return ToneGateScaffold(
      title: 'Start over',
      subtitle: 'Use this only when no device, password, passkey, security key or recovery key is left.',
      onBack: () => Navigator.of(context).maybePop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Your account stays and gets fresh keys beside the old ones. Nothing is deleted. Old personal backups show as locked until you find your recovery key. Workspace backups come back from your team.',
            style: context.toneBody,
          ),
          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(_notice!, style: context.toneBody),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneButton(
            key: StartOverKeys.start,
            label: 'Start over',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _sendCode,
          ),
          const SizedBox(height: 16),
          ToneGateLink(
            label: 'Try an old recovery key',
            alignEnd: true,
            bottomGap: 0,
            onTap: _tryOldKey,
          ),
        ],
      ),
    );
  }

  Widget _buildCode() {
    return ToneGateScaffold(
      title: 'Start over',
      subtitle: 'Enter the code we emailed you.',
      onBack: () => setState(() {
        _stage = _StartOverStage.intro;
        _error = null;
        _notice = null;
      }),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: StartOverKeys.code,
            controller: _code,
            label: 'Email code',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 8,
            autofocus: true,
            textInputAction: _needsMfa ? TextInputAction.next : null,
          ),
          if (_needsMfa) ...[
            const SizedBox(height: 16),
            ToneField(
              fieldKey: StartOverKeys.mfaCode,
              controller: _mfa,
              label: 'Two-step code',
              hint: 'From your authenticator app',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 6,
              onFieldSubmitted: (_) => _startOver(),
            ),
          ],
          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(_notice!, style: context.toneBody),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneButton(
            key: StartOverKeys.confirm,
            label: 'Start over',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _startOver,
          ),
          const SizedBox(height: 16),
          ToneGateLink(
            label: 'Send a new code',
            alignEnd: true,
            bottomGap: 0,
            onTap: _busy ? null : _sendCode,
          ),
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
          fieldKey: StartOverKeys.oldKey,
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

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_password_strength.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class ChangePasswordKeys {
  static const current = ValueKey('account.change-password.current');
  static const next = ValueKey('account.change-password.new');
  static const repeat = ValueKey('account.change-password.repeat');
  static const save = ValueKey('account.change-password.save');
}

/// Changes the account password. The engine checks the current password
/// against the password copy; other devices keep working.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _repeat = TextEditingController();

  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _repeat.dispose();
    super.dispose();
  }

  /// Checks the three fields in the order the person reads them. Returns the
  /// first problem, or null when the form can be sent.
  String? _validate() {
    if (_current.text.isEmpty) return 'Enter your current password.';
    if (!accountPasswordLongEnough(_next.text)) {
      return 'Use at least 12 characters for your password.';
    }
    if (_next.text != _repeat.text) return "The passwords don't match.";
    return null;
  }

  Future<void> _save() async {
    if (_busy) return;
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(engineAccountProvider)
          .changePassword(
            currentPassword: _current.text,
            newPassword: _next.text,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      debugPrint('[ChangePasswordScreen] change failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: "Couldn't change the password. Try again.",
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Change password',
      subtitle: 'Other devices keep working with the new password.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: ChangePasswordKeys.current,
            controller: _current,
            label: 'Current password',
            obscureText: true,
            autofocus: true,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          ToneField(
            fieldKey: ChangePasswordKeys.next,
            controller: _next,
            label: 'New password',
            hint: 'At least 12 characters',
            obscureText: true,
            textInputAction: TextInputAction.next,
          ),
          TonePasswordStrength(controller: _next),
          const SizedBox(height: 16),
          ToneField(
            fieldKey: ChangePasswordKeys.repeat,
            controller: _repeat,
            label: 'Repeat new password',
            obscureText: true,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneButton(
            key: ChangePasswordKeys.save,
            label: 'Change password',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }
}

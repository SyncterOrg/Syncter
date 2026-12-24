import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/platform/secret_clipboard.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/application/passkey_providers.dart';
import '../../account/application/two_step_status_provider.dart';
import '../../account/data/engine_account.dart';
import '../../account/presentation/account_messages.dart';
import 'passkeys_screen.dart';
import 'tone_form_widgets.dart';

abstract final class TwoStepKeys {
  static const authenticatorToggle = ValueKey('settings.two-step.app');
  static const emailToggle = ValueKey('settings.two-step.email');
  static const deviceToggle = ValueKey('settings.two-step.device');
  static const passkeyRow = ValueKey('settings.two-step.passkey');
  static const backupCodes = ValueKey('settings.two-step.backup-codes');
  static const code = ValueKey('settings.two-step.code');
  static const sendCode = ValueKey('settings.two-step.send-code');
  static const submit = ValueKey('settings.two-step.submit');
  static const setupKey = ValueKey('settings.two-step.setup-key');
  static const copyKey = ValueKey('settings.two-step.copy-key');
  static const recoveryCodes = ValueKey('settings.two-step.recovery-codes');
  static const copyCodes = ValueKey('settings.two-step.copy-codes');
  static const codesSaved = ValueKey('settings.two-step.codes-saved');
  static const retry = ValueKey('settings.two-step.retry');
}

/// Two-step verification: the ways Syncter can check the person's identity.
///
/// Set-up keys and backup codes live only in the sheet that shows them. Nothing
/// here logs a code, a key or a secret.
class TwoStepScreen extends ConsumerStatefulWidget {
  const TwoStepScreen({super.key});

  @override
  ConsumerState<TwoStepScreen> createState() => _TwoStepScreenState();
}

class _TwoStepScreenState extends ConsumerState<TwoStepScreen> {
  bool _busy = false;

  void _refresh(String message) {
    ref.invalidate(accountTwoStepStatusProvider);
    if (!mounted) return;
    showToneToast(context, message: message, type: ToneToastType.success);
  }

  void _fail(Object error, {required String fallback}) {
    if (!mounted) return;
    showToneToast(
      context,
      message: accountErrorText(error, fallback: fallback),
      type: ToneToastType.error,
    );
  }

  /// Adds a second step. Null when it was not added: the person closed the
  /// question for a code, or an error is shown.
  Future<T?> _add<T extends Object>(
    Future<T> Function(String? code) add, {
    required String title,
    required String fallback,
  }) async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      return await addWithSecondStepCode(
        context,
        title: title,
        sendCode: ref.read(engineAccountProvider).twoStepEmailSend,
        add: add,
      );
    } on Object catch (error) {
      _fail(error, fallback: fallback);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSheet({
    required String title,
    required String success,
    required TwoStepCodeSheet sheet,
  }) async {
    if (_busy) return;
    final done = await showToneSheet<bool>(
      context,
      title: title,
      barrierDismissible: sheet.resultBuilder == null,
      builder: (_) => sheet,
    );
    if (done == true) _refresh(success);
  }

  Future<void> _turnAppOn() async {
    const title = 'Set up authenticator app';
    final setup = await _add(
      (code) => ref.read(engineAccountProvider).twoStepAppSetup(code: code),
      title: title,
      fallback: "Couldn't start that. Try again.",
    );
    if (setup == null || !mounted) return;
    await _openSheet(
      title: title,
      success: 'Authenticator app is on.',
      sheet: TwoStepCodeSheet(
        intro:
            'Add this key to your authenticator app, then enter the six-digit '
            'code it shows. The key is shown once and is never saved on this '
            'device.',
        prepare: () async => setup,
        preparedBuilder: (context, prepared) =>
            _SetupKeyView(setup: prepared as TwoStepAppSetup),
        codeLabel: 'Six-digit code',
        codeHint: '123456',
        codeLength: 6,
        numeric: true,
        submitLabel: 'Turn on authenticator app',
        submit: (code) async {
          await ref.read(engineAccountProvider).twoStepAppEnable(code);
          return null;
        },
      ),
    );
  }

  Future<void> _turnAppOff() => _openSheet(
    title: 'Turn off authenticator app',
    success: 'Authenticator app is off.',
    sheet: TwoStepCodeSheet(
      intro:
          'Enter a code from your authenticator app, your email or a backup '
          'code to turn it off.',
      sendCode: ref.read(engineAccountProvider).twoStepEmailSend,
      submitLabel: 'Turn off authenticator app',
      submit: (code) async {
        await ref.read(engineAccountProvider).twoStepAppDisable(code);
        return null;
      },
    ),
  );

  Future<void> _turnEmailOn() => _openSheet(
    title: 'Turn on email code',
    success: 'Email code is on.',
    sheet: TwoStepCodeSheet(
      intro: 'Enter the code sent to your account email.',
      prepare: () => ref.read(engineAccountProvider).twoStepEmailSend(),
      preparedBuilder: (context, _) => const _SentNote(),
      codeLabel: 'Eight-digit code',
      codeHint: '12345678',
      codeLength: 8,
      numeric: true,
      submitLabel: 'Turn on email code',
      submit: (code) async {
        await ref.read(engineAccountProvider).twoStepEmailEnable(code);
        return null;
      },
    ),
  );

  Future<void> _turnEmailOff() => _openSheet(
    title: 'Turn off email code',
    success: 'Email code is off.',
    sheet: TwoStepCodeSheet(
      intro:
          'Enter a code from your email, your authenticator app or a backup '
          'code to turn it off.',
      sendCode: ref.read(engineAccountProvider).twoStepEmailSend,
      sendAtOnce: true,
      submitLabel: 'Turn off email code',
      submit: (code) async {
        await ref.read(engineAccountProvider).twoStepEmailDisable(code);
        return null;
      },
    ),
  );

  Future<void> _turnDeviceOn() async {
    final done = await _add(
      (code) async {
        await ref.read(engineAccountProvider).twoStepDeviceEnable(code: code);
        return true;
      },
      title: 'Turn on tap on another device',
      fallback: "Couldn't turn on. Try again.",
    );
    if (done != null) _refresh('Tap on another device is on.');
  }

  Future<void> _turnDeviceOff() => _openSheet(
    title: 'Turn off tap on another device',
    success: 'Tap on another device is off.',
    sheet: TwoStepCodeSheet(
      intro:
          'Enter a code from your authenticator app, your email or a backup '
          'code to turn it off.',
      sendCode: ref.read(engineAccountProvider).twoStepEmailSend,
      submitLabel: 'Turn off tap on another device',
      submit: (code) async {
        await ref.read(engineAccountProvider).twoStepDeviceDisable(code);
        return null;
      },
    ),
  );

  Future<void> _openBackupCodes() => _openSheet(
    title: 'Backup codes',
    success: 'Backup codes are replaced.',
    sheet: TwoStepCodeSheet(
      intro:
          'Enter a code from your authenticator app, your email or a backup '
          'code. New backup codes replace every old code.',
      sendCode: ref.read(engineAccountProvider).twoStepEmailSend,
      submitLabel: 'Make new codes',
      submit: (code) async {
        final codes = await ref
            .read(engineAccountProvider)
            .twoStepBackupCodes(code);
        return codes;
      },
      resultBuilder: (context, result) =>
          _RecoveryCodesView(codes: result as List<String>),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(accountTwoStepStatusProvider);
    return QuietPage(
      maxWidth: 760,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneSettingsHeader(
            title: 'Two-step verification',
            subtitle: "Choose the ways Syncter can check it's you.",
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 20),
          switch (status) {
            AsyncData(:final value) => _buildMethods(context, value),
            AsyncError(:final error) => _buildLoadError(context, error),
            _ => const ToneSkeleton(
              rows: 4,
              semanticsLabel: 'Loading two-step verification',
            ),
          },
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _buildMethods(BuildContext context, EngineTwoStepStatus status) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Ways to check'),
        ToneGroupCard(
          children: [
            ToneToggleRow(
              key: TwoStepKeys.authenticatorToggle,
              title: 'Authenticator app',
              subtitle: 'A six-digit code from an app',
              value: status.totpEnabled,
              enabled: !_busy,
              onChanged: (on) => on ? _turnAppOn() : _turnAppOff(),
            ),
            ToneToggleRow(
              key: TwoStepKeys.emailToggle,
              title: 'Email code',
              subtitle: 'A code sent to your email',
              value: status.emailEnabled,
              enabled: !_busy,
              onChanged: (on) => on ? _turnEmailOn() : _turnEmailOff(),
            ),
            ToneListRow(
              key: TwoStepKeys.passkeyRow,
              title: 'Passkey or security key',
              subtitle: _passkeySubtitle(),
              minHeight: 64,
              onTap: _busy
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PasskeysScreen(),
                      ),
                    ),
            ),
            ToneToggleRow(
              key: TwoStepKeys.deviceToggle,
              title: 'Tap on another device',
              subtitle: 'Tap "Is this you?" on a signed-in device',
              value: status.deviceEnabled,
              enabled: !_busy,
              onChanged: (on) => on ? _turnDeviceOn() : _turnDeviceOff(),
            ),
          ],
        ),
        const SizedBox(height: 16),
        ToneGroupCard(
          children: [
            ToneListRow(
              key: TwoStepKeys.backupCodes,
              title: 'Backup codes',
              subtitle: "Use one when you can't use your 2FA device.",
              minHeight: 64,
              onTap: _busy ? null : _openBackupCodes,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          "Syncter doesn't send codes by SMS.",
          style: context.toneCaption.copyWith(
            fontSize: 12.5,
            height: 18 / 12.5,
          ),
        ),
      ],
    );
  }

  String _passkeySubtitle() {
    return switch (ref.watch(accountPasskeysProvider)) {
      AsyncData(:final value) =>
        value.isEmpty ? 'Not added' : '${value.length} added',
      AsyncError() => "Couldn't load. Try again.",
      _ => 'Checking…',
    };
  }

  Widget _buildLoadError(BuildContext context, Object error) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          accountErrorText(
            error,
            fallback: "Two-step verification couldn't be loaded. Try again.",
          ),
          style: context.toneBody,
        ),
        const SizedBox(height: 12),
        ToneLink(
          key: TwoStepKeys.retry,
          color: ToneRole.device.accent(Theme.of(context).brightness),
          fontSize: 14,
          fontWeight: FontWeight.w600,
          padding: const EdgeInsets.only(bottom: 16),
          label: 'Try again',
          onTap: () => ref.invalidate(accountTwoStepStatusProvider),
        ),
      ],
    );
  }
}

/// Runs [add], which adds a second step. The first one needs no code. While one
/// is on, the server asks for a code from it, and so does this. Null when the
/// person closed that question.
Future<T?> addWithSecondStepCode<T extends Object>(
  BuildContext context, {
  required String title,
  required Future<Object?> Function() sendCode,
  required Future<T> Function(String? code) add,
}) async {
  try {
    return await add(null);
  } on FfiException catch (error) {
    if (error.code != 'second_step_required') rethrow;
  }
  if (!context.mounted) return null;
  T? added;
  await showToneSheet<bool>(
    context,
    title: title,
    builder: (_) => TwoStepCodeSheet(
      intro:
          'Enter a code from your authenticator app, your email or a backup '
          'code to add it.',
      sendCode: sendCode,
      submitLabel: 'Continue',
      submit: (code) async {
        added = await add(code);
        return null;
      },
    ),
  );
  return added;
}

/// A sheet with an optional set-up step, one code field and one submit. When
/// [submit] returns a value and [resultBuilder] is set, the sheet shows that
/// value once instead of closing. It closes with true.
class TwoStepCodeSheet extends StatefulWidget {
  const TwoStepCodeSheet({
    super.key,
    required this.intro,
    this.codeLabel = 'Code',
    this.codeHint = 'App, email or backup code',
    required this.submitLabel,
    required this.submit,
    this.sendCode,
    this.sendAtOnce = false,
    this.codeLength,
    this.numeric = false,
    this.prepare,
    this.preparedBuilder,
    this.resultBuilder,
  });

  final String intro;
  final String codeLabel;
  final String codeHint;
  final String submitLabel;
  final int? codeLength;
  final bool numeric;

  /// Sends a code to the account's email. Null when only one kind of code
  /// works here.
  final Future<Object?> Function()? sendCode;

  /// Sends that code when the sheet opens. Another code still works when the
  /// email does not go out.
  final bool sendAtOnce;

  /// Runs once when the sheet opens, before the code is asked for.
  final Future<Object?> Function()? prepare;
  final Widget Function(BuildContext context, Object prepared)? preparedBuilder;

  /// Answers the submit with a value to show, instead of closing.
  final Future<Object?> Function(String code) submit;
  final Widget Function(BuildContext context, Object result)? resultBuilder;

  @override
  State<TwoStepCodeSheet> createState() => _TwoStepCodeSheetState();
}

class _TwoStepCodeSheetState extends State<TwoStepCodeSheet> {
  final _code = TextEditingController();
  Object? _prepared;
  String? _prepareError;
  Object? _result;
  bool _busy = false;
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final prepare = widget.prepare;
    if (prepare != null) unawaited(_runPrepare(prepare));
    if (widget.sendAtOnce) unawaited(_send());
  }

  Future<void> _send() async {
    final send = widget.sendCode;
    if (send == null || _sending) return;
    setState(() {
      _sending = true;
      _sent = false;
      _error = null;
    });
    String? error;
    try {
      await send();
    } on Object catch (failure) {
      error = accountErrorText(
        failure,
        fallback: "Couldn't send the code. Try again.",
      );
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _sent = error == null;
      _error = error;
    });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _runPrepare(Future<Object?> Function() prepare) async {
    try {
      final prepared = await prepare();
      if (!mounted) return;
      setState(() => _prepared = prepared ?? true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _prepareError = accountErrorText(
          error,
          fallback: "Couldn't start that. Try again.",
        );
      });
    }
  }

  bool get _ready {
    if (_busy) return false;
    if (widget.prepare != null && _prepared == null) return false;
    final length = widget.codeLength;
    final code = _code.text.trim();
    if (length != null) return code.length == length;
    return code.isNotEmpty;
  }

  Future<void> _submit() async {
    if (!_ready) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.submit(_code.text.trim());
      if (!mounted) return;
      if (result != null && widget.resultBuilder != null) {
        setState(() => _result = result);
        return;
      }
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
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

  @override
  Widget build(BuildContext context) {
    final result = _result;
    if (result != null && widget.resultBuilder != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          widget.resultBuilder!(context, result),
          const SizedBox(height: 16),
          ToneButton(
            key: TwoStepKeys.codesSaved,
            label: "I've saved them",
            expand: true,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      );
    }
    final prepared = _prepared;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.intro, style: context.toneBody),
        const SizedBox(height: 16),
        if (widget.prepare != null && prepared == null)
          Text(
            _prepareError ?? 'Preparing…',
            style: context.toneBody.copyWith(
              color: _prepareError == null
                  ? null
                  : ToneRole.rose.accent(Theme.of(context).brightness),
            ),
          )
        else ...[
          if (prepared != null && widget.preparedBuilder != null) ...[
            widget.preparedBuilder!(context, prepared),
            const SizedBox(height: 16),
          ],
          ToneField(
            controller: _code,
            fieldKey: TwoStepKeys.code,
            label: widget.codeLabel,
            hint: widget.codeHint,
            keyboardType: widget.numeric ? TextInputType.number : null,
            autofillHints: widget.numeric
                ? const [AutofillHints.oneTimeCode]
                : null,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            onFieldSubmitted: (_) => _submit(),
          ),
          if (widget.sendCode != null) ...[
            const SizedBox(height: 4),
            ToneLink(
              key: TwoStepKeys.sendCode,
              color: ToneRole.device.accent(Theme.of(context).brightness),
              fontSize: 14,
              fontWeight: FontWeight.w600,
              padding: const EdgeInsets.only(bottom: 4),
              label: _sent ? 'Send another code' : 'Send a code to my email',
              onTap: _busy || _sending ? null : _send,
            ),
            if (_sent) const _SentNote(),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                style: context.toneBody.copyWith(
                  color: ToneRole.rose.accent(Theme.of(context).brightness),
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          ToneButton(
            key: TwoStepKeys.submit,
            label: widget.submitLabel,
            expand: true,
            loading: _busy,
            onPressed: _ready ? _submit : null,
          ),
        ],
        const SizedBox(height: 8),
        ToneSheetGhostButton(
          label: 'Cancel',
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// The authenticator key, with a copy action. The key lives in this view only.
class _SetupKeyView extends StatefulWidget {
  const _SetupKeyView({required this.setup});

  final TwoStepAppSetup setup;

  @override
  State<_SetupKeyView> createState() => _SetupKeyViewState();
}

class _SetupKeyViewState extends State<_SetupKeyView> {
  bool _copied = false;

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.setup.secret));
      if (!mounted) return;
      setState(() => _copied = true);
    } on Object {
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Could not copy. Select the key and copy it by hand.',
        type: ToneToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: TwoStepKeys.setupKey,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: mono.surface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SelectionArea(
            child: Text(
              widget.setup.secret,
              semanticsLabel: 'Authenticator setup key',
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 14,
                height: 22 / 14,
                letterSpacing: 1.0,
                color: mono.ink,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        ToneLink(
          key: TwoStepKeys.copyKey,
          color: ToneRole.device.accent(Theme.of(context).brightness),
          fontSize: 14,
          fontWeight: FontWeight.w600,
          padding: const EdgeInsets.only(bottom: 8),
          label: _copied ? 'Key copied' : 'Copy key',
          onTap: _copy,
        ),
      ],
    );
  }
}

/// The new backup codes, shown once, with a copy action.
class _RecoveryCodesView extends StatefulWidget {
  const _RecoveryCodesView({required this.codes});

  final List<String> codes;

  @override
  State<_RecoveryCodesView> createState() => _RecoveryCodesViewState();
}

class _RecoveryCodesViewState extends State<_RecoveryCodesView> {
  String _copied = 'Copy codes';

  Future<void> _copy() async {
    try {
      final cleared = await copySecret(widget.codes.join('\n'));
      if (!mounted) return;
      setState(
        () => _copied = cleared ? 'Copied for 1 minute' : 'Codes copied',
      );
    } on Object {
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Could not copy. Select the codes and copy them by hand.',
        type: ToneToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Save these codes now. They replace all previous codes and are shown '
          'only once.',
          style: context.toneBody.copyWith(fontSize: 13, height: 18 / 13),
        ),
        const SizedBox(height: 14),
        Container(
          key: TwoStepKeys.recoveryCodes,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            color: mono.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SelectionArea(
            child: Text(
              widget.codes.join('\n'),
              semanticsLabel: 'New backup codes',
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 14,
                height: 24 / 14,
                letterSpacing: 0.6,
                color: mono.ink,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        ToneLink(
          key: TwoStepKeys.copyCodes,
          color: ToneRole.device.accent(Theme.of(context).brightness),
          fontSize: 14,
          fontWeight: FontWeight.w600,
          padding: const EdgeInsets.only(bottom: 8),
          label: _copied,
          onTap: _copy,
        ),
      ],
    );
  }
}

/// Shown under the email code field: the code is on its way.
class _SentNote extends StatelessWidget {
  const _SentNote();

  @override
  Widget build(BuildContext context) {
    return Text(
      'A code is on its way. It can take a moment to arrive.',
      style: context.toneCaption.copyWith(fontSize: 12.5, height: 18 / 12.5),
    );
  }
}

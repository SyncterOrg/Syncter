import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/passkey_flows.dart';
import '../application/passkey_providers.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'passkey_browser_wait.dart';

abstract final class SecondStepKeys {
  static const tapNumber = ValueKey('account.second-step.tap-number');
  static const code = ValueKey('account.second-step.code');
  static const verify = ValueKey('account.second-step.verify');
  static const passkey = ValueKey('account.second-step.passkey');
  static const passkeyInBrowser = ValueKey(
    'account.second-step.passkey-in-browser',
  );
}

/// The number of digits of a two-step code: 6 from an authenticator app, 8 from
/// an email. A backup code has letters and no fixed length.
int? secondStepCodeLength(String method) => switch (method) {
  'totp' => 6,
  'email' => 8,
  _ => null,
};

/// The second step of a sign-in: every method the account offers, for a
/// password, a browser and a sign-in after a password reset.
class SecondStepScreen extends ConsumerStatefulWidget {
  const SecondStepScreen({
    super.key,
    required this.methods,
    required this.onSignedIn,
    required this.onBack,
  });

  /// What the server offers: `totp`, `email`, `device`, `passkey` and
  /// `recovery_code`.
  final List<String> methods;

  /// Goes on with the finished sign-in. An error it throws shows here.
  final Future<void> Function(AccountSignInStep step) onSignedIn;

  final VoidCallback onBack;

  @override
  ConsumerState<SecondStepScreen> createState() => _SecondStepScreenState();
}

class _SecondStepScreenState extends ConsumerState<SecondStepScreen> {
  static const _pollEvery = Duration(seconds: 2);

  final _code = TextEditingController();
  late String _method = _firstMethod();
  Timer? _tapTimer;
  bool _polling = false;
  String? _tapNumber;
  String? _error;
  String? _notice;
  bool _busy = false;

  EngineAccount get _account => ref.read(engineAccountProvider);

  /// The system's prompt closed without a passkey. The browser may have one.
  bool _offerBrowser = false;

  bool _offers(String method) => widget.methods.contains(method);

  /// The authenticator first, else the first method.
  String _firstMethod() {
    if (widget.methods.isEmpty || widget.methods.contains('totp')) {
      return 'totp';
    }
    return widget.methods.first;
  }

  @override
  void initState() {
    super.initState();
    if (_method == 'email' || _method == 'device') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _choose(_method);
      });
    }
  }

  @override
  void dispose() {
    _tapTimer?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _choose(String method) {
    _tapTimer?.cancel();
    _tapTimer = null;
    setState(() {
      _method = method;
      _tapNumber = null;
      _error = null;
      _notice = null;
      _code.clear();
    });
    if (method == 'email') unawaited(_sendEmailCode());
    if (method == 'device') unawaited(_requestTap());
  }

  /// Sends the email code. The server sends at most one every 60 seconds.
  Future<void> _sendEmailCode({bool again = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _account.signInEmailCode();
      if (mounted && again) setState(() => _notice = 'A new code was sent.');
    } on Object catch (error) {
      debugPrint('[SecondStepScreen] email code failed: $error');
      _show(error, "Couldn't send the code. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks the other devices to approve, then polls until one answers or the
  /// request ends.
  Future<void> _requestTap() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final tap = await _account.signInTapRequest();
      if (!mounted || _method != 'device') return;
      setState(() => _tapNumber = tap.number);
      _tapTimer?.cancel();
      _tapTimer = Timer.periodic(_pollEvery, (_) => unawaited(_pollTap()));
    } on Object catch (error) {
      debugPrint('[SecondStepScreen] tap request failed: $error');
      if (!mounted || _method != 'device') return;
      _endTap(
        accountErrorText(
          error,
          fallback: "Couldn't ask your other device. Try again.",
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pollTap() async {
    final timer = _tapTimer;
    if (_polling || timer == null) return;
    _polling = true;
    try {
      final status = await _account.signInTapStatus();
      if (!mounted || !identical(timer, _tapTimer)) return;
      switch (status) {
        case 'approved':
          timer.cancel();
          _tapTimer = null;
          await _finish(
            _account.signInTapApproved,
            "Couldn't sign you in. Try again.",
          );
          if (mounted) setState(() => _tapNumber = null);
        case 'denied':
          _endTap('Your other device said this sign-in is not you.');
        case 'expired':
          _endTap('That sign-in request expired. Try again.');
        default:
          if (_error != null) setState(() => _error = null);
      }
    } on Object catch (error) {
      debugPrint('[SecondStepScreen] tap status failed: $error');
      if (!mounted || !identical(timer, _tapTimer)) return;
      // A lost connection says nothing about the request: the wait goes on.
      if (error is FfiException && error.code == 'no_mfa_pending') {
        _endTap(accountErrorText(error, fallback: error.message));
        return;
      }
      setState(
        () => _error =
            "Couldn't check your other device. Syncter tries again by itself.",
      );
    } finally {
      _polling = false;
    }
  }

  /// The tap ended without a sign-in. The authenticator takes over when the
  /// account has one; otherwise the choices stay below the message.
  void _endTap(String message) {
    _tapTimer?.cancel();
    _tapTimer = null;
    setState(() {
      _tapNumber = null;
      if (_offers('totp')) _method = 'totp';
      _error = message;
    });
  }

  /// The second step with a passkey. A closed prompt leaves the choices as they
  /// were.
  Future<void> _usePasskey({bool inBrowser = false}) async {
    final platform = ref.read(passkeyPlatformProvider);
    await _finish(
      () => withPasskeyPrompt(
        context,
        (abort) => signInWithPasskeyFlow(
          engine: _account,
          platform: inBrowser ? platform.browser! : platform,
          abort: abort,
        ),
      ),
      "Couldn't sign you in with a passkey. Try again.",
    );
    if (mounted) setState(() => _offerBrowser = platform.browser != null);
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    await _finish(
      () => _account.signInMfa(code: code, method: _method),
      "Couldn't verify the code. Try again.",
    );
  }

  Future<void> _finish(
    Future<AccountSignInStep?> Function() answer,
    String fallback,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final step = await answer();
      if (step == null || !mounted) return;
      await widget.onSignedIn(step);
    } on Object catch (error) {
      debugPrint('[SecondStepScreen] second step failed: $error');
      _show(error, fallback);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(Object error, String fallback) {
    if (!mounted) return;
    setState(() => _error = accountErrorText(error, fallback: fallback));
  }

  @override
  Widget build(BuildContext context) {
    final byCode = _method != 'device' && _method != 'passkey';
    return ToneGateScaffold(
      title: 'Two-step verification',
      subtitle: switch (_method) {
        'device' => 'Approve this sign-in on your other device.',
        'email' => 'Enter the code we emailed you.',
        'recovery_code' => 'Enter one of your backup codes.',
        'passkey' => 'Use your passkey to finish signing in.',
        _ => 'Enter the 6-digit code from your authenticator app.',
      },
      onBack: widget.onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (byCode) ...[..._codeForm()] else ..._otherWay(context),
          const SizedBox(height: 16),
          ..._links(),
        ],
      ),
    );
  }

  List<Widget> _codeForm() {
    final backupCode = _method == 'recovery_code';
    return [
      ToneField(
        // A new field for each method: the keyboard and the length differ.
        key: ValueKey('account.second-step.field.$_method'),
        fieldKey: SecondStepKeys.code,
        controller: _code,
        label: 'Code',
        keyboardType: backupCode ? TextInputType.text : TextInputType.number,
        inputFormatters: backupCode
            ? null
            : [FilteringTextInputFormatter.digitsOnly],
        maxLength: secondStepCodeLength(_method),
        autofocus: true,
        errorText: _error,
        onFieldSubmitted: (_) => _verify(),
      ),
      if (_notice != null) ...[
        const SizedBox(height: 12),
        Text(_notice!, style: context.toneBody),
      ],
      const SizedBox(height: 24),
      ToneButton(
        key: SecondStepKeys.verify,
        label: 'Verify',
        expand: true,
        loading: _busy,
        onPressed: _busy ? null : _verify,
      ),
    ];
  }

  /// The two steps without a code: the number for the other device, or the
  /// passkey prompt, which the browser opens only on a tap.
  List<Widget> _otherWay(BuildContext context) {
    return [
      if (_tapNumber != null)
        Text(
          _tapNumber!,
          key: SecondStepKeys.tapNumber,
          textAlign: TextAlign.center,
          style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 32),
        ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        ToneErrorNote(_error!),
      ],
      if (_method == 'passkey') ...[
        const SizedBox(height: 12),
        ToneButton(
          key: SecondStepKeys.passkey,
          label: 'Use a passkey',
          expand: true,
          loading: _busy,
          onPressed: _busy ? null : () => unawaited(_usePasskey()),
        ),
      ],
    ];
  }

  List<Widget> _links() {
    return [
      if (_method == 'device' && _tapNumber == null)
        _link('Ask again', () => _choose('device')),
      if (_method == 'email')
        _link('Send a new code', () => unawaited(_sendEmailCode(again: true))),
      if (_method != 'passkey' && _offers('passkey'))
        _link(
          'Use a passkey',
          () => unawaited(_usePasskey()),
          key: SecondStepKeys.passkey,
        ),
      if (_offerBrowser)
        _link(
          'Use a passkey in your browser',
          () => unawaited(_usePasskey(inBrowser: true)),
          key: SecondStepKeys.passkeyInBrowser,
        ),
      if (_method != 'totp' && _offers('totp'))
        _link('Use your authenticator app', () => _choose('totp')),
      if (_method != 'device' && _offers('device'))
        _link('Approve on another device', () => _choose('device')),
      if (_method != 'email' && _offers('email'))
        _link('Use email code instead', () => _choose('email')),
      if (_method != 'recovery_code' && _offers('recovery_code'))
        _link('Use a backup code', () => _choose('recovery_code')),
    ];
  }

  Widget _link(String label, VoidCallback onTap, {Key? key}) => ToneGateLink(
    key: key,
    label: label,
    alignEnd: true,
    bottomGap: 6,
    onTap: _busy ? null : onTap,
  );
}

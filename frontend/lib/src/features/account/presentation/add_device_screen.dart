import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/account_status_provider.dart';
import '../application/passkey_flows.dart';
import '../application/passkey_providers.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'passkey_browser_wait.dart';
import 'start_over_screen.dart';

abstract final class AddDeviceKeys {
  static const number = ValueKey('account.add-device.number');
  static const requestAgain = ValueKey('account.add-device.request-again');
  static const secret = ValueKey('account.add-device.secret');
  static const open = ValueKey('account.add-device.open');
  static const startOver = ValueKey('account.add-device.start-over');
  static const passkey = ValueKey('account.add-device.passkey');
  static const passkeyInBrowser = ValueKey(
    'account.add-device.passkey-in-browser',
  );
}

enum _DeviceStage { waiting, failed, expired, options, recoveryKey, password }

/// A new device without the account keys. It shows a number that a signed-in
/// device approves, or opens the keys with the recovery key or the password.
/// Pops `true` once the keys are open on this device, `false` on cancel.
class AddDeviceScreen extends ConsumerStatefulWidget {
  const AddDeviceScreen({super.key, this.signedInBefore = false});

  /// The device was signed in already when this screen opened. Leaving then
  /// keeps the session; after a sign-in it ends the unfinished one.
  final bool signedInBefore;

  @override
  ConsumerState<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends ConsumerState<AddDeviceScreen> {
  static const _pollEvery = Duration(seconds: 3);

  final _secret = TextEditingController();
  Timer? _timer;
  bool _polling = false;
  bool _busy = false;

  /// The system's prompt was tried. The browser may have another passkey.
  bool _offerBrowser = false;
  bool _finished = false;
  bool _leaving = false;

  _DeviceStage _stage = _DeviceStage.waiting;
  _DeviceStage _returnStage = _DeviceStage.waiting;
  AccountApproval? _approval;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _request());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    if (_busy) return;
    _timer?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final approval = await ref.read(engineAccountProvider).requestApproval();
      if (!mounted) return;
      setState(() {
        _approval = approval;
        _showRequestStage(_DeviceStage.waiting);
      });
      if (_stage == _DeviceStage.waiting) {
        _timer = Timer.periodic(_pollEvery, (_) => _poll());
      }
    } on Object catch (error) {
      debugPrint('[AddDeviceScreen] request failed: $error');
      if (!mounted) return;
      setState(() {
        _showRequestStage(_DeviceStage.failed);
        if (_stage != _DeviceStage.failed) return;
        _error = accountErrorText(
          error,
          fallback: "Couldn't ask your other device. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Shows how the request stands. A person who went on to another way finds it
  /// when they come back.
  void _showRequestStage(_DeviceStage stage) {
    switch (_stage) {
      case _DeviceStage.options ||
          _DeviceStage.recoveryKey ||
          _DeviceStage.password:
        _returnStage = stage;
      default:
        _stage = stage;
    }
  }

  Future<void> _poll() async {
    final approval = _approval;
    if (_polling || approval == null || _finished) return;
    _polling = true;
    try {
      final status = await ref
          .read(engineAccountProvider)
          .approvalStatus(approval.id);
      // An answer that arrives while the person opens the keys another way must
      // not take their screen away.
      if (!mounted || _timer == null) return;
      switch (status.status) {
        case 'approved':
          if (status.bundleOpen) {
            await _finish(true);
          } else {
            _showExpiredOrError(
              "Couldn't open your account keys on this device. Try another way.",
            );
          }
        case 'denied':
          _showExpiredOrError(
            'Your other device turned this request down. Request again to retry.',
          );
        case 'expired':
          _showExpiredOrError(null);
        default:
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          if (approval.expiresAt > 0 && now >= approval.expiresAt) {
            _showExpiredOrError(null);
          } else {
            setState(() {});
          }
      }
    } on Object catch (error) {
      // A failed poll keeps the wait going; the next poll retries.
      debugPrint('[AddDeviceScreen] poll failed: $error');
    } finally {
      _polling = false;
    }
  }

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  void _showExpiredOrError(String? message) {
    _stopPolling();
    setState(() {
      _stage = _DeviceStage.expired;
      _error = message;
    });
  }

  /// Leaves once, whichever way opened the keys first.
  Future<void> _finish(bool opened) async {
    if (_finished) return;
    _finished = true;
    _stopPolling();
    if (!widget.signedInBefore) {
      _pop(opened);
      return;
    }
    if (opened) {
      await completeAccountFlow(ref, Navigator.of(context));
      return;
    }
    _pop(false);
  }

  void _pop(bool opened) => Navigator.of(context).pop(opened);

  void _useAnotherWay() {
    _stopPolling();
    setState(() {
      _returnStage = _stage;
      _stage = _DeviceStage.options;
      _error = null;
    });
  }

  Future<void> _cancel() async {
    if (_leaving) return;
    if (widget.signedInBefore) {
      await _finish(false);
      return;
    }
    _leaving = true;
    _stopPolling();
    setState(() => _error = null);
    try {
      await ref.read(engineAccountProvider).signOutThisDevice();
      if (mounted) await _finish(false);
    } on Object catch (error) {
      debugPrint('[AddDeviceScreen] sign-out on cancel failed: $error');
      if (!mounted) return;
      if (error is FfiException && error.code == 'keys_not_moved') {
        // A sign-out would lose the keys of this device's own backups. So it
        // stays signed in, and Settings offers to add it later.
        _finished = true;
        await completeAccountFlow(
          ref,
          Navigator.of(context),
          keysMissing: true,
        );
        return;
      }
      setState(() {
        _stage = _DeviceStage.failed;
        _error = accountErrorText(
          error,
          fallback: "Couldn't sign out this device. Try again.",
        );
      });
    } finally {
      _leaving = false;
    }
  }

  void _back() {
    if (_stage == _DeviceStage.options) {
      setState(() {
        _stage = _returnStage;
        _error = null;
      });
      if (_stage == _DeviceStage.waiting) {
        _timer = Timer.periodic(_pollEvery, (_) => _poll());
        unawaited(_poll());
      }
      return;
    }
    if (_stage == _DeviceStage.recoveryKey || _stage == _DeviceStage.password) {
      setState(() {
        _stage = _DeviceStage.options;
        _error = null;
        _secret.clear();
      });
      return;
    }
    unawaited(_cancel());
  }

  /// Opens the keys with a passkey that has a key copy. A cancel stays here.
  Future<void> _openWithPasskey({bool inBrowser = false}) async {
    if (_busy) return;
    final platform = ref.read(passkeyPlatformProvider);
    setState(() {
      _busy = true;
      _error = null;
      _offerBrowser = platform.browser != null;
    });
    try {
      final opened = await withPasskeyPrompt(
        context,
        (abort) => unlockWithPasskeyFlow(
          engine: ref.read(engineAccountProvider),
          platform: inBrowser ? platform.browser! : platform,
          abort: abort,
        ),
      );
      if (!mounted) return;
      if (opened) {
        await _finish(true);
        return;
      }
    } on Object catch (error) {
      debugPrint('[AddDeviceScreen] passkey open failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't open your account keys. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openWithSecret() async {
    if (_busy) return;
    // A password counts as typed, also with a space at its end.
    final value = _stage == _DeviceStage.password
        ? _secret.text
        : _secret.text.trim();
    if (value.isEmpty) {
      setState(() => _error = 'Enter a value to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final account = ref.read(engineAccountProvider);
    try {
      final opened = _stage == _DeviceStage.password
          ? await account.unlockWithPassword(value)
          : await account.unlockWithRecoveryKey(value);
      if (!mounted) return;
      if (opened) {
        _secret.clear();
        await _finish(true);
        return;
      }
      setState(
        () => _error = "Couldn't open your account keys on this device.",
      );
    } on Object catch (error) {
      debugPrint('[AddDeviceScreen] open failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't open your account keys. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The system's back does what the arrow does: the unfinished sign-in ends.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: _buildStage(context),
    );
  }

  Widget _buildStage(BuildContext context) {
    return switch (_stage) {
      _DeviceStage.waiting => _buildWaiting(context),
      _DeviceStage.failed => _buildExpired(),
      _DeviceStage.expired => _buildExpired(),
      _DeviceStage.options => _buildOptions(),
      _DeviceStage.recoveryKey => _buildSecret(
        title: 'Enter recovery key',
        subtitle: 'Enter the recovery key from your account.',
        label: 'Recovery key',
        obscure: false,
      ),
      _DeviceStage.password => _buildSecret(
        title: 'Enter your password',
        subtitle: 'Use the password for your Syncter account.',
        label: 'Password',
        obscure: true,
      ),
    };
  }

  /// Waiting text with the time left before the request expires.
  String _waitingText() {
    final expiresAt = _approval?.expiresAt ?? 0;
    if (expiresAt <= 0) return 'Waiting...';
    final left = expiresAt - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (left <= 0) return 'Waiting...';
    final minutes = left ~/ 60;
    final seconds = (left % 60).toString().padLeft(2, '0');
    return 'Waiting... $minutes:$seconds left';
  }

  Widget _buildWaiting(BuildContext context) {
    final number = _approval?.number ?? '';
    return ToneGateScaffold(
      title: 'Approve on your other device',
      subtitle: 'Open Syncter on your other device and pick this number.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (number.isNotEmpty)
            Container(
              key: AddDeviceKeys.number,
              height: 120,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: context.mono.line),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                number,
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 48,
                  fontWeight: FontWeight.w500,
                  color: context.mono.ink,
                ),
              ),
            ),
          const SizedBox(height: 16),
          Center(child: Text(_waitingText(), style: context.toneBody)),
          if (_error != null) ...[
            const SizedBox(height: 16),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneGateLink(
            label: 'Use another way',
            alignEnd: true,
            bottomGap: 0,
            onTap: _useAnotherWay,
          ),
        ],
      ),
    );
  }

  Widget _buildExpired() {
    return ToneGateScaffold(
      title: _stage == _DeviceStage.failed
          ? "Couldn't add this device"
          : 'This request expired',
      subtitle: _error ?? 'Approval requests expire after 5 minutes.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneButton(
            key: AddDeviceKeys.requestAgain,
            label: 'Request again',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _request,
          ),
          const SizedBox(height: 16),
          ToneGateLink(
            label: 'Use another way',
            alignEnd: true,
            bottomGap: 0,
            onTap: _useAnotherWay,
          ),
        ],
      ),
    );
  }

  Widget _buildOptions() {
    final hasPassword =
        ref.watch(engineAccountStatusProvider).asData?.value.hasPassword ??
        true;
    // A passkey opens the keys only when it has a key copy.
    final hasKeyPasskey =
        ref
            .watch(accountPasskeysProvider)
            .asData
            ?.value
            .any((key) => key.prfCopy) ??
        false;
    return ToneGateScaffold(
      title: 'Open your backups',
      subtitle: 'Use one of these if no other device can approve this one.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasKeyPasskey) ...[
            ToneButton(
              key: AddDeviceKeys.passkey,
              label: 'Use a passkey',
              kind: ToneButtonKind.secondary,
              expand: true,
              loading: _busy,
              onPressed: _busy ? null : _openWithPasskey,
            ),
            const SizedBox(height: 12),
            if (_offerBrowser) ...[
              ToneButton(
                key: AddDeviceKeys.passkeyInBrowser,
                label: 'Use a passkey in your browser',
                kind: ToneButtonKind.secondary,
                expand: true,
                onPressed: _busy
                    ? null
                    : () => unawaited(_openWithPasskey(inBrowser: true)),
              ),
              const SizedBox(height: 12),
            ],
          ],
          ToneButton(
            label: 'Enter recovery key',
            kind: ToneButtonKind.secondary,
            expand: true,
            onPressed: () => setState(() {
              _stage = _DeviceStage.recoveryKey;
              _error = null;
            }),
          ),
          // An account without a password has no password way to open its keys.
          if (hasPassword) ...[
            const SizedBox(height: 12),
            ToneButton(
              label: 'Use password',
              kind: ToneButtonKind.secondary,
              expand: true,
              onPressed: () => setState(() {
                _stage = _DeviceStage.password;
                _error = null;
              }),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneGateLink(
            key: AddDeviceKeys.startOver,
            label: 'Start over',
            alignEnd: true,
            bottomGap: 0,
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const StartOverScreen()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSecret({
    required String title,
    required String subtitle,
    required String label,
    required bool obscure,
  }) {
    return ToneGateScaffold(
      title: title,
      subtitle: subtitle,
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: AddDeviceKeys.secret,
            controller: _secret,
            label: label,
            obscureText: obscure,
            autofocus: true,
            errorText: _error,
            onFieldSubmitted: (_) => _openWithSecret(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: AddDeviceKeys.open,
            label: 'Open',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _openWithSecret,
          ),
        ],
      ),
    );
  }
}

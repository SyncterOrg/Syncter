import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../activity/application/job_results.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class ApprovalKeys {
  static ValueKey<String> number(String value) =>
      ValueKey('account.approval.number.$value');
  static const notMe = ValueKey('account.approval.not-me');
}

/// Shows the approval sheet on a signed-in device when a new device asks to
/// sign in. It checks at start, on resume and every [pollEvery] while the app
/// is open, and it stops checking on dispose.
class AccountApprovalWatcher extends ConsumerStatefulWidget {
  const AccountApprovalWatcher({
    super.key,
    required this.child,
    this.pollEvery = const Duration(seconds: 20),
  });

  final Widget child;
  final Duration pollEvery;

  @override
  ConsumerState<AccountApprovalWatcher> createState() =>
      _AccountApprovalWatcherState();
}

class _AccountApprovalWatcherState extends ConsumerState<AccountApprovalWatcher>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _checking = false;
  bool _sheetOpen = false;
  final Set<String> _answered = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    _timer = Timer.periodic(widget.pollEvery, (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  /// Looks for a waiting device. Needs a session with the keys open here: only
  /// then can this device seal the keys to the new one.
  Future<void> _check() async {
    if (_checking || _sheetOpen || !mounted) return;
    _checking = true;
    try {
      final account = ref.read(engineAccountProvider);
      final status = await account.status();
      if (!status.signedIn || !status.bundleOpen) return;
      final requests = await account.approvalList();
      final pending = [
        for (final request in requests)
          if (!_answered.contains(request.id)) request,
      ];
      if (pending.isEmpty) return;
      final next = pending.first;
      final context = rootNavigatorKey.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      _sheetOpen = true;
      final answer = await showToneSheet<String>(
        context,
        title: 'New sign-in',
        subtitle: _subtitle(next),
        barrierDismissible: false,
        showClose: true,
        builder: (sheetContext) => _ApprovalBody(
          request: next,
          onDone: (outcome) => Navigator.of(sheetContext).pop(outcome),
        ),
      );
      _sheetOpen = false;
      if (answer != null) _answered.add(next.id);
    } on Object catch (error) {
      _sheetOpen = false;
      // A failed check waits for the next one.
      debugPrint('[AccountApprovalWatcher] check failed: $error');
    } finally {
      _checking = false;
    }
  }

  String _subtitle(AccountApprovalRequest request) {
    final place = request.city.isEmpty
        ? request.deviceName
        : '${request.deviceName} · ${request.city}';
    if (request.kind == 'sign_in') {
      return '$place is signing in to your account. Pick the number shown on it.';
    }
    return '$place. Pick the number shown on the new device.';
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The answers that mean nobody can answer this request any more: another
/// device did, or its time ran out.
const _requestIsOver = {
  'approval_not_found',
  'approval_resolved',
  'approval_expired',
};

/// The three numbers and "That's not me". Pops `approved` or `denied` when the
/// engine has answered, and `closed` with a toast when the request is over; any
/// other refused answer stays on the sheet with its text.
class _ApprovalBody extends ConsumerStatefulWidget {
  const _ApprovalBody({required this.request, required this.onDone});

  final AccountApprovalRequest request;
  final ValueChanged<String> onDone;

  @override
  ConsumerState<_ApprovalBody> createState() => _ApprovalBodyState();
}

class _ApprovalBodyState extends ConsumerState<_ApprovalBody> {
  String? _error;
  bool _busy = false;

  Future<void> _respond({String? number, bool notMe = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await ref
          .read(engineAccountProvider)
          .approvalRespond(
            approvalId: widget.request.id,
            number: number,
            notMe: notMe,
          );
      if (!mounted) return;
      widget.onDone(status);
    } on Object catch (error) {
      debugPrint('[ApprovalSheet] respond failed: $error');
      if (!mounted) return;
      final text = accountErrorText(
        error,
        fallback: "Couldn't answer the request. Try again.",
      );
      if (error is FfiException && _requestIsOver.contains(error.code)) {
        unawaited(
          ref
              .read(jobResultsProvider.notifier)
              .report(message: text, type: ToneToastType.info),
        );
        widget.onDone('closed');
        return;
      }
      setState(() {
        _busy = false;
        _error = text;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final number in widget.request.numbers)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    key: ApprovalKeys.number(number),
                    onTap: _busy ? null : () => _respond(number: number),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      height: 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border.all(color: mono.line),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        number,
                        style: TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 18,
                          color: mono.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ToneErrorNote(_error!, size: 13),
        ],
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.center,
          child: ToneGateLink(
            key: ApprovalKeys.notMe,
            label: "That's not me",
            bottomGap: 0,
            onTap: _busy ? null : () => _respond(notMe: true),
          ),
        ),
      ],
    );
  }
}

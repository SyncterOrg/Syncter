import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../application/restore_approval_requests.dart';
import '../application/workspace_admin_providers.dart';
import '../data/engine_account.dart';
import '../data/workspace_admin_models.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class RestoreKeys {
  static const ask = ValueKey('account.restore.ask');
  static const start = ValueKey('account.restore.start');
  static const back = ValueKey('account.restore.back');
  static const approve = ValueKey('account.restore.approve');
  static const decline = ValueKey('account.restore.decline');
}

/// Asks for approval when the workspace's policy requires it. Personal backups
/// and workspaces that ask no approval return true at once. Returns true when
/// the approved grant was spent and the restore may run, so call it as the
/// last step before the work starts.
Future<bool> requireRestoreApproval(
  BuildContext context,
  WidgetRef ref, {
  required String workspaceId,
  required RestoreRequestDetails details,
}) async {
  if (workspaceId.isEmpty) return true;
  final approval = await ref
      .read(engineAccountProvider)
      .restoreApproval(workspaceId);
  if (!approval.required) return true;
  final approvers = approval.approvers;
  if (approvers.isEmpty) {
    // Approval is on but every approver left: stop rather than let it through.
    throw const FfiException(
      'Nobody can approve restores in this workspace right now. Ask an admin to choose an approver.',
      code: 'approver_missing',
    );
  }
  if (!context.mounted) return false;
  final used = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => RestoreApprovalScreen(
        workspaceId: workspaceId,
        details: details,
        approvers: approvers,
      ),
    ),
  );
  return used == true;
}

/// Copy for a restore that stopped because its approval could not be checked.
String approvalErrorText(Object error) {
  // Written for the person who restores; the shared text for this code is for
  // the admin who picks approvers.
  if (error is FfiException && error.code == 'approver_missing') {
    return error.message;
  }
  return accountErrorText(
    error,
    fallback: "Couldn't check approval. Try again.",
  );
}

/// Copy for a failed use of an approval. An approval that expired before
/// use gets its own text; other failures use the shared account text.
String _useErrorText(Object error) {
  if (error is FfiException && error.code == 'grant_expired') {
    return 'This approval has expired. Ask for approval again.';
  }
  if (error is FfiException && error.code == 'grant_used') {
    return 'This approval was already used. Ask for approval again.';
  }
  return accountErrorText(
    error,
    fallback: "Couldn't start the restore. Try again.",
  );
}

/// Asks before items leave a workspace backup version (copy out, download of
/// a single file on the web, bulk download of a selection). Personal backups
/// never ask. Returns true when the approved request may run.
Future<bool> requireCopyOutApproval(
  BuildContext context,
  WidgetRef ref, {
  required String backupId,
  required String backupName,
  required List<String> paths,
}) async {
  final workspaceId = await ref.read(
    backupWorkspaceIdProvider(backupId).future,
  );
  if (!context.mounted) return false;
  return requireRestoreApproval(
    context,
    ref,
    workspaceId: workspaceId,
    details: RestoreRequestDetails(
      backupId: backupId,
      backupName: backupName,
      scope: 'copy_out',
      paths: paths,
      itemCount: paths.length,
    ),
  );
}

String _scopeAsk(String scope) => switch (scope) {
  'whole_backup' => 'Ask an admin to approve a whole-backup restore.',
  'bulk_download' => 'Ask an admin to approve a whole-backup download.',
  'copy_out' => 'Ask an admin to approve copying these items out.',
  'password_key' =>
    'Ask an admin to approve a password that opens the whole backup.',
  _ => 'Ask an admin to approve this restore.',
};

String scopeLabel(String scope) => switch (scope) {
  'whole_backup' => 'Whole backup',
  'bulk_download' => 'Whole-backup download',
  'copy_out' => 'Copy out',
  'password_key' => 'New password for the whole backup',
  _ => 'Restore',
};

String _lifetimeLine(String lifetime) => switch (lifetime) {
  'one_use' => 'Restore can start once.',
  '7d' => 'Restore can start for 7 days.',
  'unlimited' => 'Restore can start at any time.',
  _ => 'Restore can start for 24 hours.',
};

String _approverLifetime(String lifetime) => switch (lifetime) {
  'one_use' => 'Covers a single restore.',
  '7d' => 'Approval lasts 7 days after you approve.',
  'unlimited' => 'Approval never expires.',
  _ => 'Approval lasts 24 hours after you approve.',
};

String _namesOf(List<String> names) {
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// The member side of a restore that needs approval: ask, wait, then start
/// once approved. Pops true only after the grant is spent.
class RestoreApprovalScreen extends ConsumerStatefulWidget {
  const RestoreApprovalScreen({
    super.key,
    required this.workspaceId,
    required this.details,
    required this.approvers,
    this.pollEvery = const Duration(seconds: 5),
  });

  final String workspaceId;
  final RestoreRequestDetails details;
  final List<RestoreApprover> approvers;
  final Duration pollEvery;

  @override
  ConsumerState<RestoreApprovalScreen> createState() =>
      _RestoreApprovalScreenState();
}

enum _Stage { ask, waiting, approved, denied }

class _RestoreApprovalScreenState extends ConsumerState<RestoreApprovalScreen> {
  _Stage _stage = _Stage.ask;
  WorkspaceRestoreRequest? _request;
  String _error = '';
  bool _busy = false;
  Timer? _poll;
  late final RestoreApprovalRequests _requests;

  @override
  void initState() {
    super.initState();
    _requests = ref.read(restoreApprovalRequestsProvider);
    unawaited(_resume());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// Goes on with the request sent for the same work before, if there is one.
  Future<void> _resume() async {
    _busy = true;
    WorkspaceRestoreRequest? request;
    try {
      request = await _requests.find(widget.workspaceId, widget.details);
    } on Object catch (error) {
      debugPrint('[RestoreApprovalScreen] resume failed: $error');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (request != null) _show(request);
  }

  void _show(WorkspaceRestoreRequest request) {
    setState(() {
      _request = request;
      _stage = request.pending
          ? _Stage.waiting
          : request.denied
          ? _Stage.denied
          : _Stage.approved;
    });
    _poll?.cancel();
    if (request.pending) {
      _poll = Timer.periodic(widget.pollEvery, (_) => unawaited(_check()));
    }
    // The person sees the answer now; the next try asks again.
    if (request.denied) {
      unawaited(_requests.forget(widget.workspaceId, widget.details));
    }
  }

  Future<void> _ask() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final request = await ref
          .read(engineAccountProvider)
          .restoreRequestCreate(
            workspaceId: widget.workspaceId,
            details: widget.details,
          );
      await _requests.remember(widget.workspaceId, widget.details, request.id);
      if (!mounted) return;
      _show(request);
    } on Object catch (error) {
      debugPrint('[RestoreApprovalScreen] request failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't send the request. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() async {
    final request = _request;
    if (request == null || _busy) return;
    try {
      final now = await ref
          .read(engineAccountProvider)
          .restoreStatus(
            workspaceId: widget.workspaceId,
            requestId: request.id,
          );
      if (!mounted) return;
      if (now.pending) return;
      _show(now);
    } on Object catch (error) {
      // Keep waiting; the next check tries again.
      debugPrint('[RestoreApprovalScreen] status failed: $error');
    }
  }

  Future<void> _start() async {
    final request = _request;
    if (_busy || request == null) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await ref
          .read(engineAccountProvider)
          .restoreUse(workspaceId: widget.workspaceId, requestId: request.id);
      if (request.lifetime == 'one_use') {
        await _requests.forget(widget.workspaceId, widget.details);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      debugPrint('[RestoreApprovalScreen] use failed: $error');
      // An approval that is over leaves only a new request.
      final over =
          error is FfiException &&
          const {
            'grant_expired',
            'grant_used',
            'request_not_found',
          }.contains(error.code);
      if (over) await _requests.forget(widget.workspaceId, widget.details);
      if (!mounted) return;
      setState(() {
        _error = _useErrorText(error);
        if (over) _stage = _Stage.ask;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final names = [for (final a in widget.approvers) a.email];
    return ToneGateScaffold(
      title: 'Restore',
      subtitle: widget.details.backupName,
      onBack: () => Navigator.of(context).maybePop(false),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          switch (_stage) {
            _Stage.ask => ToneCard(
              child: ToneListRow(
                title: 'Needs approval',
                subtitle: _scopeAsk(widget.details.scope),
                trailingChevron: false,
              ),
            ),
            _Stage.waiting => ToneCard(
              child: ToneListRow(
                key: const ValueKey('account.restore.waiting'),
                title: 'Waiting for an approver',
                subtitle:
                    "${_namesOf(names)} ${names.length == 1 ? 'was' : 'were'} asked. You'll see the result here.",
                trailingChevron: false,
              ),
            ),
            _Stage.approved => Column(
              children: [
                const SizedBox(height: 8),
                const ToneIllustration(ToneIllustrationSubject.done, size: 140),
                const SizedBox(height: 12),
                _StageTitle('Restore approved'),
                ToneNote(_lifetimeLine(_request?.lifetime ?? '24h')),
              ],
            ),
            _Stage.denied => Column(
              children: [
                const SizedBox(height: 8),
                const ToneIllustration(
                  ToneIllustrationSubject.error,
                  size: 140,
                ),
                const SizedBox(height: 12),
                _StageTitle('Restore declined'),
                const ToneNote('This restore was declined.'),
              ],
            ),
          },
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error, size: 13),
          ],
          const SizedBox(height: 20),
          switch (_stage) {
            _Stage.ask => ToneButton(
              key: RestoreKeys.ask,
              label: 'Ask an admin',
              expand: true,
              onPressed: _busy ? null : _ask,
            ),
            _Stage.approved => ToneButton(
              key: RestoreKeys.start,
              label: 'Start restore',
              expand: true,
              onPressed: _busy ? null : _start,
            ),
            _Stage.denied => ToneButton(
              key: RestoreKeys.back,
              label: 'Back',
              expand: true,
              onPressed: () => Navigator.of(context).pop(false),
            ),
            _Stage.waiting => const SizedBox.shrink(),
          },
        ],
      ),
    );
  }
}

/// Pending restore requests of the workspace, for the approvers.
class RestoreRequestsScreen extends ConsumerWidget {
  const RestoreRequestsScreen({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requests = ref.watch(restoreRequestsForProvider(workspaceId));
    return ToneGateScaffold(
      title: 'Restore requests',
      subtitle: 'Approve or decline restores asked for by members.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (requests.hasError)
            ToneErrorNote(
              accountErrorText(
                requests.error!,
                fallback: "Couldn't load the requests. Try again.",
              ),
              size: 13,
            )
          else if (!requests.hasValue)
            const Center(child: CircularProgressIndicator())
          else if (requests.value!.where((r) => r.pending).isEmpty)
            const ToneNote('No restore requests.')
          else
            ToneCard(
              child: Column(
                children: [
                  for (final r in requests.value!.where((r) => r.pending))
                    ToneListRow(
                      key: ValueKey('account.restore.request.${r.id}'),
                      title: '${r.requesterEmail} wants to restore',
                      subtitle: r.details == null
                          ? "What they want can't be shown here"
                          : '${r.details!.backupName} · ${scopeLabel(r.details!.scope)}',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RestoreRequestScreen(
                            workspaceId: workspaceId,
                            request: r,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One request, with approve and decline.
class RestoreRequestScreen extends ConsumerStatefulWidget {
  const RestoreRequestScreen({
    super.key,
    required this.workspaceId,
    required this.request,
  });

  final String workspaceId;
  final WorkspaceRestoreRequest request;

  @override
  ConsumerState<RestoreRequestScreen> createState() =>
      _RestoreRequestScreenState();
}

class _RestoreRequestScreenState extends ConsumerState<RestoreRequestScreen> {
  bool _busy = false;

  Future<void> _answer({required bool approve}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(engineAccountProvider)
          .restoreAnswer(
            workspaceId: widget.workspaceId,
            requestId: widget.request.id,
            approve: approve,
          );
      ref.invalidate(restoreRequestsForProvider(widget.workspaceId));
      if (!mounted) return;
      Navigator.of(context).maybePop();
      showToneToast(
        context,
        message: approve
            ? "${widget.request.requesterEmail}'s restore was approved"
            : "${widget.request.requesterEmail}'s restore was declined",
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[RestoreRequestScreen] answer failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: accountErrorText(
          error,
          fallback: "Couldn't answer. Try again.",
        ),
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final details = r.details;
    return ToneGateScaffold(
      title: 'Restore request',
      subtitle: 'From ${r.requesterEmail}',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneCard(
            child: ToneListRow(
              title: '${r.requesterEmail} wants to restore',
              subtitle: details == null
                  ? "This device couldn't open what they want to restore. Ask them before you approve."
                  : '${details.backupName} · ${scopeLabel(details.scope)}',
              trailingChevron: false,
            ),
          ),
          const SizedBox(height: 8),
          ToneNote(_approverLifetime(r.lifetime)),
          const SizedBox(height: 16),
          ToneButton(
            key: RestoreKeys.approve,
            label: 'Approve',
            expand: true,
            onPressed: _busy ? null : () => _answer(approve: true),
          ),
          const SizedBox(height: 12),
          ToneButton(
            key: RestoreKeys.decline,
            label: 'Decline',
            kind: ToneButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : () => _answer(approve: false),
          ),
        ],
      ),
    );
  }
}

class _StageTitle extends StatelessWidget {
  const _StageTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleLarge,
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/bridge_platform.dart';
import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'hand_over_screen.dart';

abstract final class DeleteAccountKeys {
  static const row = ValueKey('account.delete.row');
  static const handOver = ValueKey('account.delete.hand-over');
  static const deleteBackups = ValueKey('account.delete.backups');
  static const confirm = ValueKey('account.delete.confirm');
  static const cancel = ValueKey('account.delete.cancel');
}

/// Runs the engine's account deletion. Injected so tests can cancel without
/// the native library.
typedef DeleteCancel = Future<void> Function();

/// Delete account (AC-11). The review sheet asks one thing: whether backups at
/// storage go too. There is no password or code step. A workspace the person
/// owns blocks the row until it is handed over (AC-13).
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key, this.cancel});

  /// Stops the running deletion (kind `account_delete`). Defaults to the
  /// engine's job cancel.
  final DeleteCancel? cancel;

  @override
  ConsumerState<DeleteAccountScreen> createState() =>
      _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  DeleteCheck? _check;
  String? _error;
  bool _loading = false;
  bool _deleting = false;
  bool _deleteBackups = false;
  ({int total, int done})? _progress;
  Timer? _progressTimer;
  bool _polling = false;

  @override
  void dispose() {
    _stopProgressPolling();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  EngineAccount get _account => ref.read(engineAccountProvider);

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final check = await _account.deleteCheck();
      if (!mounted) return;
      setState(() => _check = check);
    } on Object catch (error) {
      debugPrint('[DeleteAccountScreen] check failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't check your account. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handOver(List<OwnedWorkspace> workspaces) async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => HandOverScreen(workspaces: workspaces),
      ),
    );
    if (done == true) await _load();
  }

  Future<void> _review() async {
    final check = _check;
    if (check == null) return;
    final storages = check.storages;
    await showToneSheet<void>(
      context,
      title: 'Delete account?',
      subtitle: 'Deletes your account and its keys at once. There is no undo.',
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToneCheckboxRow(
              key: DeleteAccountKeys.deleteBackups,
              value: _deleteBackups,
              label: 'Also delete backups at storage',
              subtitle: storages.isEmpty
                  ? null
                  : '${_joinNames(storages)} copies.',
              onChanged: (value) {
                setSheet(() {});
                setState(() => _deleteBackups = value);
              },
            ),
            const SizedBox(height: 16),
            ToneButton(
              key: DeleteAccountKeys.confirm,
              label: 'Delete account',
              kind: ToneButtonKind.danger,
              expand: true,
              onPressed: () {
                Navigator.of(sheetContext).pop();
                unawaited(_delete());
              },
            ),
            const SizedBox(height: 12),
            ToneGateLink(
              label: 'Not now',
              bottomGap: 0,
              onTap: () => Navigator.of(sheetContext).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete() async {
    if (_deleting) return;
    setState(() {
      _deleting = true;
      _error = null;
      _progress = null;
    });
    _startProgressPolling();
    try {
      await _account.deleteAccount(deleteBackups: _deleteBackups);
      _stopProgressPolling();
      if (!mounted) return;
      await _forgetDeleted(const []);
      if (!mounted) return;
      await completeAccountFlow(ref, Navigator.of(context));
    } on BackupsNotDeletedException catch (error) {
      _stopProgressPolling();
      debugPrint(
        '[DeleteAccountScreen] stopped: ${error.names.length} left, '
        'cancelled ${error.cancelled}',
      );
      if (!mounted) return;
      setState(() => _deleting = false);
      await _forgetDeleted(error.deletedIds);
      // The reload clears errors, so the message is set after it.
      await _load();
      if (!mounted) return;
      setState(() {
        _error = error.cancelled
            ? 'Deleting was cancelled. Your account was kept.'
            : 'These backups could not be deleted at storage: '
                  '${_joinNames(error.names)}. Your account was kept.';
      });
    } on Object catch (error) {
      _stopProgressPolling();
      debugPrint('[DeleteAccountScreen] delete failed: $error');
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = error is FfiException && error.code == 'keys_not_moved'
            ? "Some backups on this device aren't in your account yet. "
                  'Connect to the internet, then delete your account.'
            : accountErrorText(
                error,
                fallback: "Couldn't delete your account. Try again.",
              );
      });
    }
  }

  /// Backups the engine deleted leave the app's own list at once, also when
  /// the deletion stopped half way. Files are not touched here.
  Future<void> _forgetDeleted(List<String> ids) async {
    if (ids.isEmpty) return;
    await ref
        .read(repositoryConfigServiceProvider)
        .forgetRepositories(ids.toSet());
    ref.invalidate(repositoriesProvider);
  }

  void _startProgressPolling() {
    _stopProgressPolling();
    _progressTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_pollProgress()),
    );
  }

  void _stopProgressPolling() {
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  /// Reads the engine's count while `AccountDelete` runs. A failed read keeps
  /// the last count.
  Future<void> _pollProgress() async {
    if (_polling) return;
    _polling = true;
    try {
      final progress = await _account.deleteProgress();
      if (!mounted || !_deleting) return;
      setState(() => _progress = progress);
    } on Object catch (error) {
      debugPrint('[DeleteAccountScreen] progress failed: $error');
    } finally {
      _polling = false;
    }
  }

  Future<void> _cancelDelete() async {
    final cancel =
        widget.cancel ?? () => FFIBridge.cancelOperation('account_delete');
    await cancel();
  }

  bool get _hasCount => (_progress?.total ?? 0) > 0;

  double get _progressValue {
    final progress = _progress;
    if (progress == null || progress.total == 0) return 0;
    return progress.done / progress.total;
  }

  String get _progressLine {
    if (!_deleteBackups) return 'Deleting your account…';
    final progress = _progress;
    if (progress == null || progress.total == 0) {
      return 'Deleting your backups at storage…';
    }
    return 'Deleting your backups at storage… '
        '${progress.done} of ${progress.total}';
  }

  static String _joinNames(List<String> names) {
    if (names.length <= 1) return names.join();
    return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }

  @override
  Widget build(BuildContext context) {
    final check = _check;
    final owned = check?.ownedWorkspaces ?? const <OwnedWorkspace>[];
    return ToneGateScaffold(
      title: 'Delete account',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_deleting) ...[
            ToneProgressBar(indeterminate: !_hasCount, value: _progressValue),
            const SizedBox(height: 12),
            Text(
              _progressLine,
              style: TextStyle(color: context.mono.inkMuted, fontSize: 14),
            ),
            const SizedBox(height: 16),
            if (_deleteBackups)
              ToneButton(
                key: DeleteAccountKeys.cancel,
                label: 'Cancel',
                kind: ToneButtonKind.secondary,
                expand: true,
                onPressed: _cancelDelete,
              ),
          ] else ...[
            if (owned.isNotEmpty) ...[
              ToneBanner(
                role: ToneRole.amber,
                title: 'Hand over ownership first',
                body:
                    'You own ${_joinNames(owned.map((w) => w.name).toList())}. '
                    'Choose a new owner before you delete your account.',
                actionLabel: 'Hand over',
                onAction: () => _handOver(owned),
              ),
              const SizedBox(height: 16),
            ],
            ToneCard(
              child: ToneListRow(
                key: DeleteAccountKeys.row,
                title: 'Delete account',
                subtitle: owned.isNotEmpty
                    ? 'Deletes your account and its keys at once.'
                    : 'Deletes your account and its keys at once. There is no undo.',
                titleColor: context.mono.danger,
                danger: true,
                trailingChevron: false,
                onTap: _check == null || owned.isNotEmpty || _loading
                    ? null
                    : _review,
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/ffi/transfer_journal.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform_detection.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../activity/application/job_results.dart';
import '../../activity/application/pending_transfer_store.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../dashboard/data/activity_ledger_service.dart';
import '../../dashboard/application/other_device_backups.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../permissions/data/folder_permission_service.dart';
import '../domain/incomplete_restore.dart';

part 'restore_controller.g.dart';

/// Builds a safe default destination for a restore: a fresh timestamped
/// subfolder under [basePath].
///
/// A new subfolder overwrites nothing, so it is the default; the user can opt
/// out explicitly in the confirmation sheet. Keeping the name deterministic
/// lets the confirmation preview and the actual restore use the same path.
String buildRestoreSubfolderPath(String basePath, {DateTime? now}) {
  final stamp = formatRestoreSubfolderStamp(now ?? DateTime.now());
  return p.join(basePath, 'syncter-restore-$stamp');
}

/// Timestamp suffix for a restore subfolder, in local time.
String formatRestoreSubfolderStamp(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}${two(local.month)}${two(local.day)}'
      '-${two(local.hour)}${two(local.minute)}${two(local.second)}';
}

/// The paused restore or archive download, or null when none is paused.
@Riverpod(keepAlive: true)
class RestorePaused extends _$RestorePaused {
  @override
  TransferRequest? build() => null;

  void set(TransferRequest? request) => state = request;
}

@Riverpod(keepAlive: true)
class RestoreController extends _$RestoreController {
  /// The repository running a restore or download, for [cancel]/[pause].
  FFIRepository? _running;

  /// The restore or download currently running.
  TransferRequest? _active;

  bool _pauseRequested = false;
  bool _cancelRequested = false;

  /// The last failed transfer, kept in memory only so Retry starts it again
  /// with the same selection, version and destination. Nothing secret is
  /// kept.
  TransferRequest? _lastFailed;
  bool _lastFailedResuming = false;
  TransferRequest? _lastCompleted;
  IncompleteRestore? _lastIncomplete;

  bool get hasRetryableFailure => _lastFailed != null;

  TransferRequest? get lastCompleted => _lastCompleted;

  /// What [lastCompleted] could not write, or null when nothing is missing.
  IncompleteRestore? get lastIncomplete => _lastIncomplete;

  /// Whether a transfer runs, so another one has to wait.
  bool get isBusy => _active != null;

  bool get isPaused => ref.read(restorePausedProvider) != null;

  /// Whether a restore into the browser folder behind [token] runs, waits for
  /// Resume or can be tried again.
  bool needsFolder(String token) =>
      ref.mounted &&
      [
        _active,
        _lastFailed,
        ref.read(restorePausedProvider),
      ].any((entry) => entry?.directoryHandleToken == token);

  /// Serialises pause, cancel, resume and pending-record writes so two taps
  /// or a cancel during a pause that is still saving cannot interleave.
  Future<void> _controlTail = Future.value();

  @override
  FutureOr<void> build() {
    // Initial state is idle
  }

  PendingTransferStore get _store => ref.read(pendingTransferStoreProvider);

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = Completer<T>();
    _controlTail = _controlTail.then((_) async {
      try {
        result.complete(await action());
      } on Object catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    return result.future;
  }

  void _setPaused(TransferRequest? request) {
    ref.read(restorePausedProvider.notifier).set(request);
  }

  /// Several transfers can wait paused; after one ends, show the newest left.
  Future<void> _showNextPaused() async {
    if (_active != null || ref.read(restorePausedProvider) != null) return;
    final waiting = (await _store.load()).where(
      (e) => TransferKinds.restoreKinds.contains(e.kind),
    );
    if (waiting.isEmpty || !ref.mounted) return;
    // The last progress belongs to the transfer that just ended.
    ref.read(extractProgressControllerProvider.notifier).clearProgress();
    _setPaused(waiting.last);
  }

  void _removeJournalEntries() {
    for (final entry in TransferJournal.active) {
      if (TransferKinds.restoreKinds.contains(entry.kind)) {
        TransferJournal.remove(entry.id);
      }
    }
  }

  /// Stops the running restore or download, keeping what was already written.
  /// The job is remembered (without any secret) and resumes on Resume or on
  /// the next app launch.
  Future<void> pause() async {
    final running = await _serialized<FFIRepository?>(() async {
      final active = _active;
      if (active == null || !active.pausable) return null;
      if (_cancelRequested || _pauseRequested) return null;
      _pauseRequested = true;
      await _store.put(active);
      if (_cancelRequested || _active?.id != active.id) {
        // A cancel won while the pause was saving, or the transfer finished.
        await _store.remove(active.id);
        return null;
      }
      _setPaused(active);
      _removeJournalEntries();
      state = const AsyncData(null);
      return _running;
    });
    if (running != null) {
      await running.cancelOperation(EngineOperation.restore);
    }
  }

  /// Stops the running restore, download or export and drops it. Files
  /// already written stay in place; it never resumes.
  Future<void> cancel() async {
    // Set before waiting for the serialised cleanup so a pause that is still
    // saving sees the cancel and backs off. Cancelling only a paused transfer
    // never touches a different running transfer or its engine operation.
    final pausedNow = ref.read(restorePausedProvider);
    final activeNow = _active;
    final pausedOnly =
        pausedNow != null &&
        (activeNow == null || pausedNow.id != activeNow.id);
    if (!pausedOnly) {
      _cancelRequested = true;
      _pauseRequested = false;
    }
    final running = await _serialized<FFIRepository?>(() async {
      final paused = ref.read(restorePausedProvider);
      final active = _active;
      if (paused != null && active != null && paused.id != active.id) {
        await _store.remove(paused.id);
        if (ref.read(restorePausedProvider)?.id == paused.id) _setPaused(null);
        return null;
      }
      if (paused != null && active == null) {
        await _store.remove(paused.id);
        if (ref.read(restorePausedProvider)?.id == paused.id) _setPaused(null);
        await _showNextPaused();
        return null;
      }
      _cancelRequested = true;
      _pauseRequested = false;
      final running = active != null ? _running : null;
      if (paused != null) await _store.remove(paused.id);
      if (active != null) await _store.remove(active.id);
      _setPaused(null);
      _removeJournalEntries();
      if (active != null) state = const AsyncData(null);
      await _showNextPaused();
      return running;
    });
    if (running != null) {
      await running.cancelOperation(EngineOperation.restore);
    }
  }

  /// Resumes every paused restore or download, oldest first. More than one
  /// can be waiting in the store when the user paused several in a row. One that
  /// waits for a tap of its own is resumed only while it is the one shown.
  ///
  /// Returns the result of the paused transfer the caller asked to resume (or
  /// of the last resumed transfer), so a browser download can be finished once
  /// the archive is ready.
  /// A caller that shows a failure itself passes [reportFailure] false.
  Future<Map<String, dynamic>?> resume({bool reportFailure = true}) async {
    // An earlier Cancel must not block the next paused transfer.
    if (_active == null) _cancelRequested = false;
    String? requestedId;
    final entries = await _serialized(() async {
      if (_active != null) return const <TransferRequest>[];
      final paused = ref.read(restorePausedProvider);
      requestedId = paused?.id;
      final pending = [
        for (final entry in await _store.load())
          if (TransferKinds.restoreKinds.contains(entry.kind) &&
              (entry.id == paused?.id || await _resumesByItself(entry)))
            entry,
      ];
      if (paused != null && pending.every((e) => e.id != paused.id)) {
        pending.add(paused);
      }
      return pending;
    });
    final results = await _resumeEntries(
      entries,
      atLaunch: false,
      reportFailure: reportFailure,
    );
    if (requestedId != null && results.containsKey(requestedId)) {
      return results[requestedId];
    }
    return results.isEmpty ? null : results.values.last;
  }

  /// Resumes paused restores and downloads on app start, and those that ended
  /// with the app. The key comes from the vault through the repository config
  /// again; it is never persisted.
  Future<void> resumePending() async {
    final entries = await _serialized(
      () async => (await _store.load())
          .where((e) => TransferKinds.restoreKinds.contains(e.kind))
          .toList(),
    );
    await _resumeEntries(entries, atLaunch: true, reportFailure: true);
    await _serialized(_showNextPaused);
  }

  /// Whether [entry] may go on without a tap on it. One that the app did not get
  /// through three times may be what stops the app.
  Future<bool> _resumesByItself(TransferRequest entry) async {
    final cutOffRuns = await _store.cutOffRuns(entry.id);
    if (cutOffRuns == 0) return true;
    // Without a clean stop the engine cannot tell its own files from those the
    // person changed, added or removed since.
    return entry.kind != TransferKinds.restore && cutOffRuns < 3;
  }

  Future<Map<String, Map<String, dynamic>>> _resumeEntries(
    List<TransferRequest> entries, {
    required bool atLaunch,
    required bool reportFailure,
  }) async {
    final results = <String, Map<String, dynamic>>{};
    for (final entry in entries) {
      try {
        final repository = await _lookupRepository(entry);
        if (repository == null) {
          await _serialized(() async {
            await _store.remove(entry.id);
            if (ref.read(restorePausedProvider)?.id == entry.id) {
              _setPaused(null);
            }
          });
          _lastFailed = entry;
          _lastFailedResuming = true;
          if (reportFailure) {
            await ref
                .read(jobResultsProvider.notifier)
                .report(
                  message: _failureTitle(entry),
                  sub: 'The backup for this restore is no longer available.',
                  type: ToneToastType.error,
                  actionLabel: 'Retry',
                  onAction: () => _retryEntry(
                    entry,
                    resuming: true,
                    reportFailure: true,
                  ).ignore(),
                );
            continue;
          }
          throw const FfiException(
            'The backup for this restore is no longer available.',
            code: 'NO_REPO',
          );
        }
        Future<Map<String, dynamic>>? run;
        await _serialized<void>(() async {
          if (_active != null || _cancelRequested) return;
          final paused = ref.read(restorePausedProvider);
          final stillPending =
              paused?.id == entry.id ||
              (await _store.load()).any((e) => e.id == entry.id);
          if (!stillPending) return;
          if (atLaunch && !await _resumesByItself(entry)) return;
          _setPaused(null);
          run = _execute(entry, repository, resuming: true);
        });
        if (run != null) results[entry.id] = await run!;
      } on Object catch (error) {
        final cancelled = error is FfiException && error.isCancelled;
        if (!cancelled) {
          _lastFailed = entry;
          _lastFailedResuming = true;
        }
        if (reportFailure && !cancelled) {
          await ref
              .read(jobResultsProvider.notifier)
              .report(
                message: _failureTitle(entry),
                sub: uiErrorMessage(error),
                type: ToneToastType.error,
                actionLabel: 'Retry',
                onAction: () => _retryEntry(
                  entry,
                  resuming: true,
                  reportFailure: true,
                ).ignore(),
              );
        }
        if (!atLaunch) rethrow;
        debugPrint('[RestoreController] resume ${entry.id} skipped: $error');
        // Pause is for all of them, not only for the one that ran.
        if (cancelled && _pauseRequested) break;
      }
    }
    return results;
  }

  Future<RepositoryConfig?> _lookupRepository(TransferRequest entry) async {
    // Let a lookup failure reach _resumeEntries so the paused record is kept
    // for the next launch; only a repository that is really gone is dropped.
    final service = ref.read(repositoryConfigServiceProvider);
    final repositories = await service.getRepositories();
    // Never fall back to another backup when the record names one.
    if (entry.repositoryId.isNotEmpty) {
      return repositories
              .where((r) => r.id == entry.repositoryId)
              .firstOrNull ??
          await openOtherDeviceBackup(
            ref.read(ffiRepositoryProvider),
            entry.repositoryId,
          );
    }
    if (entry.path.isNotEmpty) {
      return repositories.where((r) => r.path == entry.path).firstOrNull;
    }
    return await service.getSelectedRepository();
  }

  Future<Map<String, dynamic>> _execute(
    TransferRequest entry,
    RepositoryConfig repository, {
    required bool resuming,
  }) {
    // One transfer at a time: a second one would take over the first one's
    // Cancel, Pause and result.
    if (_active != null) return Future.error(transferBusy);
    _active = entry;
    _running = null;
    _pauseRequested = false;
    _cancelRequested = false;
    _lastFailed = null;
    _lastFailedResuming = resuming;
    _lastCompleted = null;
    _lastIncomplete = null;
    // A new transfer takes the place of a paused one; the paused one stays
    // stored and comes back when this transfer ends.
    _setPaused(null);
    TransferJournal.begin(
      kind: entry.kind,
      repositoryId: entry.repositoryId,
      remote: entry.remote,
      path: entry.path,
      snapshotId: entry.snapshotId,
      destPath: entry.destPath,
      paths: entry.paths,
      directoryHandleToken: entry.directoryHandleToken,
      outputPath: entry.outputPath,
      overwrite: entry.overwrite,
      dryRun: entry.dryRun,
      delete: entry.delete,
      confirmDelete: entry.confirmDelete,
      sparse: entry.sparse,
    );
    state = const AsyncLoading();
    return _runTransfer(entry, repository, resuming: resuming);
  }

  /// Remembers a transfer that starts, for when the phone kills the app. A
  /// computer asks before it quits and says that the transfer ends there.
  Future<void> _rememberStarted(TransferRequest entry) async {
    if (entry.dryRun || !isPhonePlatform()) return;
    try {
      await _store.putRunning(entry);
    } on Object catch (error) {
      // The transfer itself can still run.
      debugPrint('[RestoreController] not remembered: ${error.runtimeType}');
    }
  }

  List<String> _chosenFolderPaths(TransferRequest entry) =>
      switch (entry.kind) {
        TransferKinds.restore => [
          if (entry.destPath.trim().isNotEmpty) entry.destPath,
        ],
        TransferKinds.exportArchive => [
          if (entry.outputPath.trim().isNotEmpty) entry.outputPath,
        ],
        _ => const [],
      };

  Future<Map<String, dynamic>> _runTransfer(
    TransferRequest entry,
    RepositoryConfig repository, {
    required bool resuming,
  }) async {
    final heldAccess = <String>[];
    try {
      await _rememberStarted(entry);
      final permissions = ref.read(folderPermissionServiceProvider);
      for (final path in _chosenFolderPaths(entry)) {
        if (await permissions.beginAccess(path)) {
          heldAccess.add(path);
        }
      }
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(repository);
      _running = session.ffiRepository;
      _active = entry.copyWith(
        repositoryId: session.repository.id,
        remote: session.effectiveRemote,
        path: session.repository.path,
      );
      // Paused or cancelled while still connecting: nothing to stop yet.
      if (_pauseRequested || _cancelRequested) {
        throw const FfiException('restore paused', code: 'CANCELLED');
      }
      final backupId = session.repository.id;
      final result = await _call(session.ffiRepository, _active!, backupId);
      final completed = _withRepository(entry, session.repository);
      await _serialized(() async {
        await _store.remove(entry.id);
        TransferJournal.remove(entry.id);
        _removeJournalEntries();
        if (ref.read(restorePausedProvider)?.id == entry.id) _setPaused(null);
        if (_active?.id == entry.id) _active = null;
        if (_running == session.ffiRepository) _running = null;
        if (_lastFailed?.id == entry.id) {
          _lastFailed = null;
        }
        state = const AsyncData(null);
        await _showNextPaused();
      });
      _lastCompleted = completed;
      _lastIncomplete = IncompleteRestore.from(result);
      await _reportSuccess(completed, result);
      return result;
    } on Object catch (error, stackTrace) {
      final active = _active;
      final cancelled = error is FfiException && error.isCancelled;
      if (!cancelled) {
        _lastFailed = active ?? _withRepository(entry, repository);
        _lastFailedResuming = resuming;
      }
      await _serialized(() async {
        final current = _active ?? active;
        if (cancelled && _cancelRequested) {
          if (current != null) await _store.remove(current.id);
          _setPaused(null);
          _removeJournalEntries();
          state = const AsyncData(null);
        } else if (cancelled &&
            _pauseRequested &&
            !_cancelRequested &&
            current != null) {
          _lastFailed = null;
          await _store.put(current);
          if (!_cancelRequested && _active?.id == current.id) {
            _setPaused(current);
          } else {
            await _store.remove(current.id);
          }
          _removeJournalEntries();
          state = const AsyncData(null);
        } else if (resuming && current != null && !_cancelRequested) {
          // Keep the paused record so a locked vault or offline network does
          // not silently drop a restore; the next launch tries again.
          await _store.put(current);
          if (_cancelRequested) {
            await _store.remove(current.id);
            _setPaused(null);
          } else {
            _setPaused(current);
          }
          _removeJournalEntries();
          state = AsyncError(error, stackTrace);
        } else {
          if (current != null) {
            await _store.remove(current.id);
            if (ref.read(restorePausedProvider)?.id == current.id) {
              _setPaused(null);
            }
          }
          _removeJournalEntries();
          state = AsyncError(error, stackTrace);
        }
        if (_active?.id == (current?.id ?? entry.id)) _active = null;
        _running = null;
        await _showNextPaused();
      });
      if (!cancelled && _failureTitle(entry) == _recoveryFailed) {
        await _recordHistory(
          active ?? _withRepository(entry, repository),
          status: 'error',
          title: _recoveryFailed,
        );
      }
      rethrow;
    } finally {
      if (heldAccess.isNotEmpty && ref.mounted) {
        final permissions = ref.read(folderPermissionServiceProvider);
        for (final path in heldAccess) {
          await permissions.endAccess(path);
        }
      }
    }
  }

  /// Retries the last failed transfer with the same selection, version and
  /// destination. The repository is looked up again, so a disconnected backup
  /// or a locked vault fails gently instead of reusing stale credentials.
  Future<void> retryLast({bool reportFailure = false}) {
    final entry = _lastFailed;
    if (entry == null) return Future<void>.value();
    return _retryEntry(
      entry,
      resuming: _lastFailedResuming,
      reportFailure: reportFailure,
    );
  }

  Future<void> _retryEntry(
    TransferRequest entry, {
    required bool resuming,
    required bool reportFailure,
  }) async {
    _lastFailed = entry;
    _lastFailedResuming = resuming;
    RepositoryConfig? repository;
    Object? lookupFailure;
    try {
      repository = await _lookupRepository(entry);
    } on Object catch (error) {
      lookupFailure = error;
    }
    if (lookupFailure == null && repository == null) {
      lookupFailure = const FfiException(
        'The backup for this restore is no longer available.',
        code: 'NO_REPO',
      );
    }
    if (lookupFailure != null || repository == null) {
      final failure = lookupFailure!;
      if (!reportFailure) {
        Error.throwWithStackTrace(failure, StackTrace.current);
      }
      await _reportRetryFailure(entry, failure, () {
        _retryEntry(entry, resuming: resuming, reportFailure: true).ignore();
      });
      return;
    }
    try {
      await _execute(entry, repository, resuming: resuming);
    } on Object catch (error, stackTrace) {
      final cancelled = error is FfiException && error.isCancelled;
      if (cancelled) return;
      if (!reportFailure) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      final failed = _lastFailed ?? entry;
      await _reportRetryFailure(failed, error, () {
        _retryEntry(failed, resuming: resuming, reportFailure: true).ignore();
      });
    }
  }

  Future<void> _reportRetryFailure(
    TransferRequest entry,
    Object error,
    VoidCallback onRetry,
  ) {
    return ref
        .read(jobResultsProvider.notifier)
        .report(
          message: _failureTitle(entry),
          sub: uiErrorMessage(
            error,
            fallback:
                'Could not start the job. Check that the backup is unlocked '
                'and try again.',
          ),
          type: ToneToastType.error,
          actionLabel: 'Retry',
          onAction: onRetry,
        );
  }

  /// Hands the result to the user over whatever screen is open: the Recover
  /// screen may be closed by now, or the job was resumed from Activity.
  Future<void> _reportSuccess(
    TransferRequest entry,
    Map<String, dynamic> result,
  ) async {
    final results = ref.read(jobResultsProvider.notifier);
    // Pipes, sockets and devices: only a restore can bring them back.
    final leftOut = switch ((result['skipped_count'] as num?)?.toInt() ?? 0) {
      0 => null,
      1 => "1 special file can't be stored in a ZIP file and was left out.",
      final count =>
        "$count special files can't be stored in a ZIP file and were left out.",
    };
    switch (entry.kind) {
      case TransferKinds.downloadArchive:
        final localPath = (result['local_path'] as String?)?.trim() ?? '';
        final name =
            (result['archive_name'] as String?)?.trim() ?? 'version.zip';
        String? error;
        try {
          error = localPath.isEmpty
              ? 'The browser did not receive a download URL for the archive.'
              : await downloadExtractedFile(localPath, downloadName: name);
        } on Object catch (e) {
          error = uiErrorMessage(e, fallback: 'Could not save $name.');
        }
        await results.report(
          message: error ?? 'Prepared $name for download.',
          sub: error == null ? leftOut : null,
          type: error == null ? ToneToastType.success : ToneToastType.error,
          actionLabel: error == null || localPath.isEmpty ? null : 'Retry',
          onAction: () => _reportSuccess(entry, result).ignore(),
        );
      case TransferKinds.exportArchive:
        final saved = (result['local_path'] as String?)?.trim() ?? '';
        await results.report(
          message:
              'Saved version archive to '
              '${saved.isEmpty ? entry.outputPath : saved}.',
          sub: leftOut,
          type: ToneToastType.success,
        );
      default:
        final destination = _restoreDestination(entry);
        final incomplete = IncompleteRestore.from(result);
        if (incomplete != null && !entry.dryRun) {
          await _recordHistory(
            entry,
            status: 'warning',
            title: incomplete.title,
          );
          await results.report(
            message: incomplete.title,
            sub: 'The other files are in $destination.',
            type: ToneToastType.warning,
          );
          return;
        }
        await _recordHistory(
          entry,
          status: entry.dryRun ? 'info' : 'success',
          title: entry.dryRun ? 'Recovery dry run' : 'Recovery completed',
        );
        await results.report(
          message: entry.dryRun
              ? 'Dry run completed. No files were written.'
              : 'Files recovered to $destination.',
          type: entry.dryRun ? ToneToastType.info : ToneToastType.success,
        );
    }
  }

  static const _recoveryFailed = 'Recovery failed';

  static String _failureTitle(TransferRequest entry) => switch (entry.kind) {
    TransferKinds.downloadArchive => 'Download failed',
    TransferKinds.exportArchive => 'Export failed',
    _ => _recoveryFailed,
  };

  /// A browser folder has no path of its own; its name is in `outputPath`.
  String _restoreDestination(TransferRequest entry) => friendlyFolderPath(
    entry.kind == TransferKinds.restoreToDirectory
        ? entry.outputPath
        : entry.destPath,
  );

  Future<void> _recordHistory(
    TransferRequest entry, {
    required String status,
    required String title,
  }) async {
    try {
      await ref
          .read(activityLedgerServiceProvider)
          .record(
            repositoryId: entry.repositoryId,
            kind: 'recovery',
            status: status,
            title: title,
            detail: _restoreDestination(entry),
          );
    } on Object catch (error) {
      debugPrint('[RestoreController] activity ledger skipped: $error');
    }
  }

  Future<Map<String, dynamic>> _call(
    FFIRepository ffi,
    TransferRequest entry,
    String backupId,
  ) async {
    switch (entry.kind) {
      case TransferKinds.restore:
        return await ffi.restore(
          entry.snapshotId,
          entry.destPath,
          backupId,
          overwrite: entry.overwrite,
          dryRun: entry.dryRun,
          delete: entry.delete,
          confirmDelete: entry.confirmDelete,
          sparse: entry.sparse,
          includePaths: entry.paths,
          // The other policies may write over any file, so a resumed run needs
          // no record of which files are its own.
          resumeFile: const {'if-newer', 'never'}.contains(entry.overwrite)
              ? await _store.resumeFile(entry.id)
              : '',
        );
      case TransferKinds.restoreToDirectory:
        return await ffi.restoreSnapshotToDirectory(
          snapshotId: entry.snapshotId,
          backupId: backupId,
          directoryHandleToken: entry.directoryHandleToken,
          destPath: entry.destPath.isEmpty ? null : entry.destPath,
        );
      case TransferKinds.exportArchive:
        return await ffi.exportSnapshotArchive(
          snapshotId: entry.snapshotId,
          backupId: backupId,
          outputPath: entry.outputPath,
        );
      case TransferKinds.downloadArchive:
        return await ffi.extractSnapshotArchive(
          snapshotId: entry.snapshotId,
          backupId: backupId,
        );
      default:
        throw StateError('Unsupported restore kind ${entry.kind}');
    }
  }

  TransferRequest _entry(
    String kind, {
    required String snapshotId,
    String destPath = '',
    List<String> paths = const [],
    String directoryHandleToken = '',
    String outputPath = '',
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  }) => TransferRequest(
    id: 'restore-${DateTime.now().microsecondsSinceEpoch}',
    kind: kind,
    snapshotId: snapshotId,
    destPath: destPath,
    paths: List.unmodifiable(paths),
    directoryHandleToken: directoryHandleToken,
    outputPath: outputPath,
    overwrite: overwrite,
    dryRun: dryRun,
    delete: delete,
    confirmDelete: confirmDelete,
    sparse: sparse,
    createdAtMillis: DateTime.now().millisecondsSinceEpoch,
  );

  /// Restores [snapshotID] of [repository] into [destPath]. Without a
  /// [repository] the selected backup is used, here and in the calls below.
  ///
  /// [overwrite] says what happens to files that already exist at [destPath].
  /// The caller must confirm the destination before invoking this.
  Future<void> performRestore(
    String snapshotID,
    String destPath, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
    List<String> includePaths = const [],
    RepositoryConfig? repository,
  }) async {
    final entry = _entry(
      TransferKinds.restore,
      snapshotId: snapshotID,
      destPath: destPath,
      paths: includePaths,
      overwrite: overwrite,
      dryRun: dryRun,
      delete: delete,
      confirmDelete: confirmDelete,
      sparse: sparse,
    );
    final sessionRepository = repository ?? await _selectedRepository();
    if (sessionRepository == null) {
      _lastFailed = entry;
      _lastFailedResuming = false;
      state = AsyncError(
        const FfiException(
          'No backup configured. Please choose a backup first.',
          code: 'NO_REPO',
        ),
        StackTrace.current,
      );
      throw const FfiException(
        'No backup configured. Please choose a backup first.',
        code: 'NO_REPO',
      );
    }
    await _execute(
      _withRepository(entry, sessionRepository),
      sessionRepository,
      resuming: false,
    );
  }

  Future<Map<String, dynamic>> downloadSnapshotArchive(
    String snapshotID, {
    RepositoryConfig? repository,
  }) async {
    repository ??= await _selectedRepository();
    final entry = _entry(TransferKinds.downloadArchive, snapshotId: snapshotID);
    if (repository == null) {
      _lastFailed = entry;
      _lastFailedResuming = false;
      throw const FfiException(
        'No backup configured. Please choose a backup first.',
        code: 'NO_REPO',
      );
    }
    return _execute(
      _withRepository(entry, repository),
      repository,
      resuming: false,
    );
  }

  TransferRequest _withRepository(
    TransferRequest entry,
    RepositoryConfig repository,
  ) => entry.copyWith(
    repositoryId: repository.id,
    remote: SelectedRepositorySessionFacade.effectiveRemoteForRepository(
      repository,
    ),
    path: repository.path,
  );

  /// Restores a snapshot into a browser-selected directory handle.
  ///
  /// [destPath] is an optional subpath inside the selected directory; the
  /// standalone-web bridge creates intermediate directories for it. Existing
  /// files inside the selected folder are overwritten — the bridge has no skip
  /// or merge option either. [destinationLabel] names the folder in messages.
  Future<Map<String, dynamic>> restoreToDirectory({
    required String snapshotId,
    required String directoryHandleToken,
    required String destinationLabel,
    String? destPath,
    RepositoryConfig? repository,
  }) async {
    repository ??= await _selectedRepository();
    final entry = _entry(
      TransferKinds.restoreToDirectory,
      snapshotId: snapshotId,
      destPath: destPath ?? '',
      directoryHandleToken: directoryHandleToken,
      outputPath: destinationLabel,
    );
    if (repository == null) {
      _lastFailed = entry;
      _lastFailedResuming = false;
      throw const FfiException(
        'No backup configured. Please choose a backup first.',
        code: 'NO_REPO',
      );
    }
    return _execute(
      _withRepository(entry, repository),
      repository,
      resuming: false,
    );
  }

  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String outputPath,
    RepositoryConfig? repository,
  }) async {
    repository ??= await _selectedRepository();
    final entry = _entry(
      TransferKinds.exportArchive,
      snapshotId: snapshotId,
      outputPath: outputPath,
    );
    if (repository == null) {
      _lastFailed = entry;
      _lastFailedResuming = false;
      throw const FfiException(
        'No backup configured. Please choose a backup first.',
        code: 'NO_REPO',
      );
    }
    return _execute(
      _withRepository(entry, repository),
      repository,
      resuming: false,
    );
  }

  Future<RepositoryConfig?> _selectedRepository() async {
    try {
      return await ref
          .read(repositoryConfigServiceProvider)
          .getSelectedRepository();
    } on Object catch (error) {
      debugPrint('[RestoreController] selected repository lookup: $error');
      return null;
    }
  }
}

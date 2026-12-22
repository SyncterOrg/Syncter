import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/ffi/transfer_journal.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/selection_download.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../activity/application/job_results.dart';
import '../../activity/application/pending_transfer_store.dart';
import '../../restore/domain/incomplete_restore.dart';
import '../data/repository_config_service.dart';
import '../domain/diff_result.dart';
import '../domain/extract_progress.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import 'other_device_backups.dart';
import 'repository_browser_controller.dart';

part 'snapshot_version_controller.g.dart';

final extractTransferSpeedProvider =
    NotifierProvider<ExtractTransferSpeedNotifier, double>(
      ExtractTransferSpeedNotifier.new,
    );

class ExtractTransferSpeedNotifier extends Notifier<double> {
  @override
  double build() => 0;

  void reset() {
    state = 0;
  }

  void setSpeed(double bytesPerSecond) {
    state = bytesPerSecond;
  }
}

/// Watches [repositorySnapshotsProvider] and groups snapshots by host+paths.
@riverpod
Future<List<SnapshotGroup>> repositoryGroupedSnapshots(
  Ref ref,
  RepositoryConfig repository,
) async {
  final snapshots = await ref.watch(
    repositorySnapshotsProvider(repository).future,
  );
  return SnapshotGroup.groupSnapshots(snapshots);
}

/// Computes the diff between two snapshot versions.
@riverpod
Future<DiffResult> snapshotDiff(
  Ref ref, {
  required RepositoryConfig repository,
  required String snapshotId1,
  required String snapshotId2,
}) async {
  // Connected to this repository: the shared instance points at whatever
  // another screen connected last.
  final session = await ref
      .read(selectedRepositorySessionFacadeProvider)
      .connectRepository(repository);
  final data = await session.ffiRepository.diffSnapshots(
    snapshotId1: snapshotId1,
    snapshotId2: snapshotId2,
    backupId: repository.id,
  );
  return DiffResult.fromFfiData(data);
}

/// Hands the result of an extract selection to the person, the same way for a
/// download that was never paused and one resumed after Pause: a browser
/// download on the web, the picked folder on a computer, the save dialog on a
/// phone. Returns the error message, or null on success. Closing the save
/// dialog counts as a Cancel.
Future<String?> downloadExtractedResult(Map<String, dynamic> result) async {
  if (kIsWeb) {
    final link = (result['local_path'] as String?)?.trim() ?? '';
    if (link.isEmpty) return _nothingSaved;
    return downloadExtractedFile(
      link,
      downloadName: (result['archive_name'] as String?)?.trim(),
    );
  }
  final folder = (result['dest_path'] as String?)?.trim() ?? '';
  if (folder.isEmpty) return _nothingSaved;
  if (isDownloadFolder(folder)) {
    await finishDownloadFolder(folder);
  } else if (!await saveDownloadWithDialog(folder)) {
    throw const FfiException('save dialog closed', code: 'CANCELLED');
  }
  return null;
}

const _nothingSaved = "Couldn't save the files. Try again.";

/// What the person reads when a download of [count] files ended: where the
/// files are, and which ones are missing. [destPath] is the folder the
/// download wrote into, empty when it had none.
({String message, String? sub, ToneToastType type}) downloadOutcome(
  int count,
  Map<String, dynamic> result, {
  String destPath = '',
}) {
  final incomplete = IncompleteRestore.from(result);
  if (incomplete != null) {
    return (
      message: '${incomplete.failedCount} of $count files could not be saved',
      sub: incomplete.names.isEmpty ? null : 'Missing: ${incomplete.names}',
      type: ToneToastType.warning,
    );
  }
  final files = '$count file${count == 1 ? '' : 's'}';
  final link = (result['local_path'] as String?) ?? '';
  return (
    message: isDownloadFolder(destPath)
        ? '$files saved to ${friendlyFolderName(p.dirname(destPath))}'
        // A browser says itself where it puts a download.
        : kIsWeb || link.startsWith('blob:')
        ? 'Prepared download for $files'
        : '$files saved',
    sub: null,
    type: ToneToastType.success,
  );
}

/// Delivers a resumed download's result to the user: a browser download on
/// web, or the extracted file on native. Tests override it to cover both
/// platform shapes on the VM.
final extractResultDelivererProvider =
    Provider<Future<String?> Function(Map<String, dynamic> result)>(
      (ref) => downloadExtractedResult,
    );

/// The paused file download (extract selection), or null when none is paused.
@Riverpod(keepAlive: true)
class ExtractPaused extends _$ExtractPaused {
  @override
  TransferRequest? build() => null;

  void set(TransferRequest? request) => state = request;
}

/// Controller for extract/restore progress polling.
@Riverpod(keepAlive: true)
class ExtractProgressController extends _$ExtractProgressController {
  Timer? _timer;
  DateTime? _lastSampleAt;
  int? _lastBytesWritten;
  bool _sawActive = false;
  FFIRepository? _running;
  TransferRequest? _activeEntry;
  bool _pauseRequested = false;
  bool _cancelRequested = false;

  /// Serialises pause, cancel, resume and pending-record writes so two taps
  /// or a cancel during a pause that is still saving cannot interleave.
  Future<void> _controlTail = Future.value();

  /// True when the user cancelled the current download (not paused it).
  bool get wasCancelRequested => _cancelRequested;

  /// Whether a download runs, so another one has to wait.
  bool get isBusy => _activeEntry != null || _timer != null;

  @override
  ExtractProgress build() {
    ref.onDispose(_stop);
    return const ExtractProgress();
  }

  void startPolling() {
    _stop();
    _sawActive = false;
    _lastSampleAt = null;
    _lastBytesWritten = null;
    _pauseRequested = false;
    _cancelRequested = false;
    state = const ExtractProgress();
    // The running transfer takes the place of a paused download, so Cancel
    // and Pause act on what the user sees. stopPolling shows it again.
    ref.read(extractPausedProvider.notifier).set(null);
    ref.read(extractTransferSpeedProvider.notifier).reset();
    _timer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      unawaited(_poll());
    });
  }

  void stopPolling() {
    ref.read(extractTransferSpeedProvider.notifier).reset();
    _stop();
    unawaited(_serialized(_showNextPaused));
  }

  void clearProgress() => state = const ExtractProgress();

  /// Several downloads can wait paused; after one ends, show the newest left.
  Future<void> _showNextPaused() async {
    bool busy() =>
        !ref.mounted ||
        _activeEntry != null ||
        _timer != null ||
        ref.read(extractPausedProvider) != null;
    if (busy()) return;
    try {
      final waiting = (await _store.load()).where(
        (e) => e.kind == TransferKinds.extractSelection,
      );
      if (waiting.isNotEmpty && !busy()) {
        // The last progress belongs to the download that just ended.
        clearProgress();
        ref.read(extractPausedProvider.notifier).set(waiting.last);
      }
    } on Object catch (error) {
      debugPrint('[ExtractProgress] paused downloads not loaded: $error');
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _lastSampleAt = null;
    _lastBytesWritten = null;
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

  void _removeJournalEntries() {
    for (final entry in TransferJournal.active) {
      if (entry.kind == TransferKinds.extractSelection) {
        TransferJournal.remove(entry.id);
      }
    }
  }

  /// Stops the running download and keeps its snapshot, paths and target so
  /// Resume or the next app launch continues with the files not yet written.
  Future<void> pause() async {
    final running = await _serialized<FFIRepository?>(() async {
      final active = _activeEntry;
      final journal = active == null
          ? TransferJournal.latestOfKind(TransferKinds.extractSelection)
          : null;
      final canonical = active ?? journal;
      if (canonical == null) return null;
      if (_cancelRequested) return null;
      if (active != null && _pauseRequested) return null;
      var entry = canonical;
      RepositoryConfig? repository;
      try {
        repository = await _repositoryFor(entry);
      } on Object catch (error) {
        // Best effort: the journal still has the remote path to resume from.
        debugPrint('[ExtractProgress] repository lookup: $error');
      }
      if (repository != null) {
        entry = entry.copyWith(
          repositoryId: repository.id,
          remote: _effectiveRemote(repository),
          path: repository.path,
        );
        if (active != null) _activeEntry = entry;
      }
      _pauseRequested = true;
      await _store.put(entry);
      if (_cancelRequested ||
          (_activeEntry != null && _activeEntry!.id != entry.id)) {
        // A cancel won while the pause was saving, or the download finished.
        await _store.remove(entry.id);
        return null;
      }
      ref.read(extractPausedProvider.notifier).set(entry);
      _removeJournalEntries();
      _stop();
      return active == null ? ref.read(ffiRepositoryProvider) : _running;
    });
    if (running != null) {
      await running.cancelOperation(EngineOperation.extract);
    }
  }

  /// Drops the running or paused download. It never resumes, and cancelling a
  /// paused one never stops a different running download.
  Future<void> cancel() async {
    // Set before waiting for the serialised cleanup so a pause that is still
    // saving sees the cancel and backs off.
    final pausedNow = ref.read(extractPausedProvider);
    final activeNow = _activeEntry;
    final pausedOnly =
        pausedNow != null &&
        (activeNow == null || pausedNow.id != activeNow.id);
    if (!pausedOnly) {
      _cancelRequested = true;
      _pauseRequested = false;
    }
    final running = await _serialized<FFIRepository?>(() async {
      final paused = ref.read(extractPausedProvider);
      final active = _activeEntry;
      if (paused != null && active != null && paused.id != active.id) {
        await _store.remove(paused.id);
        await discardDownloadFolder(paused.destPath);
        if (ref.read(extractPausedProvider)?.id == paused.id) {
          ref.read(extractPausedProvider.notifier).set(null);
        }
        return null;
      }
      if (paused != null && active == null) {
        await _store.remove(paused.id);
        await discardDownloadFolder(paused.destPath);
        if (ref.read(extractPausedProvider)?.id == paused.id) {
          ref.read(extractPausedProvider.notifier).set(null);
        }
        await _showNextPaused();
        return null;
      }
      _cancelRequested = true;
      _pauseRequested = false;
      final hadJournal = TransferJournal.active.any(
        (entry) => entry.kind == TransferKinds.extractSelection,
      );
      final running = active != null
          ? _running
          : ((hadJournal || _timer != null)
                ? ref.read(ffiRepositoryProvider)
                : null);
      if (paused != null) {
        await _store.remove(paused.id);
      }
      if (active != null) {
        await _store.remove(active.id);
      }
      _removeJournalEntries();
      ref.read(extractPausedProvider.notifier).set(null);
      _stop();
      state = const ExtractProgress();
      await _showNextPaused();
      return running;
    });
    if (running != null) {
      await running.cancelOperation(EngineOperation.extract);
    }
  }

  /// Resumes every paused download, oldest first, and finishes each resumed
  /// download like an unpaused one: the file is saved or the browser download
  /// starts, and the result is reported through [jobResultsProvider] so it
  /// still reaches the user after leaving the screen or on the next launch.
  ///
  /// Returns the result of the paused download the user resumed, or of the
  /// last resumed download, so callers can clear their selection.
  Future<Map<String, dynamic>?> resume() async {
    // An earlier Cancel must not block the next paused download.
    if (_activeEntry == null) _cancelRequested = false;
    String? requestedId;
    final entries = await _serialized(() async {
      if (_activeEntry != null) return const <TransferRequest>[];
      final pending = (await _store.load())
          .where((e) => e.kind == TransferKinds.extractSelection)
          .toList();
      final paused = ref.read(extractPausedProvider);
      requestedId = paused?.id;
      if (paused != null && pending.every((e) => e.id != paused.id)) {
        pending.add(paused);
      }
      return pending;
    });
    final results = await _resumeEntries(entries, logErrors: false);
    if (requestedId != null && results.containsKey(requestedId)) {
      return results[requestedId];
    }
    return results.isEmpty ? null : results.values.last;
  }

  /// Resumes paused downloads on app start.
  Future<void> resumePending() async {
    final entries = await _serialized(
      () async => (await _store.load())
          .where((e) => e.kind == TransferKinds.extractSelection)
          .toList(),
    );
    await _resumeEntries(entries, logErrors: true);
    await _serialized(_showNextPaused);
  }

  Future<Map<String, Map<String, dynamic>>> _resumeEntries(
    List<TransferRequest> entries, {
    required bool logErrors,
  }) async {
    final results = <String, Map<String, dynamic>>{};
    for (final entry in entries) {
      try {
        final repository = await _repositoryFor(entry);
        if (repository == null) {
          await _serialized(() async {
            await _store.remove(entry.id);
            await discardDownloadFolder(entry.destPath);
            if (ref.read(extractPausedProvider)?.id == entry.id) {
              ref.read(extractPausedProvider.notifier).set(null);
            }
          });
          await _reportError(
            'The backup for this download is no longer available.',
          );
          continue;
        }
        Future<Map<String, dynamic>>? run;
        await _serialized<void>(() async {
          if (_activeEntry != null || _cancelRequested) return;
          final paused = ref.read(extractPausedProvider);
          final stillPending =
              paused?.id == entry.id ||
              (await _store.load()).any((e) => e.id == entry.id);
          if (!stillPending) return;
          ref.read(extractPausedProvider.notifier).set(null);
          run = _execute(entry, repository);
        });
        if (run != null) {
          final result = await run!;
          results[entry.id] = result;
          await _finishDownload(entry, result);
        }
      } on Object catch (error) {
        final cancelled = error is FfiException && error.isCancelled;
        if (!cancelled) {
          await _reportResumeFailure(error, entry);
        }
        if (!logErrors) rethrow;
        if (!cancelled) {
          debugPrint('[ExtractProgress] resume ${entry.id} skipped: $error');
        }
      }
    }
    return results;
  }

  /// Opens or saves a finished download the same way for a download that was
  /// never paused and one resumed after Pause, then reports its outcome.
  Future<void> _finishDownload(
    TransferRequest entry,
    Map<String, dynamic> result,
  ) async {
    String? errorMessage;
    try {
      errorMessage = await ref.read(extractResultDelivererProvider)(result);
    } on Object catch (error) {
      if (isCancelledError(error)) return;
      errorMessage = uiErrorMessage(error, fallback: _downloadFailureMessage);
    }
    if (errorMessage != null) {
      await ref
          .read(jobResultsProvider.notifier)
          .report(
            message: errorMessage,
            type: ToneToastType.error,
            actionLabel: 'Retry',
            onAction: () {
              retryTransfer(entry, keepPaused: false).ignore();
            },
          );
      return;
    }
    final outcome = downloadOutcome(
      entry.paths.length,
      result,
      destPath: entry.destPath,
    );
    await ref
        .read(jobResultsProvider.notifier)
        .report(message: outcome.message, sub: outcome.sub, type: outcome.type);
  }

  static const _downloadFailureMessage =
      'Could not prepare the download. Check the connection and try again.';

  Future<void> _reportResumeFailure(Object error, TransferRequest entry) {
    return ref
        .read(jobResultsProvider.notifier)
        .report(
          message: uiErrorMessage(error, fallback: _downloadFailureMessage),
          type: ToneToastType.error,
          actionLabel: 'Retry',
          onAction: () {
            retryTransfer(entry, keepPaused: true).ignore();
          },
        );
  }

  Future<void> _reportError(String message) {
    return ref
        .read(jobResultsProvider.notifier)
        .report(message: message, type: ToneToastType.error);
  }

  /// Runs the same failed download again after a Retry action: same snapshot,
  /// selection and destination, with the repository looked up fresh so a
  /// disconnected backup or locked vault fails gently.
  Future<void> retryTransfer(
    TransferRequest entry, {
    required bool keepPaused,
  }) async {
    RepositoryConfig? repository;
    Object? lookupFailure;
    try {
      repository = await _repositoryFor(entry);
    } on Object catch (error) {
      lookupFailure = error;
    }
    if (lookupFailure == null && repository == null) {
      await _serialized(() async {
        await _store.remove(entry.id);
        await discardDownloadFolder(entry.destPath);
        if (ref.read(extractPausedProvider)?.id == entry.id) {
          ref.read(extractPausedProvider.notifier).set(null);
        }
      });
      await _reportError(
        'The backup for this download is no longer available.',
      );
      return;
    }
    if (lookupFailure != null || repository == null) {
      final failure = lookupFailure!;
      await ref
          .read(jobResultsProvider.notifier)
          .report(
            message: uiErrorMessage(failure, fallback: _downloadFailureMessage),
            type: ToneToastType.error,
            actionLabel: 'Retry',
            onAction: () {
              retryTransfer(entry, keepPaused: keepPaused).ignore();
            },
          );
      return;
    }
    try {
      final result = await _execute(
        entry,
        repository,
        keepPausedOnFailure: keepPaused,
      );
      await _finishDownload(entry, result);
    } on Object catch (error) {
      final cancelled = error is FfiException && error.isCancelled;
      if (cancelled) return;
      await _reportResumeFailure(error, entry);
    }
  }

  Future<Map<String, dynamic>> _execute(
    TransferRequest entry,
    RepositoryConfig repository, {
    bool keepPausedOnFailure = true,
  }) {
    if (_activeEntry != null || _timer != null) {
      return Future.error(transferBusy);
    }
    _pauseRequested = false;
    _cancelRequested = false;
    _running = null;
    _activeEntry = entry.copyWith(
      repositoryId: repository.id,
      remote: _effectiveRemote(repository),
      path: repository.path,
    );
    startPolling();
    return _runResumed(
      entry,
      repository,
      keepPausedOnFailure: keepPausedOnFailure,
    );
  }

  Future<Map<String, dynamic>> _runResumed(
    TransferRequest entry,
    RepositoryConfig repository, {
    bool keepPausedOnFailure = true,
  }) async {
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(repository);
      _running = session.ffiRepository;
      // Paused or cancelled while still connecting: nothing to stop yet.
      if (_pauseRequested || _cancelRequested) {
        throw const FfiException('download paused', code: 'CANCELLED');
      }
      final result = await _running!.extractSelection(
        snapshotId: _activeEntry!.snapshotId,
        paths: _activeEntry!.paths,
        backupId: session.repository.id,
        destPath: _activeEntry!.destPath.isEmpty
            ? null
            : _activeEntry!.destPath,
      );
      await _serialized(() async {
        await _store.remove(entry.id);
        TransferJournal.remove(entry.id);
        _removeJournalEntries();
        if (ref.read(extractPausedProvider)?.id == entry.id) {
          ref.read(extractPausedProvider.notifier).set(null);
        }
        if (_activeEntry?.id == entry.id) _activeEntry = null;
        if (_running == session.ffiRepository) _running = null;
        stopPolling();
      });
      return result;
    } on Object catch (error) {
      final active = _activeEntry;
      final cancelled = error is FfiException && error.isCancelled;
      var kept = false;
      await _serialized(() async {
        final current = _activeEntry ?? active;
        if (cancelled && _cancelRequested) {
          if (current != null) await _store.remove(current.id);
          ref.read(extractPausedProvider.notifier).set(null);
          _removeJournalEntries();
        } else if (keepPausedOnFailure &&
            current != null &&
            !_cancelRequested) {
          // Keep the paused record so Resume or the next launch continues,
          // and after a locked vault or temporary network failure.
          await _store.put(current);
          if (_cancelRequested) {
            await _store.remove(current.id);
            ref.read(extractPausedProvider.notifier).set(null);
          } else if (_activeEntry?.id == current.id) {
            ref.read(extractPausedProvider.notifier).set(current);
            kept = true;
          } else {
            await _store.remove(current.id);
          }
          _removeJournalEntries();
          if (!cancelled) {
            debugPrint('[ExtractProgress] resume failed: $error');
          }
        } else {
          if (current != null) {
            await _store.remove(current.id);
            if (ref.read(extractPausedProvider)?.id == current.id) {
              ref.read(extractPausedProvider.notifier).set(null);
            }
          }
          _removeJournalEntries();
          state = const ExtractProgress();
          if (!cancelled) {
            debugPrint('[ExtractProgress] resume failed: $error');
          }
        }
        if (_activeEntry?.id == (current?.id ?? entry.id)) {
          _activeEntry = null;
        }
        _running = null;
        stopPolling();
      });
      if (!kept) await discardDownloadFolder(entry.destPath);
      rethrow;
    }
  }

  Future<RepositoryConfig?> _repositoryFor(TransferRequest entry) async {
    // Throw on a lookup failure so a paused download stays stored for the
    // next launch; return null only when the repository is really gone.
    final service = ref.read(repositoryConfigServiceProvider);
    final repositories = await service.getRepositories();
    // Never fall back to another backup: it does not hold this version.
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

  static String _effectiveRemote(RepositoryConfig repository) {
    if (repository.remoteName.isNotEmpty) return repository.remoteName;
    return repository.type == 'local' ? '' : repository.type;
  }

  Future<void> _poll() async {
    try {
      final ffi = ref.read(ffiRepositoryProvider);
      final data = await ffi.getExtractProgress();
      final progress = ExtractProgress.fromFfiData(data);
      final now = DateTime.now();
      double speedBytesPerSecond = 0;
      if (progress.active) {
        _sawActive = true;
      }
      if (_lastSampleAt != null && _lastBytesWritten != null) {
        final elapsedMs = now.difference(_lastSampleAt!).inMilliseconds;
        final byteDelta = progress.bytesWritten - _lastBytesWritten!;
        if (elapsedMs > 0 && byteDelta > 0) {
          speedBytesPerSecond = byteDelta * 1000 / elapsedMs;
        }
      }
      _lastSampleAt = now;
      _lastBytesWritten = progress.bytesWritten;
      state = progress;
      ref
          .read(extractTransferSpeedProvider.notifier)
          .setSpeed(speedBytesPerSecond);
      if (_sawActive && !progress.active) {
        ref.read(extractTransferSpeedProvider.notifier).reset();
        _stop();
      }
    } catch (_) {
      // Ignore transient polling errors
    }
  }
}

/// Provider holding the set of selected file paths for multi-select operations.
final selectedBrowsePathsProvider =
    NotifierProvider<SelectedBrowsePathsNotifier, Set<String>>(
      SelectedBrowsePathsNotifier.new,
    );

class SelectedBrowsePathsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => {};

  void toggle(String path) {
    if (state.contains(path)) {
      state = Set<String>.from(state)..remove(path);
    } else {
      state = Set<String>.from(state)..add(path);
    }
  }

  void selectAll(Iterable<String> paths) {
    state = Set<String>.from(state)..addAll(paths);
  }

  void clear() {
    state = {};
  }

  bool isSelected(String path) => state.contains(path);
}

import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../domain/backup_plan.dart';

part 'backup_controller.g.dart';

// ── Step labels surfaced in the UI ────────────────────────────────────────────
enum BackupStep { idle, connecting, archiving, done }

class BackupState {
  final BackupStep step;
  final String? snapshotId;
  final BackupProgress progress;
  final Map<String, dynamic>? resultData;
  final int skippedCount;
  final List<BackupPathIssue> skipped;
  final List<String> emptySources;
  final bool allExcluded;

  const BackupState({
    this.step = BackupStep.idle,
    this.snapshotId,
    this.progress = const BackupProgress(),
    this.resultData,
    this.skippedCount = 0,
    this.skipped = const [],
    this.emptySources = const [],
    this.allExcluded = false,
  });

  bool get hasSkippedFiles => skippedCount > 0;

  BackupState copyWith({
    BackupStep? step,
    String? snapshotId,
    BackupProgress? progress,
    Map<String, dynamic>? resultData,
    int? skippedCount,
    List<BackupPathIssue>? skipped,
    List<String>? emptySources,
    bool? allExcluded,
  }) => BackupState(
    step: step ?? this.step,
    snapshotId: snapshotId ?? this.snapshotId,
    progress: progress ?? this.progress,
    resultData: resultData ?? this.resultData,
    skippedCount: skippedCount ?? this.skippedCount,
    skipped: skipped ?? this.skipped,
    emptySources: emptySources ?? this.emptySources,
    allExcluded: allExcluded ?? this.allExcluded,
  );
}

@riverpod
class BackupController extends _$BackupController {
  Timer? _progressTimer;

  @override
  FutureOr<BackupState> build() {
    ref.onDispose(_stopProgressPolling);
    return const BackupState();
  }

  Future<void> performBackup(BackupRequest request) async {
    // ── Input validation ──────────────────────────────────────────────────────
    if (request.sources
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .isEmpty) {
      state = AsyncError(
        const FfiException(
          'Select at least one source path',
          code: 'INVALID_INPUT',
        ),
        StackTrace.current,
      );
      return;
    }
    if (request.backupId.trim().isEmpty) {
      state = AsyncError(
        const FfiException(
          'No backup configured. Please choose a backup first.',
          code: 'INVALID_INPUT',
        ),
        StackTrace.current,
      );
      return;
    }

    _stopProgressPolling();

    try {
      // ── Step 1: load config and (re)connect the backend ───────────────────
      state = AsyncData(const BackupState(step: BackupStep.connecting));

      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage:
                'No backup configured. Please create a backup first.',
          );
      final repo = session.ffiRepository;

      // ── Step 2: run the backup ────────────────────────────────────────────
      state = AsyncData(const BackupState(step: BackupStep.archiving));
      await _refreshProgress(repo);
      _startProgressPolling(repo);
      final location = session.repository;
      final result = await repo.backup(
        request.copyWith(
          excludePaths: excludeBackupLocation(
            request.excludePaths,
            backupPath: location.path,
            backupType: location.type,
          ),
        ),
      );
      final data = result.data;
      await _refreshProgress(repo);
      _stopProgressPolling();

      final snapshotId = result.snapshotId;
      final currentProgress = state.value?.progress ?? const BackupProgress();
      state = AsyncData(
        BackupState(
          step: BackupStep.done,
          snapshotId: snapshotId,
          resultData: data,
          skippedCount: result.skippedCount,
          skipped: result.skipped,
          emptySources: result.emptySources,
          allExcluded: result.allExcluded,
          progress: currentProgress.copyWith(
            running: false,
            phase: 'done',
            percentDone: 1,
          ),
        ),
      );
    } on FfiException catch (e, st) {
      _stopProgressPolling();
      state = AsyncError(e, st);
    } catch (e, st) {
      _stopProgressPolling();
      state = AsyncError(FfiException(e.toString()), st);
    }
  }

  /// Clears any error / loading state back to idle so the UI can retry cleanly.
  void reset() {
    _stopProgressPolling();
    state = const AsyncData(BackupState());
  }

  void _startProgressPolling(FFIRepository repo) {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      unawaited(_refreshProgress(repo));
    });
  }

  void _stopProgressPolling() {
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  Future<void> _refreshProgress(FFIRepository repo) async {
    try {
      final progress = await repo.getBackupProgress();
      final currentState = state.value;
      if (currentState == null || currentState.step == BackupStep.done) return;
      state = AsyncData(currentState.copyWith(progress: progress));
    } catch (_) {
      // Ignore transient polling errors while the backup request is still active.
    }
  }
}

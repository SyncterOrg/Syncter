import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/ffi/repository.dart';
import '../../dashboard/data/repository_config_service.dart';

part 'backup_controller.g.dart';

// ── Step labels surfaced in the UI ────────────────────────────────────────────
enum BackupStep { idle, connecting, archiving, done }

class BackupState {
  final BackupStep step;
  final String? snapshotId;
  final BackupProgress progress;
  final Map<String, dynamic>? resultData;

  const BackupState({
    this.step = BackupStep.idle,
    this.snapshotId,
    this.progress = const BackupProgress(),
    this.resultData,
  });

  BackupState copyWith({
    BackupStep? step,
    String? snapshotId,
    BackupProgress? progress,
    Map<String, dynamic>? resultData,
  }) => BackupState(
    step: step ?? this.step,
    snapshotId: snapshotId ?? this.snapshotId,
    progress: progress ?? this.progress,
    resultData: resultData ?? this.resultData,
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
    if (request.password.trim().isEmpty) {
      state = AsyncError(
        const FfiException('Password must not be empty', code: 'INVALID_INPUT'),
        StackTrace.current,
      );
      return;
    }

    _stopProgressPolling();

    final repo = ref.read(ffiRepositoryProvider);
    final configService = ref.read(repositoryConfigServiceProvider);
    try {
      // ── Step 1: load config and (re)connect the backend ───────────────────
      state = AsyncData(const BackupState(step: BackupStep.connecting));

      final repoConfig = await configService.getSelectedRepository();
      if (repoConfig == null) {
        throw const FfiException(
          'No repository configured. Please set up a repository first.',
          code: 'NO_REPO',
        );
      }
      final effectiveRemote = repoConfig.remoteName.isNotEmpty
          ? repoConfig.remoteName
          : (repoConfig.type == 'local' ? '' : repoConfig.type);
      await repo.connectWithStoredConfig(
        effectiveRemote,
        repoConfig.path,
        serializedRemoteConfig: repoConfig.rcloneConfig,
      );

      // ── Step 2: run the backup ────────────────────────────────────────────
      state = AsyncData(const BackupState(step: BackupStep.archiving));
      await _refreshProgress(repo);
      _startProgressPolling(repo);
      final data = await repo.backup(request);
      await _refreshProgress(repo);
      _stopProgressPolling();

      final snapshotId = data['snapshot_id'] as String?;
      final currentProgress = state.value?.progress ?? const BackupProgress();
      state = AsyncData(
        BackupState(
          step: BackupStep.done,
          snapshotId: snapshotId,
          resultData: data,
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

import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/ffi/repository.dart';
import '../../dashboard/data/repository_config_service.dart';

part 'backup_controller.g.dart';

// ── Step labels surfaced in the UI ────────────────────────────────────────────
enum BackupStep { idle, connecting, archiving, done }

class BackupState {
  final BackupStep step;
  final String? snapshotId;

  const BackupState({this.step = BackupStep.idle, this.snapshotId});

  BackupState copyWith({BackupStep? step, String? snapshotId}) =>
      BackupState(
        step: step ?? this.step,
        snapshotId: snapshotId ?? this.snapshotId,
      );
}

@riverpod
class BackupController extends _$BackupController {
  @override
  FutureOr<BackupState> build() => const BackupState();

  Future<void> performBackup(String sourcePath, String password) async {
    // ── Input validation ──────────────────────────────────────────────────────
    if (sourcePath.trim().isEmpty) {
      state = AsyncError(
        const FfiException('Source path must not be empty', code: 'INVALID_INPUT'),
        StackTrace.current,
      );
      return;
    }
    if (password.trim().isEmpty) {
      state = AsyncError(
        const FfiException('Password must not be empty', code: 'INVALID_INPUT'),
        StackTrace.current,
      );
      return;
    }

    state = const AsyncLoading();

    final repo = ref.read(ffiRepositoryProvider);
    final configService = ref.read(repositoryConfigServiceProvider);
    try {
      // ── Step 1: load config and (re)connect the backend ───────────────────
      state = AsyncData(const BackupState(step: BackupStep.connecting));

      final repos = await configService.getRepositories();
      if (repos.isEmpty) {
        throw const FfiException(
          'No repository configured. Please set up a repository first.',
          code: 'NO_REPO',
        );
      }
      final repoConfig = repos.first;
      final effectiveRemote = repoConfig.remoteName.isNotEmpty
          ? repoConfig.remoteName
          : (repoConfig.type == 'local' ? '' : repoConfig.type);
      await repo.connect(effectiveRemote, repoConfig.path);

      // ── Step 2: run the backup ────────────────────────────────────────────
      state = AsyncData(const BackupState(step: BackupStep.archiving));
      final data = await repo.backup(sourcePath.trim(), password.trim());

      final snapshotId = data['snapshot_id'] as String?;
      state = AsyncData(BackupState(
        step: BackupStep.done,
        snapshotId: snapshotId,
      ));
    } on FfiException catch (e, st) {
      state = AsyncError(e, st);
    } catch (e, st) {
      state = AsyncError(
        FfiException(e.toString()),
        st,
      );
    }
  }

  /// Clears any error / loading state back to idle so the UI can retry cleanly.
  void reset() {
    state = const AsyncData(BackupState());
  }
}

import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/ffi/repository.dart';
import '../../dashboard/data/repository_config_service.dart';

part 'restore_controller.g.dart';

@riverpod
class RestoreController extends _$RestoreController {
  @override
  FutureOr<void> build() {
    // Initial state is idle
  }

  Future<void> performRestore(
    String snapshotID,
    String destPath,
    String password,
  ) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final configService = ref.read(repositoryConfigServiceProvider);
      final repository = await configService.getSelectedRepository();
      if (repository == null) {
        throw const FfiException(
          'No repository configured. Please select a repository first.',
          code: 'NO_REPO',
        );
      }

      final effectiveRemote = repository.remoteName.isNotEmpty
          ? repository.remoteName
          : (repository.type == 'local' ? '' : repository.type);
      await ref
          .read(ffiRepositoryProvider)
          .connectWithStoredConfig(
            effectiveRemote,
            repository.path,
            serializedRemoteConfig: repository.rcloneConfig,
          );
      await ref
          .read(ffiRepositoryProvider)
          .restore(snapshotID, destPath, password);
    });
  }

  Future<Map<String, dynamic>> downloadSnapshotArchive(
    String snapshotID,
    String password,
  ) async {
    state = const AsyncLoading();
    try {
      final configService = ref.read(repositoryConfigServiceProvider);
      final repository = await configService.getSelectedRepository();
      if (repository == null) {
        throw const FfiException(
          'No repository configured. Please select a repository first.',
          code: 'NO_REPO',
        );
      }

      final effectiveRemote = repository.remoteName.isNotEmpty
          ? repository.remoteName
          : (repository.type == 'local' ? '' : repository.type);
      await ref
          .read(ffiRepositoryProvider)
          .connectWithStoredConfig(
            effectiveRemote,
            repository.path,
            serializedRemoteConfig: repository.rcloneConfig,
          );
      final result = await ref
          .read(ffiRepositoryProvider)
          .extractSnapshotArchive(snapshotId: snapshotID, password: password);
      state = const AsyncData(null);
      return result;
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }
}

@riverpod
Future<List<String>> availableSnapshots(Ref ref) async {
  final repo = ref.watch(ffiRepositoryProvider);
  final configService = ref.watch(repositoryConfigServiceProvider);
  final repository = await configService.getSelectedRepository();
  if (repository == null) {
    return [];
  }

  final effectiveRemote = repository.remoteName.isNotEmpty
      ? repository.remoteName
      : (repository.type == 'local' ? '' : repository.type);
  await repo.connectWithStoredConfig(
    effectiveRemote,
    repository.path,
    serializedRemoteConfig: repository.rcloneConfig,
  );
  return repo.listSnapshots();
}

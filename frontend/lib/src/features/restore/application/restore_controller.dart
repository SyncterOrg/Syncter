import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/ffi/selected_repository_session.dart';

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
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage:
                'No repository configured. Please select a repository first.',
          );
      await session.ffiRepository.restore(snapshotID, destPath, password);
    });
  }

  Future<Map<String, dynamic>> downloadSnapshotArchive(
    String snapshotID,
    String password,
  ) async {
    state = const AsyncLoading();
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage:
                'No repository configured. Please select a repository first.',
          );
      final result = await session.ffiRepository.extractSnapshotArchive(
        snapshotId: snapshotID,
        password: password,
      );
      state = const AsyncData(null);
      return result;
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> restoreToDirectory({
    required String snapshotId,
    required String password,
    required String directoryHandleToken,
    String? destPath,
  }) async {
    state = const AsyncLoading();
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage:
                'No repository configured. Please select a repository first.',
          );
      final result = await session.ffiRepository.restoreSnapshotToDirectory(
        snapshotId: snapshotId,
        password: password,
        directoryHandleToken: directoryHandleToken,
        destPath: destPath,
      );
      state = const AsyncData(null);
      return result;
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String password,
    required String outputPath,
  }) async {
    state = const AsyncLoading();
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage:
                'No repository configured. Please select a repository first.',
          );
      final result = await session.ffiRepository.exportSnapshotArchive(
        snapshotId: snapshotId,
        password: password,
        outputPath: outputPath,
      );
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
  final session = await ref
      .watch(selectedRepositorySessionFacadeProvider)
      .maybeConnectSelectedRepository();
  if (session == null) {
    return [];
  }
  return session.ffiRepository.listSnapshots();
}

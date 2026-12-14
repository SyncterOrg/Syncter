import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';

part 'restore_controller.g.dart';

/// Builds a safe default destination for a restore: a fresh timestamped
/// subfolder under [basePath].
///
/// The FFI restore API has no overwrite/skip/merge option, so the UI defaults
/// to a new subfolder and lets the user opt out explicitly in the confirmation
/// sheet. Keeping the name deterministic lets the confirmation preview and the
/// actual restore use the same path.
String buildRestoreSubfolderPath(String basePath, {DateTime? now}) {
  final stamp = formatRestoreSubfolderStamp(now ?? DateTime.now());
  return p.join(basePath.trim(), 'syncter-restore-$stamp');
}

/// Timestamp suffix for a restore subfolder, in local time.
String formatRestoreSubfolderStamp(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}${two(local.month)}${two(local.day)}'
      '-${two(local.hour)}${two(local.minute)}${two(local.second)}';
}

@riverpod
class RestoreController extends _$RestoreController {
  /// The repository running a restore or download, for [cancel].
  FFIRepository? _running;

  @override
  FutureOr<void> build() {
    // Initial state is idle
  }

  /// Stops the running restore, download or export. Its call then fails with
  /// a cancelled [FfiException]; files already written stay in place.
  Future<void> cancel() async {
    await _running?.cancelOperation(EngineOperation.restore);
  }

  /// Restores [snapshotID] into [destPath].
  ///
  /// The native restore call accepts only the snapshot id, destination, and
  /// password. There is no overwrite/merge/skip policy exposed by the FFI
  /// layer: restic writes matching files over whatever already exists at
  /// [destPath]. The caller must confirm the destination before invoking this.
  Future<void> performRestore(
    String snapshotID,
    String destPath,
    String password, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage:
                'No backup configured. Please choose a backup first.',
          );
      _running = session.ffiRepository;
      await session.ffiRepository.restore(
        snapshotID,
        destPath,
        password,
        overwrite: overwrite,
        dryRun: dryRun,
        delete: delete,
        confirmDelete: confirmDelete,
        sparse: sparse,
      );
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
                'No backup configured. Please choose a backup first.',
          );
      _running = session.ffiRepository;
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

  /// Restores a snapshot into a browser-selected directory handle.
  ///
  /// [destPath] is an optional subpath inside the selected directory; the
  /// standalone-web bridge creates intermediate directories for it. Existing
  /// files inside the selected folder are overwritten — the bridge has no skip
  /// or merge option either.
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
                'No backup configured. Please choose a backup first.',
          );
      _running = session.ffiRepository;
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
                'No backup configured. Please choose a backup first.',
          );
      _running = session.ffiRepository;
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

/// Snapshot ids for the selected repository.
///
/// This is the cheap list used by callers that only need ids. Screens that show
/// restore points should watch `repositorySnapshotsProvider` instead, which
/// carries the local timestamp and tags needed for a human-readable picker.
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

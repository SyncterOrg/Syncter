import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/ffi/repository.dart';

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
      await ref
          .read(ffiRepositoryProvider)
          .restore(snapshotID, destPath, password);
    });
  }
}

@riverpod
Future<List<String>> availableSnapshots(Ref ref) async {
  final repo = ref.watch(ffiRepositoryProvider);
  return repo.listSnapshots();
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../domain/diff_result.dart';
import '../domain/extract_progress.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import 'repository_browser_controller.dart';

part 'snapshot_version_controller.g.dart';

/// Watches [repositorySnapshotsProvider] and groups snapshots by host+paths.
@riverpod
Future<List<SnapshotGroup>> repositoryGroupedSnapshots(
  Ref ref,
  RepositoryConfig repository,
) async {
  final snapshots =
      await ref.watch(repositorySnapshotsProvider(repository).future);
  return SnapshotGroup.groupSnapshots(snapshots);
}

/// Computes the diff between two snapshot versions.
@riverpod
Future<DiffResult> snapshotDiff(
  Ref ref, {
  required String snapshotId1,
  required String snapshotId2,
  required String password,
}) async {
  final ffi = ref.read(ffiRepositoryProvider);
  final data = await ffi.diffSnapshots(
    snapshotId1: snapshotId1,
    snapshotId2: snapshotId2,
    password: password,
  );
  return DiffResult.fromFfiData(data);
}

/// Controller for extract/restore progress polling.
@riverpod
class ExtractProgressController extends _$ExtractProgressController {
  Timer? _timer;

  @override
  ExtractProgress build() {
    ref.onDispose(_stop);
    return const ExtractProgress();
  }

  void startPolling() {
    _stop();
    _timer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      unawaited(_poll());
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _poll() async {
    try {
      final ffi = ref.read(ffiRepositoryProvider);
      final data = await ffi.getExtractProgress();
      final progress = ExtractProgress.fromFfiData(data);
      state = progress;
      if (!progress.active) {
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

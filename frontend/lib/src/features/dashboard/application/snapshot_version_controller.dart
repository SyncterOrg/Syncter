import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../domain/diff_result.dart';
import '../domain/extract_progress.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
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
    password: repository.password,
  );
  return DiffResult.fromFfiData(data);
}

/// Controller for extract/restore progress polling.
@riverpod
class ExtractProgressController extends _$ExtractProgressController {
  Timer? _timer;
  DateTime? _lastSampleAt;
  int? _lastBytesWritten;
  bool _sawActive = false;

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
    state = const ExtractProgress();
    ref.read(extractTransferSpeedProvider.notifier).reset();
    _timer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      unawaited(_poll());
    });
  }

  void stopPolling() {
    ref.read(extractTransferSpeedProvider.notifier).reset();
    _stop();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _lastSampleAt = null;
    _lastBytesWritten = null;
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

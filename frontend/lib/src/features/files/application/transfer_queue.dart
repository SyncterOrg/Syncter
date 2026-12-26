import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/platform/folder_access.dart';
import '../../../core/platform/keep_running.dart';
import '../data/transfers_service.dart';
import '../domain/file_actions.dart';
import '../domain/transfer_job.dart';
import '../domain/typed_path.dart';
import 'files_place_roots.dart';
import 'files_providers.dart';
import 'folder_entries.dart';

part 'transfer_queue.g.dart';

/// Names of the two ends of a job, for the clash prompt. Only known for jobs
/// started in this run.
typedef TransferPlaces = ({String from, String to});

/// The transfer queue, polled from the engine once a second. Phones start the
/// queue while the app runs. They stop it when the app leaves the screen, unless
/// the phone lets the running job go on.
@riverpod
class TransferQueue extends _$TransferQueue {
  static const _interval = Duration(seconds: 1);

  final Map<String, TransferPlaces> _places = {};
  // Last state seen per job, to spot a job that ended. Null before the first
  // read.
  Map<String, TransferState>? _lastState;
  // Absolute folder each download in this run was sent to.
  final Map<String, String> _downloadFolders = {};
  final Set<String> _pausing = {};
  // Whether folder access kept for transfers may be stored. An earlier run can
  // have left some.
  bool _accessKept = true;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _polling = false;
  bool _disposed = false;

  TransfersService get _service => ref.read(transfersServiceProvider);

  @override
  Future<List<TransferJob>> build() async {
    // The notifier outlives a rebuild, and onDispose runs before each one.
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _lifecycle?.dispose();
    });
    // Web has no engine: the queue is always empty there.
    if (kIsWeb) return const [];
    if (_isPhone) {
      _lifecycle = AppLifecycleListener(
        onResume: () => unawaited(_startQueue()),
        onPause: () {
          if (!ref.read(keepRunningProvider).held) unawaited(_stopQueue());
        },
        onDetach: () => unawaited(_stopQueue()),
      );
      unawaited(_startQueue());
    }
    _timer = Timer.periodic(_interval, (_) => unawaited(refresh()));
    final jobs = await _service.list();
    if (!_disposed) _noteEnded(jobs);
    unawaited(_forgetAccess(jobs));
    return jobs;
  }

  /// Reads the queue now. A failed read keeps the last good list, and an
  /// unchanged list is not sent to the screens again.
  Future<void> refresh() async {
    if (_polling || _disposed) return;
    _polling = true;
    try {
      final jobs = await _service.list();
      // A pause ends once the job stops running (after its current file).
      _pausing.removeWhere(
        (id) => !jobs.any(
          (job) => job.id == id && job.state == TransferState.running,
        ),
      );
      if (_disposed) return;
      if (state is! AsyncData || !listEquals(state.value, jobs)) {
        state = AsyncData(jobs);
      }
      _noteEnded(jobs);
      unawaited(_forgetAccess(jobs));
    } catch (error) {
      debugPrint('[TransferQueue] read failed: ${error.runtimeType}');
    } finally {
      _polling = false;
    }
  }

  /// Starts a copy or move. [places] names the two ends for the clash prompt.
  Future<TransferJob> add({
    required TransferKind kind,
    required String source,
    required String dest,
    required TransferPlaces places,
  }) async {
    final job = await _service.add(kind: kind, source: source, dest: dest);
    _places[job.id] = places;
    await refresh();
    return job;
  }

  /// Queues one upload job per picked path into [dest]. Every path is checked
  /// before any job starts, so one refused path queues none.
  Future<List<TransferJob>> addUploads({
    required List<String> paths,
    required String dest,
    required TransferPlaces places,
  }) async {
    final jobs = await _service.addUpload(paths: paths, dest: dest);
    for (final job in jobs) {
      _places[job.id] = places;
    }
    unawaited(_keepAccess(paths));
    await refresh();
    return jobs;
  }

  /// Queues one download job per source into [folder], an absolute folder on
  /// this device.
  Future<List<TransferJob>> addDownloads({
    required List<String> sources,
    required String folder,
    required TransferPlaces places,
  }) async {
    final jobs = await _service.addDownload(sources: sources, folder: folder);
    for (final job in jobs) {
      _places[job.id] = places;
      _downloadFolders[job.id] = folder;
    }
    unawaited(_keepAccess([folder]));
    await refresh();
    return jobs;
  }

  /// Keeps picked [paths] readable after a restart, for the jobs that are not
  /// done by then.
  Future<void> _keepAccess(List<String> paths) async {
    try {
      final access = ref.read(folderAccessServiceProvider);
      for (final path in paths) {
        await access.rememberForTransfer(path);
      }
    } catch (error) {
      debugPrint('[TransferQueue] access not kept: ${error.runtimeType}');
    } finally {
      _accessKept = true;
    }
  }

  /// Gives up the kept access once no upload or download can need it. A failed
  /// one can be tried again, so it still does.
  Future<void> _forgetAccess(List<TransferJob> jobs) async {
    if (!_accessKept || _disposed || jobs.any(_needsAccess)) return;
    _accessKept = false;
    try {
      await ref.read(folderAccessServiceProvider).forgetTransfers();
    } catch (error) {
      debugPrint('[TransferQueue] access not dropped: ${error.runtimeType}');
    }
  }

  static bool _needsAccess(TransferJob job) =>
      (job.kind == TransferKind.upload || job.kind == TransferKind.download) &&
      job.state != TransferState.done &&
      job.state != TransferState.cancelled;

  TransferPlaces? placesOf(String jobId) => _places[jobId];

  /// Finds the jobs that ended since the last read and reads the folders they
  /// changed again. The first read only takes note, so a launch refreshes
  /// nothing for jobs of an earlier run.
  void _noteEnded(List<TransferJob> jobs) {
    final last = _lastState;
    _lastState = {for (final job in jobs) job.id: job.state};
    final ended = [
      for (final job in jobs)
        if (job.state.isEnded &&
            last?[job.id] != job.state &&
            (last != null || _places.containsKey(job.id)))
          job,
    ];
    if (ended.isNotEmpty) unawaited(_refreshChangedFolders(ended));
  }

  /// Reads each listed folder that one of the [ended] jobs may have changed
  /// again, once.
  Future<void> _refreshChangedFolders(List<TransferJob> ended) async {
    final downloads = {
      for (final job in ended)
        if (_downloadFolders[job.id] case final folder?) _cleanFolder(folder),
    };
    var roots = const <LocalPlaceRoot>[];
    if (downloads.isNotEmpty) {
      try {
        roots = await ref.read(localPlaceRootsProvider.future);
      } catch (error) {
        debugPrint('[TransferQueue] places failed: ${error.runtimeType}');
      }
    }
    if (_disposed) return;
    refreshOpenListings(
      ref,
      (id) =>
          ended.any((job) => job.touches(id)) ||
          downloads.contains(_absoluteFolder(id, roots)),
    );
  }

  /// True after a pause until the job stops after its current file.
  bool isPausing(String jobId) => _pausing.contains(jobId);

  Future<void> pause(String id) => _act(() async {
    await _service.pause(id);
    _pausing.add(id);
    // The list itself stays the same until the job stops.
    ref.notifyListeners();
  });

  Future<void> resume(String id) => _act(() => _service.resume(id));

  Future<void> retry(String id) => _act(() => _service.retry(id));

  Future<void> cancel(String id) => _act(() => _service.cancel(id));

  Future<void> pauseAll() => _act(_service.pauseAll);

  Future<void> resumeAll() => _act(_service.resumeAll);

  Future<int> clearFinished() async {
    final removed = await _service.clearFinished();
    await refresh();
    return removed;
  }

  Future<void> answer(
    String id,
    ClashAnswer action, {
    required String target,
    bool applyToRest = false,
  }) => _act(
    () => _service.answer(
      id: id,
      target: target,
      action: action,
      applyToRest: applyToRest,
    ),
  );

  Future<void> _act(Future<void> Function() call) async {
    await call();
    await refresh();
  }

  Future<void> _startQueue() async {
    try {
      await _service.start();
    } catch (error) {
      debugPrint('[TransferQueue] start failed: ${error.runtimeType}');
    }
  }

  Future<void> _stopQueue() async {
    try {
      await _service.stop();
    } catch (error) {
      debugPrint('[TransferQueue] stop failed: ${error.runtimeType}');
    }
  }
}

/// The absolute folder a local folder ID stands for, or null for other places.
String? _absoluteFolder(String id, List<LocalPlaceRoot> roots) {
  final folder = locationKey(id);
  for (final root in roots) {
    final place = locationKey(root.place.id);
    if (folder != place && !folder.startsWith('$place/')) continue;
    return _cleanFolder(root.folder + folder.substring(place.length));
  }
  return null;
}

String _cleanFolder(String folder) =>
    folder.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

bool get _isPhone {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;
}

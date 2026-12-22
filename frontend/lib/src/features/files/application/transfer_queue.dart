import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/transfers_service.dart';
import '../domain/file_actions.dart';
import '../domain/folder_path.dart';
import '../domain/transfer_job.dart';
import '../domain/typed_path.dart';
import 'files_place_roots.dart';
import 'files_providers.dart';
import 'files_workspace.dart';
import 'folder_entries.dart';
import 'phone_open_folders.dart';

part 'transfer_queue.g.dart';

/// Names of the two ends of a job, for the clash prompt. Only known for jobs
/// started in this run.
typedef TransferPlaces = ({String from, String to});

/// The transfer queue, polled from the engine once a second. Phones start the
/// queue while the app runs and stop it when the app leaves the screen.
@riverpod
class TransferQueue extends _$TransferQueue {
  static const _interval = Duration(seconds: 1);

  final Map<String, TransferPlaces> _places = {};
  // Last state seen per job started in this run, to spot a job that finished.
  final Map<String, TransferState> _lastState = {};
  // Absolute folder each download in this run was sent to.
  final Map<String, String> _downloadFolders = {};
  final Set<String> _pausing = {};
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _polling = false;
  bool _disposed = false;

  TransfersService get _service => ref.read(transfersServiceProvider);

  @override
  Future<List<TransferJob>> build() async {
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
        onPause: () => unawaited(_stopQueue()),
        onDetach: () => unawaited(_stopQueue()),
      );
      unawaited(_startQueue());
    }
    _timer = Timer.periodic(_interval, (_) => unawaited(refresh()));
    return _service.list();
  }

  /// Reads the queue now. A failed read keeps the last good list.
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
      final finished = _newlyFinished(jobs);
      if (!_disposed) state = AsyncData(jobs);
      if (finished.isNotEmpty) unawaited(_refreshOpenFolders(finished));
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
    await refresh();
    return jobs;
  }

  TransferPlaces? placesOf(String jobId) => _places[jobId];

  /// Jobs started in this run that reached done since the last read. Jobs
  /// from an earlier run are skipped, so a launch refreshes nothing.
  List<TransferJob> _newlyFinished(List<TransferJob> jobs) {
    final finished = <TransferJob>[];
    for (final job in jobs) {
      if (!_places.containsKey(job.id)) continue;
      final was = _lastState[job.id];
      _lastState[job.id] = job.state;
      if (job.state == TransferState.done && was != TransferState.done) {
        finished.add(job);
      }
    }
    return finished;
  }

  /// Refreshes each open folder that a finished job wrote into, once. A folder
  /// is open when a tab or split pane shows it.
  Future<void> _refreshOpenFolders(List<TransferJob> finished) async {
    final open = <FolderPath>[
      for (final tab in ref.read(filesWorkspaceControllerProvider).tabs)
        for (final pane in tab.panes) pane.current,
      ...ref.read(phoneOpenFoldersProvider),
    ];
    final downloads = [
      for (final job in finished)
        if (_downloadFolders[job.id] != null) _downloadFolders[job.id]!,
    ];
    final roots = downloads.isEmpty
        ? const <LocalPlaceRoot>[]
        : await ref.read(localPlaceRootsProvider.future);
    if (_disposed) return;
    final targetIds = {for (final job in finished) job.dest};
    final targetFolders = {
      for (final folder in downloads) _cleanFolder(folder),
    };
    final toRefresh = <String>{};
    for (final path in open) {
      if (path.isThisDeviceRoot) continue;
      if (targetIds.contains(path.locationId)) toRefresh.add(path.locationId);
      final folder = _absoluteFolder(path, roots);
      if (folder != null && targetFolders.contains(folder)) {
        toRefresh.add(path.locationId);
      }
    }
    for (final id in toRefresh) {
      unawaited(ref.read(folderEntriesProvider(id).notifier).refresh());
    }
  }

  /// True after a pause until the job stops after its current file.
  bool isPausing(String jobId) => _pausing.contains(jobId);

  Future<void> pause(String id) async {
    _pausing.add(id);
    await _act(() => _service.pause(id));
  }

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
    bool applyToRest = false,
  }) => _act(
    () => _service.answer(id: id, action: action, applyToRest: applyToRest),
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

/// The absolute folder a local folder stands for, or null for other places.
String? _absoluteFolder(FolderPath path, List<LocalPlaceRoot> roots) {
  for (final root in roots) {
    if (root.place.id != path.place.id) continue;
    return _cleanFolder(
      [
        root.folder,
        for (final crumb in path.crumbs.skip(1)) crumb.title,
      ].join('/'),
    );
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

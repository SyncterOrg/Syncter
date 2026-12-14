import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:watcher/watcher.dart';

import 'folder_sync_watcher_base.dart';

FolderSyncWatcher createFolderSyncWatcher() => _IoFolderSyncWatcher();

/// The app's own support, cache and temp folders. Changes inside them never
/// count: the database, logs and restic cache change during every run, so a
/// watched folder that contains them would trigger itself forever.
final Future<List<String>> _ownFolders = () async {
  final folders = <String>[];
  for (final read in [
    getApplicationSupportDirectory,
    getApplicationCacheDirectory,
    getTemporaryDirectory,
  ]) {
    try {
      folders.add(p.normalize((await read()).path));
    } on Object {
      // No path provider (tests, unsupported platform): nothing to skip.
    }
  }
  return folders;
}();

class _IoFolderSyncWatcher implements FolderSyncWatcher {
  StreamSubscription<WatchEvent>? _subscription;
  Timer? _debounce;

  @override
  Future<void> start({
    required String path,
    required Duration debounce,
    required void Function() onChange,
  }) async {
    await stop();
    final ignored = await _ownFolders;
    try {
      final watcher = DirectoryWatcher(path);
      _subscription = watcher.events.listen(
        (event) {
          final changed = p.normalize(event.path);
          if (ignored.any(
            (root) => root == changed || p.isWithin(root, changed),
          )) {
            return;
          }
          _debounce?.cancel();
          _debounce = Timer(debounce, onChange);
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('[FolderSyncWatcher] $path: $error\n$stackTrace');
        },
      );
    } on Object catch (error, stackTrace) {
      // Watch limits, permissions, network mounts: the 15-minute scheduler
      // remains the fallback.
      debugPrint('[FolderSyncWatcher] $path unavailable: $error\n$stackTrace');
    }
  }

  @override
  Future<void> stop() async {
    _debounce?.cancel();
    _debounce = null;
    await _subscription?.cancel();
    _subscription = null;
  }
}

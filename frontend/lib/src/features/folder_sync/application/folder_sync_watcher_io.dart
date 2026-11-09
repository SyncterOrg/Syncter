import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:watcher/watcher.dart';

import 'folder_sync_watcher_base.dart';

FolderSyncWatcher createFolderSyncWatcher() => _IoFolderSyncWatcher();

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
    try {
      final watcher = DirectoryWatcher(path);
      _subscription = watcher.events.listen(
        (_) {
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

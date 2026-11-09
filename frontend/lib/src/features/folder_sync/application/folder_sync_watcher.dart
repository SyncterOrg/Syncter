import 'folder_sync_watcher_stub.dart'
    if (dart.library.io) 'folder_sync_watcher_io.dart'
    as impl;

/// Watches one local sync root and emits a debounced change signal.
abstract class FolderSyncWatcher {
  Future<void> start({
    required String path,
    required Duration debounce,
    required void Function() onChange,
  });

  Future<void> stop();
}

FolderSyncWatcher createFolderSyncWatcher() => impl.createFolderSyncWatcher();

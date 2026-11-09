import 'folder_sync_watcher_base.dart';

FolderSyncWatcher createFolderSyncWatcher() => _NoopFolderSyncWatcher();

class _NoopFolderSyncWatcher implements FolderSyncWatcher {
  @override
  Future<void> start({
    required String path,
    required Duration debounce,
    required void Function() onChange,
  }) async {}

  @override
  Future<void> stop() async {}
}

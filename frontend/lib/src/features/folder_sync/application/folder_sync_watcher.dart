import 'folder_sync_watcher_base.dart';
import 'folder_sync_watcher_stub.dart'
    if (dart.library.io) 'folder_sync_watcher_io.dart'
    as impl;

export 'folder_sync_watcher_base.dart';

FolderSyncWatcher createFolderSyncWatcher() => impl.createFolderSyncWatcher();

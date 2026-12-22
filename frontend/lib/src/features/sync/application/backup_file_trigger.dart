import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../folder_sync/application/folder_sync_watcher.dart';
import '../domain/sync_types.dart';

part 'backup_file_trigger.g.dart';

/// Creates the folder watchers; tests override it so they never touch the
/// file system.
final backupFolderWatcherFactoryProvider =
    Provider<FolderSyncWatcher Function()>((ref) => createFolderSyncWatcher);

/// Whether this process runs Dart file watchers for backup sources. Native
/// platforms let the Go scheduler watch files; the browser keeps them here.
@Riverpod(keepAlive: true)
bool backupFileWatchersEnabled(Ref ref) => kIsWeb;

/// Watches the source folders of backup policies set to the "File change"
/// trigger. The queue calls [reconcile] on each evaluation and enqueues a
/// backup when [onChange] fires; the periodic evaluation remains the
/// fallback when a folder cannot be watched.
class BackupFileTrigger {
  BackupFileTrigger({
    required void Function(String repositoryId) onChange,
    FolderSyncWatcher Function()? createWatcher,
    bool? watchFiles,
  }) : _onChange = onChange,
       _createWatcher = createWatcher ?? createFolderSyncWatcher,
       _watchFiles = watchFiles ?? kIsWeb;

  final void Function(String repositoryId) _onChange;
  final FolderSyncWatcher Function() _createWatcher;
  final bool _watchFiles;

  /// Serialises reconcile and stop: the evaluation timer can fire again
  /// while an earlier call still starts or stops watchers, and overlapping
  /// runs would start the same watcher twice.
  Future<void> _pending = Future<void>.value();

  /// One entry per (repositoryId, source folder), so a folder listed by two
  /// repositories is watched once per repository and never twice.
  final Map<(String, String), _WatchedFolder> _watchers = {};
  bool _stopped = false;

  /// Brings the watcher set in line with [policies]: starts watchers for
  /// qualifying sources, leaves unchanged watchers running (restarting one
  /// re-walks the whole folder tree) and stops the rest.
  Future<void> reconcile(List<(String, SyncPolicy)> policies) =>
      _enqueue(() => _reconcile(policies));

  /// Stops every watcher; later [onChange] callbacks do nothing.
  Future<void> stop() {
    _stopped = true;
    return _enqueue(_stopAll);
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final run = _pending.then((_) => task());
    final guarded = run.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('[BackupFileTrigger] failed: $error\n$stackTrace');
      },
    );
    _pending = guarded;
    return guarded;
  }

  Future<void> _reconcile(List<(String, SyncPolicy)> policies) async {
    if (_stopped) return;
    if (!_watchFiles) {
      // Native platforms run the watchers in the Go scheduler service.
      await _stopAll();
      return;
    }
    final desired = <(String, String), Duration>{};
    for (final (repositoryId, policy) in policies) {
      if (policy.mode != SyncMode.backup ||
          policy.trigger != SyncTrigger.onFileChange) {
        continue;
      }
      final debounce = Duration(seconds: policy.debounceSeconds.clamp(2, 3600));
      for (final source in policy.syncSources) {
        final path = source.trim();
        if (path.isEmpty) continue;
        desired[(repositoryId, path)] = debounce;
      }
    }

    // Stop first: a changed folder or debounce drops its key here and gets a
    // fresh watcher below, so the old watcher never overlaps the new one.
    for (final key in _watchers.keys.toList()) {
      final watched = _watchers[key]!;
      final keep = desired[key];
      if (keep != null && keep == watched.debounce) continue;
      _watchers.remove(key);
      try {
        await watched.watcher.stop();
      } on Object catch (error, stackTrace) {
        debugPrint('[BackupFileTrigger] stop failed: $error\n$stackTrace');
      }
    }

    for (final entry in desired.entries) {
      if (_watchers.containsKey(entry.key)) continue;
      final watcher = _createWatcher();
      try {
        await watcher.start(
          path: entry.key.$2,
          debounce: entry.value,
          onChange: () => _handleChange(entry.key.$1),
        );
      } on Object catch (error, stackTrace) {
        debugPrint('[BackupFileTrigger] start failed: $error\n$stackTrace');
        try {
          await watcher.stop();
        } on Object catch (stopError, stopStackTrace) {
          debugPrint(
            '[BackupFileTrigger] stop failed: $stopError\n$stopStackTrace',
          );
        }
        continue;
      }
      _watchers[entry.key] = _WatchedFolder(watcher, entry.value);
    }
  }

  Future<void> _stopAll() async {
    final watched = _watchers.values.toList();
    _watchers.clear();
    for (final folder in watched) {
      try {
        await folder.watcher.stop();
      } on Object catch (error, stackTrace) {
        debugPrint('[BackupFileTrigger] stop failed: $error\n$stackTrace');
      }
    }
  }

  void _handleChange(String repositoryId) {
    if (_stopped) return;
    _onChange(repositoryId);
  }
}

class _WatchedFolder {
  const _WatchedFolder(this.watcher, this.debounce);

  final FolderSyncWatcher watcher;
  final Duration debounce;
}

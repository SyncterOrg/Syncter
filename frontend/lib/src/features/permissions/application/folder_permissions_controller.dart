import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/folder_permission_service.dart';
import '../domain/folder_access.dart';

part 'folder_permissions_controller.g.dart';

/// Status for every saved folder bookmark, keyed by stored path.
@riverpod
class FolderPermissionsController extends _$FolderPermissionsController {
  AppLifecycleListener? _lifecycle;

  @override
  Future<Map<String, FolderAccessStatus>> build() async {
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(refreshAll()));
    ref.onDispose(() {
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    return ref.read(folderPermissionServiceProvider).statusAll();
  }

  bool _refreshing = false;

  Future<void> refreshAll() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final next = await AsyncValue.guard(
        () => ref.read(folderPermissionServiceProvider).statusAll(),
      );
      if (ref.mounted) state = next;
    } finally {
      _refreshing = false;
    }
  }

  Future<FolderAccessStatus> refreshPath(String path) async {
    final status = await ref
        .read(folderPermissionServiceProvider)
        .statusFor(path);
    if (ref.mounted) {
      final current =
          state.asData?.value ?? const <String, FolderAccessStatus>{};
      state = AsyncData({...current, path: status});
    }
    return status;
  }

  Future<void> remember(String path) async {
    await ref.read(folderPermissionServiceProvider).remember(path);
    // No screen shows the status any more; the folder is remembered.
    if (ref.mounted) await refreshPath(path);
  }

  bool _picking = false;

  /// Shows the iOS folder picker and records the bookmark and status.
  /// A second tap while the picker is open does nothing: iOS cannot present
  /// two document pickers at once.
  Future<FolderAccessStatus?> pickFolder() async {
    if (_picking) return null;
    _picking = true;
    try {
      final picked = await ref
          .read(folderPermissionServiceProvider)
          .pickFolder();
      if (picked != null && ref.mounted) {
        final current =
            state.asData?.value ?? const <String, FolderAccessStatus>{};
        state = AsyncData({...current, picked.path: picked});
      }
      return picked;
    } finally {
      _picking = false;
    }
  }

  /// Holds access for the folder before a job reads or writes it.
  Future<bool> beginAccess(String path) =>
      ref.read(folderPermissionServiceProvider).beginAccess(path);

  /// Releases access after a job.
  Future<void> endAccess(String path) =>
      ref.read(folderPermissionServiceProvider).endAccess(path);
}

/// Current status for one saved folder, following the map controller.
@riverpod
Future<FolderAccessStatus> folderAccessStatus(Ref ref, String path) async {
  final statuses = await ref.watch(folderPermissionsControllerProvider.future);
  final cached = statuses[path];
  if (cached != null) return cached;
  return ref.read(folderPermissionServiceProvider).statusFor(path);
}

/// iCloud placeholder downloads before a backup on iOS.
@Riverpod(keepAlive: true)
class IcloudDownloadController extends _$IcloudDownloadController {
  StreamSubscription<IcloudDownloadProgress>? _subscription;

  @override
  IcloudDownloadState build() {
    _subscription = ref
        .read(folderPermissionServiceProvider)
        .icloudProgress
        .listen(
          (progress) {
            if (!ref.mounted || !state.running) return;
            state = state.copyWith(
              downloaded: progress.downloaded,
              total: progress.total,
              currentPath: progress.currentPath,
            );
          },
          onError: (Object error) {
            debugPrint('[IcloudDownload] progress error: $error');
          },
        );
    ref.onDispose(() {
      _subscription?.cancel();
      _subscription = null;
    });
    return const IcloudDownloadState.idle();
  }

  bool _busy = false;

  Future<IcloudDownloadResult> download(List<String> paths) async {
    if (_busy) return const IcloudDownloadResult.none();
    _busy = true;
    state = IcloudDownloadState(
      running: true,
      total: paths.length,
      downloaded: 0,
    );
    try {
      final result = await ref
          .read(folderPermissionServiceProvider)
          .downloadIcloudItems(paths);
      if (ref.mounted) {
        state = IcloudDownloadState(
          running: false,
          downloaded: result.downloaded,
          total: result.total,
          failedPaths: result.failedPaths,
          cancelled: result.cancelled,
          finished: true,
        );
      }
      return result;
    } on Object {
      // The backup maps the failure to its own state; the download card must
      // not stay on "Getting files from iCloud".
      if (ref.mounted) state = const IcloudDownloadState.idle();
      rethrow;
    } finally {
      _busy = false;
    }
  }

  Future<void> cancel() =>
      ref.read(folderPermissionServiceProvider).cancelIcloudDownload();
}

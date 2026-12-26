import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/storage_access_service.dart';
import '../domain/storage_access.dart';

part 'storage_access_controller.g.dart';

/// Whether Android stops Syncter when nobody opened it for some months. Read
/// again when the app comes back from Android's settings.
@riverpod
Future<bool> pausedWhenUnused(Ref ref) {
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  return ref.watch(storageAccessServiceProvider).pausedWhenUnused();
}

/// Android shared-storage access state. Refreshes itself when the app comes
/// back from the All files access page or Android Settings.
@riverpod
class StorageAccessController extends _$StorageAccessController {
  AppLifecycleListener? _lifecycle;
  bool _busy = false;

  @override
  Future<StorageAccessStatus> build() async {
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(refreshStatus()),
    );
    ref.onDispose(() {
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    return ref.read(storageAccessServiceProvider).status();
  }

  Future<void> refreshStatus() async {
    if (!ref.mounted || _busy) return;
    final next = await AsyncValue.guard(
      () => ref.read(storageAccessServiceProvider).status(),
    );
    if (!ref.mounted) return;
    state = next;
  }

  /// Opens All files access (Android 11+) or asks the runtime permission
  /// question (Android 10-). A screen returning here refreshes on resume.
  Future<void> requestAccess() async {
    if (_busy) return;
    _busy = true;
    try {
      final next = await AsyncValue.guard(
        () => ref.read(storageAccessServiceProvider).request(),
      );
      if (!ref.mounted) return;
      state = next;
    } finally {
      _busy = false;
    }
  }

  Future<void> openAppSettings() =>
      ref.read(storageAccessServiceProvider).openAppSettings();

  Future<void> openNotificationSettings() =>
      ref.read(storageAccessServiceProvider).openNotificationSettings();

  /// `Android/data` or `Android/obb` when [path] is a protected folder.
  Future<String?> protectedFolderName(String path) =>
      ref.read(storageAccessServiceProvider).protectedFolderName(path);

  Future<bool> isProtectedFolder(String path) =>
      ref.read(storageAccessServiceProvider).isProtectedFolder(path);
}

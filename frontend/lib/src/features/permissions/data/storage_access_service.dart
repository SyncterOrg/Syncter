import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/storage_access.dart';

final storageAccessServiceProvider = Provider<StorageAccessService>(
  (ref) => StorageAccessService(),
);

/// Android shared-storage access over the `org.syncter/storage_access` channel.
///
/// Android 11+ maps to the "All files access" settings page; Android 10 and
/// older use the runtime READ/WRITE permissions. Other platforms report
/// [StorageAccessState.notNeeded] and never touch the channel.
class StorageAccessService {
  StorageAccessService({
    MethodChannel channel = const MethodChannel('org.syncter/storage_access'),
    TargetPlatform? platform,
    bool? isWeb,
  }) : _channel = channel,
       _platform = platform ?? defaultTargetPlatform,
       _isWeb = isWeb ?? kIsWeb;

  final MethodChannel _channel;
  final TargetPlatform _platform;
  final bool _isWeb;

  bool get _isAndroid => !_isWeb && _platform == TargetPlatform.android;

  static bool get _hasBinding {
    try {
      ServicesBinding.instance;
      return true;
    } on Object {
      return false;
    }
  }

  Future<StorageAccessStatus> status() async {
    if (!_isAndroid || !_hasBinding) {
      return const StorageAccessStatus.notNeeded();
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('status');
      return _parseStatus(raw);
    } on MissingPluginException {
      // No native channel (widget tests, unsupported builds): do not block.
      return const StorageAccessStatus.notNeeded();
    } on Object catch (error) {
      debugPrint('[StorageAccess] status failed: $error');
      return const StorageAccessStatus.denied();
    }
  }

  /// Opens the Android 11+ All files access page, or shows the runtime
  /// question on older phones. The returned status is the state after the
  /// user returns from the page or answers the question.
  Future<StorageAccessStatus> request() async {
    if (!_isAndroid || !_hasBinding) {
      return const StorageAccessStatus.notNeeded();
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('request');
      if (raw != null) return _parseStatus(raw);
      return await status();
    } on MissingPluginException {
      return const StorageAccessStatus.notNeeded();
    } on Object catch (error) {
      debugPrint('[StorageAccess] request failed: $error');
      return await status();
    }
  }

  Future<void> openAppSettings() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('openAppSettings');
    } on Object catch (error) {
      debugPrint('[StorageAccess] openAppSettings failed: $error');
    }
  }

  Future<void> openNotificationSettings() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('openNotificationSettings');
    } on Object catch (error) {
      debugPrint('[StorageAccess] openNotificationSettings failed: $error');
    }
  }

  /// Returns `Android/data` or `Android/obb` when [path] is inside a folder
  /// Android never lets apps read, otherwise null.
  Future<String?> protectedFolderName(String path) async {
    if (!_isAndroid || path.trim().isEmpty) return null;
    final local = protectedFolderNameSync(path);
    try {
      final native = await _channel.invokeMethod<String>('isProtectedFolder', {
        'path': path,
      });
      if (native != null && native.isNotEmpty) return native;
    } on Object catch (error) {
      debugPrint('[StorageAccess] protected folder check failed: $error');
    }
    return local;
  }

  Future<bool> isProtectedFolder(String path) async =>
      await protectedFolderName(path) != null;

  /// Platform-independent fallback matching the native Android check.
  static String? protectedFolderNameSync(String path) {
    final parts = path
        .split(RegExp(r'[/\\]'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    for (var i = 0; i < parts.length - 1; i++) {
      if (parts[i].toLowerCase() != 'android') continue;
      final next = parts[i + 1].toLowerCase();
      if (next == 'data') return 'Android/data';
      if (next == 'obb') return 'Android/obb';
    }
    return null;
  }

  StorageAccessStatus _parseStatus(Map<String, Object?>? raw) {
    if (raw == null) return const StorageAccessStatus.denied();
    final usesAllFiles = raw['allFiles'] == true;
    final apiRaw = raw['apiLevel'];
    final apiLevel = apiRaw is num
        ? apiRaw.toInt()
        : int.tryParse('${apiRaw ?? ''}');
    final stateRaw = (raw['state'] ?? '').toString();
    final granted = raw['granted'] == true;
    final state = switch (stateRaw) {
      'granted' => StorageAccessState.granted,
      'permanentlyDenied' => StorageAccessState.permanentlyDenied,
      'denied' => StorageAccessState.denied,
      _ => granted ? StorageAccessState.granted : StorageAccessState.denied,
    };
    return StorageAccessStatus(
      state: state,
      usesAllFilesSettings: usesAllFiles,
      apiLevel: apiLevel,
    );
  }
}

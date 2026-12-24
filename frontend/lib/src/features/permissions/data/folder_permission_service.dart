import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../domain/folder_access.dart';

final folderPermissionServiceProvider = Provider<FolderPermissionService>(
  (ref) => FolderPermissionService(ref.watch(appDatabaseProvider)),
);

/// The iCloud channel could not prepare the chosen folders before a backup.
/// Whole folders are unreadable, so the backup must stop instead of skipping.
class IcloudDownloadException implements Exception {
  const IcloudDownloadException(this.code);

  final String code;

  @override
  String toString() => 'IcloudDownloadException($code)';
}

/// Per-folder security-scoped bookmarks on iOS and macOS over the
/// `org.syncter/folder_access` channel.
///
/// Bookmarks live in `appPreferences` under the same `folder_bookmark:`
/// prefix as the existing startup restore, so a folder remembered here is
/// reopened on the next launch too. Other platforms report
/// [FolderAccessState.notNeeded] and do nothing.
class FolderPermissionService {
  FolderPermissionService(
    this._database, {
    MethodChannel channel = const MethodChannel('org.syncter/folder_access'),
    EventChannel progressChannel = const EventChannel(
      'org.syncter/folder_access_progress',
    ),
    TargetPlatform? platform,
    bool? isWeb,
  }) : _channel = channel,
       _progressChannel = progressChannel,
       _platform = platform ?? defaultTargetPlatform,
       _isWeb = isWeb ?? kIsWeb;

  static const _prefix = 'folder_bookmark:';

  final AppDatabase _database;
  final MethodChannel _channel;
  final EventChannel _progressChannel;
  final TargetPlatform _platform;
  final bool _isWeb;

  bool get _isIOS => !_isWeb && _platform == TargetPlatform.iOS;
  bool get _isMacOS => !_isWeb && _platform == TargetPlatform.macOS;
  bool get isSupported => _isIOS || _isMacOS;

  /// Folders held open for work that starts by itself. Null until [holdAll].
  Set<String>? _held;

  /// iCloud downloads run one after another: the system part takes only one.
  Future<void> _downloads = Future.value();

  /// Keeps every remembered iPhone folder open while the app runs, also the ones
  /// chosen from now on: the engine starts scheduled work without asking the app.
  Future<void> holdAll() async {
    if (!_isIOS) return;
    final held = _held ??= {};
    final rows = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.like('$_prefix%'))).get();
    for (final row in rows) {
      final path = row.key.substring(_prefix.length);
      if (!held.contains(path) && await beginAccess(path)) held.add(path);
    }
  }

  /// Persists a bookmark for [path] after the user picked it.
  Future<void> remember(String path) async {
    if (!isSupported || path.trim().isEmpty) return;
    try {
      final bookmark = await _channel.invokeMethod<String>('create', {
        'path': path,
      });
      if (bookmark != null && bookmark.isNotEmpty) {
        await _store(path, bookmark);
      }
    } on Object catch (error) {
      debugPrint('[FolderPermission] bookmark not saved: ${_errorCode(error)}');
    }
  }

  /// Shows the system folder picker on iOS and saves the bookmark.
  /// Returns null when cancelled or on platforms without the picker.
  Future<FolderAccessStatus?> pickFolder() async {
    if (!_isIOS) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('pickFolder');
      if (raw == null) return null;
      final path = (raw['path'] ?? '').toString();
      if (path.isEmpty) return null;
      final bookmark = raw['bookmark'];
      if (bookmark is String && bookmark.isNotEmpty) {
        await _store(path, bookmark);
      }
      return FolderAccessStatus(
        path: path,
        state: FolderAccessState.ok,
        resolvedPath: path,
        bookmark: bookmark is String && bookmark.isNotEmpty ? bookmark : null,
        needsRepick: false,
      );
    } on Object catch (error) {
      debugPrint(
        '[FolderPermission] folder picker failed: ${_errorCode(error)}',
      );
      return null;
    }
  }

  /// Checks access for a saved [path]. Refreshed bookmarks are saved again.
  Future<FolderAccessStatus> statusFor(String path) async {
    if (!isSupported) return FolderAccessStatus.notNeeded(path);
    final bookmark = await _bookmarkFor(path);
    if (bookmark == null || bookmark.isEmpty) {
      return FolderAccessStatus(
        path: path,
        state: FolderAccessState.missing,
        needsRepick: true,
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('status', {
        'path': path,
        'bookmark': bookmark,
      });
      if (raw == null) {
        return FolderAccessStatus(
          path: path,
          state: FolderAccessState.gone,
          needsRepick: true,
        );
      }
      return await _parseStatus(path, raw, bookmark);
    } on PlatformException catch (error) {
      debugPrint('[FolderPermission] status failed: ${error.code}');
      return FolderAccessStatus(
        path: path,
        state: FolderAccessState.gone,
        needsRepick: true,
      );
    } on Object catch (error) {
      debugPrint('[FolderPermission] status failed: ${_errorCode(error)}');
      return FolderAccessStatus(
        path: path,
        state: FolderAccessState.gone,
        needsRepick: true,
      );
    }
  }

  /// First time the folder is checked, or when the platform requires access
  /// around a job (iOS). [statusFor] still reports a missing bookmark.
  Future<FolderAccessStatus> refreshStatusFor(String path) async {
    if (!isSupported) return FolderAccessStatus.notNeeded(path);
    return statusFor(path);
  }

  /// Status for every saved bookmark, keyed by stored path.
  Future<Map<String, FolderAccessStatus>> statusAll() async {
    if (!isSupported) return const {};
    final rows = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.like('$_prefix%'))).get();
    final result = <String, FolderAccessStatus>{};
    for (final row in rows) {
      final path = row.key.substring(_prefix.length);
      if (path.isEmpty) continue;
      try {
        final raw = await _channel.invokeMapMethod<String, Object?>('status', {
          'path': path,
          'bookmark': row.value,
        });
        if (raw == null) {
          result[path] = FolderAccessStatus(
            path: path,
            state: FolderAccessState.gone,
            needsRepick: true,
          );
        } else {
          result[path] = await _parseStatus(path, raw, row.value);
        }
      } on PlatformException catch (error) {
        debugPrint('[FolderPermission] status failed: ${error.code}');
        result[path] = FolderAccessStatus(
          path: path,
          state: FolderAccessState.gone,
          needsRepick: true,
        );
      } on Object catch (error) {
        debugPrint('[FolderPermission] status failed: ${_errorCode(error)}');
        result[path] = FolderAccessStatus(
          path: path,
          state: FolderAccessState.gone,
          needsRepick: true,
        );
      }
    }
    return result;
  }

  /// Holds security-scoped access for the folder before a job reads or writes
  /// it. Pair with [endAccess] in a finally block.
  Future<bool> beginAccess(String path) async {
    if (!isSupported) return true;
    final bookmark = await _bookmarkFor(path);
    if (bookmark == null || bookmark.isEmpty) return false;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'beginAccess',
        {'path': path, 'bookmark': bookmark},
      );
      if (raw == null) return false;
      if (raw['granted'] is bool) return raw['granted'] == true;
      return true;
    } on Object catch (error) {
      debugPrint('[FolderPermission] beginAccess failed: ${_errorCode(error)}');
      return false;
    }
  }

  /// Releases the access held by [beginAccess].
  Future<void> endAccess(String path) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('endAccess', {'path': path});
    } on Object catch (error) {
      debugPrint('[FolderPermission] endAccess failed: ${_errorCode(error)}');
    }
  }

  /// Downloads iCloud placeholders under [paths] before a backup. Files that
  /// fail are returned in [IcloudDownloadResult.failedPaths] so the engine
  /// lists them as skipped. Throws [IcloudDownloadException] when the channel
  /// itself fails, because then the whole chosen folder cannot be read.
  ///
  /// With [placeholdersOnly], only files that older iOS versions replace by a
  /// hidden `.name.icloud` file are fetched. Newer versions fetch a file when
  /// the engine reads it.
  Future<IcloudDownloadResult> downloadIcloudItems(
    List<String> paths, {
    bool placeholdersOnly = false,
  }) {
    final result = _downloads.then(
      (_) => _downloadIcloudItems(paths, placeholdersOnly),
    );
    _downloads = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<IcloudDownloadResult> _downloadIcloudItems(
    List<String> paths,
    bool placeholdersOnly,
  ) async {
    if (!_isIOS || paths.isEmpty) return const IcloudDownloadResult.none();
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'downloadICloud',
        {
          'paths': paths.toList(growable: false),
          'placeholdersOnly': placeholdersOnly,
        },
      );
      if (raw == null) {
        throw const IcloudDownloadException('unavailable');
      }
      final failedRaw = raw['failed'];
      final failed = failedRaw is List
          ? failedRaw.map((entry) => entry.toString()).toList(growable: false)
          : const <String>[];
      return IcloudDownloadResult(
        total: _asInt(raw['total']),
        downloaded: _asInt(raw['downloaded']),
        failedPaths: failed,
        cancelled: raw['cancelled'] == true,
      );
    } on IcloudDownloadException {
      rethrow;
    } on Object catch (error) {
      debugPrint(
        '[FolderPermission] iCloud download failed: ${_errorCode(error)}',
      );
      throw IcloudDownloadException(_errorCode(error));
    }
  }

  Future<void> cancelIcloudDownload() async {
    if (!_isIOS) return;
    try {
      await _channel.invokeMethod<void>('cancelICloud');
    } on Object catch (error) {
      debugPrint(
        '[FolderPermission] iCloud cancel failed: ${_errorCode(error)}',
      );
    }
  }

  Stream<IcloudDownloadProgress> get icloudProgress {
    if (!_isIOS) return const Stream.empty();
    return _progressChannel.receiveBroadcastStream().map((event) {
      final map = event is Map ? event : const {};
      return IcloudDownloadProgress(
        downloaded: _asInt(map['downloaded']),
        total: _asInt(map['total']),
        currentPath: (map['current'] ?? '').toString(),
        finished: map['finished'] == true,
      );
    });
  }

  Future<FolderAccessStatus> _parseStatus(
    String storedPath,
    Map<String, Object?> raw,
    String previousBookmark,
  ) async {
    final resolvedPath = (raw['path'] ?? '').toString();
    final refreshed = raw['bookmark'];
    final bookmark = refreshed is String && refreshed.isNotEmpty
        ? refreshed
        : previousBookmark;
    if (refreshed is String &&
        refreshed.isNotEmpty &&
        refreshed != previousBookmark) {
      await _store(storedPath, refreshed);
    }
    final state = switch ((raw['state'] ?? '').toString()) {
      'ok' => FolderAccessState.ok,
      'stale' => FolderAccessState.stale,
      'moved' => FolderAccessState.moved,
      'denied' => FolderAccessState.denied,
      'gone' => FolderAccessState.gone,
      _ => FolderAccessState.gone,
    };
    return FolderAccessStatus(
      path: storedPath,
      state: state,
      resolvedPath: resolvedPath.isEmpty ? storedPath : resolvedPath,
      bookmark: bookmark,
      needsRepick: _needsRepick(state),
    );
  }

  bool _needsRepick(FolderAccessState state) {
    switch (state) {
      case FolderAccessState.ok:
      case FolderAccessState.notNeeded:
        return false;
      case FolderAccessState.stale:
      case FolderAccessState.moved:
        // A macOS stale/moved bookmark was refreshed and remains usable; on
        // iOS stale means access ended and the folder must be picked again.
        return _isIOS;
      case FolderAccessState.gone:
      case FolderAccessState.denied:
      case FolderAccessState.missing:
        return true;
    }
  }

  Future<String?> _bookmarkFor(String path) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals('$_prefix$path'))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _store(String path, String bookmark) async {
    await _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: '$_prefix$path', value: bookmark),
        );
    if (_held != null) await holdAll();
  }

  static String _errorCode(Object error) =>
      error is PlatformException ? error.code : error.runtimeType.toString();

  static int _asInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}') ?? 0;
  }
}

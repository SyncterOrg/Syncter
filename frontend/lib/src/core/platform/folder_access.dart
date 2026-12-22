import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';

/// Keeps folders the user picked readable across launches.
///
/// On macOS the sandbox grants access to a picked folder only until the app
/// quits. [remember] stores a security-scoped bookmark for the folder and
/// [restoreAll] reopens every stored bookmark at startup. Other platforms need
/// neither, so both calls are no-ops there.
class FolderAccessService {
  FolderAccessService(
    this._database, {
    MethodChannel channel = const MethodChannel('org.syncter/folder_access'),
    bool? enabled,
  }) : _channel = channel,
       _enabled =
           enabled ??
           (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS);

  static const _prefix = 'folder_bookmark:';

  /// Items that only a transfer needs, kept apart from the person's folders.
  static const _transferPrefix = 'transfer_bookmark:';

  final AppDatabase _database;
  final MethodChannel _channel;
  final bool _enabled;

  /// Call right after the user picks [path] in a folder picker.
  Future<void> remember(String path) => _remember(_prefix, path);

  /// Keeps a file or folder of a transfer readable after a restart, until
  /// [forgetTransfers].
  Future<void> rememberForTransfer(String path) =>
      _remember(_transferPrefix, path);

  /// Drops what [rememberForTransfer] kept. Every kept item costs time at each
  /// start of the app.
  Future<void> forgetTransfers() async {
    if (!_enabled) return;
    await (_database.delete(
      _database.appPreferences,
    )..where((t) => t.key.like('$_transferPrefix%'))).go();
  }

  Future<void> _remember(String prefix, String path) async {
    if (!_enabled || path.trim().isEmpty) return;
    try {
      final bookmark = await _channel.invokeMethod<String>('create', {
        'path': path,
      });
      if (bookmark != null) await _store('$prefix$path', bookmark);
    } on PlatformException catch (error) {
      // Paths are user data; log only the failure code.
      debugPrint('[FolderAccess] bookmark not saved: ${error.code}');
    }
  }

  /// Reopens every remembered folder. Returns how many were reopened.
  Future<int> restoreAll() async {
    if (!_enabled) return 0;
    final stopwatch = Stopwatch()..start();
    final rows =
        await (_database.select(_database.appPreferences)..where(
              (t) => t.key.like('$_prefix%') | t.key.like('$_transferPrefix%'),
            ))
            .get();
    var granted = 0;
    for (final row in rows) {
      try {
        final result = await _channel.invokeMapMethod<String, Object?>(
          'resolve',
          {'bookmark': row.value},
        );
        if (result?['granted'] == true) granted++;
        final refreshed = result?['bookmark'];
        if (refreshed is String && refreshed.isNotEmpty) {
          await _store(row.key, refreshed);
        }
      } on PlatformException catch (error) {
        debugPrint('[FolderAccess] bookmark not reopened: ${error.code}');
      }
    }
    debugPrint(
      '[FolderAccess] reopened $granted of ${rows.length} folders '
      'in ${stopwatch.elapsedMilliseconds} ms',
    );
    return granted;
  }

  Future<void> _store(String key, String bookmark) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: key, value: bookmark),
        );
  }
}

final folderAccessServiceProvider = Provider<FolderAccessService>(
  (ref) => FolderAccessService(ref.watch(appDatabaseProvider)),
);

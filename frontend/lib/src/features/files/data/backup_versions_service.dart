import 'dart:convert';

import '../domain/location_models.dart';
import 'engine_call.dart';

/// Backup versions: the token a backup uses in its `snap:` IDs, the Find all
/// versions scan, and its progress.
class BackupVersionsService {
  const BackupVersionsService(this._invoke);

  final LocationsInvoker _invoke;

  /// The token in `snap:<token>/...` for the backup with [backupId].
  Future<String> backupToken(String backupId) async {
    final data = await callEngine(
      _invoke,
      'backupToken',
      jsonEncode({'backup': backupId}),
    );
    return data['token'] as String? ?? '';
  }

  /// The live file on this device that the backup item [id] came from, or null
  /// when the item is not on this device any more.
  Future<LiveItem?> liveItem(String id) async {
    final data = await callEngine(_invoke, 'liveItem', jsonEncode({'id': id}));
    if (data['exists'] != true) return null;
    final live = LiveItem.fromJson(data);
    return live.id.isEmpty ? null : live;
  }

  /// Every version of the item [id] (a `snap:` item), newest first, and how
  /// many versions of the backup could not be read. [requestId] names the scan
  /// for [cancel].
  Future<FoundVersions> versions({
    required String id,
    required String requestId,
  }) async {
    final data = await callEngine(
      _invoke,
      'versions',
      jsonEncode({'id': id, 'request_id': requestId}),
    );
    return (
      versions: [
        for (final version in data['versions'] as List? ?? const [])
          BackupVersion.fromJson(Map<String, dynamic>.from(version as Map)),
      ],
      unreadable: (data['unreadable_count'] as num?)?.toInt() ?? 0,
    );
  }

  /// Stops the scan [requestId]. An unknown ID does nothing.
  Future<void> cancel(String requestId) async {
    await callEngine(_invoke, 'versionsCancel', requestId);
  }

  /// How far the running scan has got.
  Future<VersionsProgress> progress() async {
    final data = await callEngine(_invoke, 'versionsProgress', '');
    return VersionsProgress.fromJson(data);
  }
}

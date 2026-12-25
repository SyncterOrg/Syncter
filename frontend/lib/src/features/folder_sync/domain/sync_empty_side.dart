import 'dart:convert';

/// One file a stopped sync would delete or copy again, with the size the
/// engine recorded for it (contract section 9).
class SyncReviewFile {
  const SyncReviewFile({required this.path, this.size = 0});

  final String path;
  final int size;

  factory SyncReviewFile.fromJson(Map<String, dynamic> json) {
    final rawSize = json['size'];
    return SyncReviewFile(
      path: (json['path'] ?? '').toString(),
      size: rawSize is num ? rawSize.toInt() : 0,
    );
  }
}

/// The review a run reports when it stopped before changing anything: one side
/// is empty, or it changed too much ([reason]).
///
/// [count] is exact over the whole list while [files] holds at most the first
/// 200 paths, so the UI must take every number from [count] and [bytes].
class SyncEmptySideReview {
  const SyncEmptySideReview({
    required this.id,
    required this.kind,
    required this.side,
    required this.name,
    required this.files,
    required this.count,
    this.bytes = 0,
    this.reason = '',
  });

  /// The confirm id the run needs to pass the empty-side guard once.
  final String id;

  /// `"delete"` when the run would delete files on the other side,
  /// `"copy"` for a mirror/move with an empty destination.
  final String kind;

  /// Empty for an empty side, `"many_deleted"` when a large share of the
  /// side's files is gone, `"all_changed"` when every file of it changed.
  final String reason;

  /// The side that stopped the run: `"source"` or `"destination"`.
  final String side;

  /// That side's folder base name, e.g. "Edits" or "Backup".
  final String name;

  /// The first paths of the list, sorted, relative to the side that has them.
  final List<SyncReviewFile> files;

  final int count;
  final int bytes;

  /// True for the delete case; false for "copy again".
  bool get deletes => kind != 'copy';

  factory SyncEmptySideReview.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'];
    final rawCount = json['count'];
    final rawBytes = json['bytes'];
    return SyncEmptySideReview(
      id: (json['id'] ?? '').toString(),
      kind: (json['kind'] ?? 'delete').toString(),
      side: (json['side'] ?? 'source').toString(),
      name: (json['name'] ?? '').toString(),
      files: rawFiles is List
          ? rawFiles
                .whereType<Map<Object?, Object?>>()
                .map(
                  (item) => SyncReviewFile.fromJson(
                    item.map((key, value) => MapEntry(key.toString(), value)),
                  ),
                )
                .toList(growable: false)
          : const [],
      count: rawCount is num ? rawCount.toInt() : 0,
      bytes: rawBytes is num ? rawBytes.toInt() : 0,
      reason: (json['reason'] ?? '').toString(),
    );
  }

  /// The review of a poll result or a stored run, null when the run stopped
  /// for any other reason or succeeded.
  static SyncEmptySideReview? tryParse(Object? raw) {
    if (raw is! Map) return null;
    return SyncEmptySideReview.fromJson(
      raw.map((key, value) => MapEntry(key.toString(), value)),
    );
  }
}

/// The wait before re-check k of the empty-side tries.
class SyncEmptySideWaiting {
  const SyncEmptySideWaiting({
    required this.side,
    required this.name,
    required this.tryIndex,
    required this.tries,
  });

  final String side;
  final String name;

  /// The re-check that is pending, 1..3.
  final int tryIndex;
  final int tries;

  /// "Waiting for “Backup” · try 2 of 3".
  String get statusLine => 'Waiting for “$name” · try $tryIndex of $tries';

  static const detailLine = '3 tries · 1 minute apart';

  factory SyncEmptySideWaiting.fromJson(Map<String, dynamic> json) {
    final rawTry = json['try'];
    final rawTries = json['tries'];
    return SyncEmptySideWaiting(
      side: (json['side'] ?? 'source').toString(),
      name: (json['name'] ?? '').toString(),
      tryIndex: rawTry is num ? rawTry.toInt() : 1,
      tries: rawTries is num ? rawTries.toInt() : 3,
    );
  }

  static SyncEmptySideWaiting? tryParse(Object? raw) {
    if (raw is! Map) return null;
    return SyncEmptySideWaiting.fromJson(
      raw.map((key, value) => MapEntry(key.toString(), value)),
    );
  }
}

/// The `review` block of a stored run's `stats_json`, or null.
SyncEmptySideReview? syncEmptySideReview(String statsJson) {
  final block = _statsBlock(statsJson, 'review');
  return block == null ? null : SyncEmptySideReview.tryParse(block);
}

/// The `waiting` block of a stored run's `stats_json`, or null.
SyncEmptySideWaiting? syncEmptySideWaiting(String statsJson) {
  final block = _statsBlock(statsJson, 'waiting');
  return block == null ? null : SyncEmptySideWaiting.tryParse(block);
}

Object? _statsBlock(String statsJson, String key) {
  if (statsJson.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(statsJson);
    if (decoded is! Map) return null;
    return decoded[key];
  } on Object {
    return null;
  }
}

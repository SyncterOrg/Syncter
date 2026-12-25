import 'package:flutter/foundation.dart';

/// A restore that ran to its end but could not write every file.
@immutable
class IncompleteRestore {
  const IncompleteRestore({required this.failedCount, required this.files});

  /// Reads the engine's answer to a restore. Null when nothing is missing.
  static IncompleteRestore? from(Map<String, dynamic> result) {
    final files = [
      for (final entry in result['failed_files'] as List? ?? const [])
        if (entry is Map)
          (
            path: (entry['path'] ?? '').toString(),
            reason: (entry['reason'] ?? '').toString(),
          ),
    ];
    final count = (result['failed_count'] as num?)?.toInt() ?? files.length;
    if (count <= 0) return null;
    return IncompleteRestore(failedCount: count, files: files);
  }

  final int failedCount;

  /// The first of the missing files; the engine sends at most 200.
  final List<({String path, String reason})> files;

  /// Why a file is missing, for the reasons that the person can act on. The
  /// texts are those of the engine.
  static String? explain(String reason) => switch (reason) {
    'not in this version' => 'Not in this version',
    'Windows does not allow a colon in a name' =>
      'Windows does not allow “:” in a name',
    _ => null,
  };

  String get title =>
      '$failedCount ${failedCount == 1 ? 'file' : 'files'} could not be '
      'restored';

  /// The names that fit in one line, "a.txt, b.txt and 3 more".
  String get names {
    final shown = [for (final file in files.take(3)) file.path.split('/').last]
        .where((name) => name.isNotEmpty)
        .toList();
    final more = failedCount - shown.length;
    if (shown.isEmpty) return '';
    return more > 0 ? '${shown.join(', ')} and $more more' : shown.join(', ');
  }
}

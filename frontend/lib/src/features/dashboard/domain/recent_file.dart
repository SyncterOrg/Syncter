import 'package:flutter/foundation.dart';

/// One recent file from the selected backup's latest version.
@immutable
class RecentFile {
  const RecentFile({
    required this.name,
    required this.path,
    required this.snapshotId,
    required this.sizeBytes,
    this.modifiedAt,
    this.snapshotTime,
  });

  final String name;
  final String path;
  final String snapshotId;
  final int sizeBytes;
  final DateTime? modifiedAt;
  final DateTime? snapshotTime;
}

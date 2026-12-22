/// The file a conflict copy belongs to: "a.txt" for
/// "a.txt..syncter-conflict1". The engine joins the copy's name with a dot.
String syncConflictOriginal(String path, String suffix) {
  final index = path.lastIndexOf('.$suffix');
  return index <= 0 ? path : path.substring(0, index);
}

/// A file conflict encountered during a working-folder sync run.
class SyncConflict {
  const SyncConflict({
    required this.id,
    required this.pairId,
    required this.runId,
    required this.path,
    this.localMetaJson = '{}',
    this.remoteMetaJson = '{}',
    this.resolution = 'unresolved',
    this.resolvedAt,
  });

  final String id;
  final String pairId;
  final String runId;
  final String path;
  final String localMetaJson;
  final String remoteMetaJson;
  final String resolution;
  final DateTime? resolvedAt;

  SyncConflict copyWith({
    String? id,
    String? pairId,
    String? runId,
    String? path,
    String? localMetaJson,
    String? remoteMetaJson,
    String? resolution,
    DateTime? resolvedAt,
  }) {
    return SyncConflict(
      id: id ?? this.id,
      pairId: pairId ?? this.pairId,
      runId: runId ?? this.runId,
      path: path ?? this.path,
      localMetaJson: localMetaJson ?? this.localMetaJson,
      remoteMetaJson: remoteMetaJson ?? this.remoteMetaJson,
      resolution: resolution ?? this.resolution,
      resolvedAt: resolvedAt ?? this.resolvedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'pairId': pairId,
    'runId': runId,
    'path': path,
    'localMetaJson': localMetaJson,
    'remoteMetaJson': remoteMetaJson,
    'resolution': resolution,
    'resolvedAt': resolvedAt?.toIso8601String(),
  };

  factory SyncConflict.fromJson(Map<String, dynamic> json) {
    return SyncConflict(
      id: _string(json['id']),
      pairId: _string(json['pairId']),
      runId: _string(json['runId']),
      path: _string(json['path']),
      localMetaJson: _string(json['localMetaJson'], '{}'),
      remoteMetaJson: _string(json['remoteMetaJson'], '{}'),
      resolution: _string(json['resolution'], 'unresolved'),
      resolvedAt: _dateTime(json['resolvedAt']),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SyncConflict &&
            other.id == id &&
            other.pairId == pairId &&
            other.runId == runId &&
            other.path == path &&
            other.localMetaJson == localMetaJson &&
            other.remoteMetaJson == remoteMetaJson &&
            other.resolution == resolution &&
            other.resolvedAt == resolvedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    pairId,
    runId,
    path,
    localMetaJson,
    remoteMetaJson,
    resolution,
    resolvedAt,
  );

  @override
  String toString() => 'SyncConflict(id: $id, path: $path)';
}

String _string(Object? value, [String fallback = '']) {
  if (value is String) return value;
  if (value == null) return fallback;
  return value.toString();
}

DateTime? _dateTime(Object? value) {
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  final text = value?.toString();
  if (text == null || text.isEmpty) return null;
  return DateTime.tryParse(text);
}

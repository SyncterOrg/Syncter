/// One side of a working-folder sync pair.
class SyncEndpoint {
  const SyncEndpoint({
    this.kind = 'local',
    this.connectionId,
    this.remoteName,
    this.path = '',
    this.localPath,
  });

  /// Either `local` or `remote`. Unknown values are normalized to `local`.
  final String kind;
  final String? connectionId;
  final String? remoteName;
  final String path;
  final String? localPath;

  SyncEndpoint copyWith({
    String? kind,
    String? connectionId,
    String? remoteName,
    String? path,
    String? localPath,
  }) {
    return SyncEndpoint(
      kind: kind ?? this.kind,
      connectionId: connectionId ?? this.connectionId,
      remoteName: remoteName ?? this.remoteName,
      path: path ?? this.path,
      localPath: localPath ?? this.localPath,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'connectionId': connectionId,
    'remoteName': remoteName,
    'path': path,
    'localPath': localPath,
  };

  factory SyncEndpoint.fromJson(Map<String, dynamic> json) {
    final rawKind = _asString(json['kind']);
    return SyncEndpoint(
      kind: rawKind == 'remote' ? 'remote' : 'local',
      connectionId: _asNullableString(json['connectionId']),
      remoteName: _asNullableString(json['remoteName']),
      path: _asString(json['path']) ?? '',
      localPath: _asNullableString(json['localPath']),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SyncEndpoint &&
            other.kind == kind &&
            other.connectionId == connectionId &&
            other.remoteName == remoteName &&
            other.path == path &&
            other.localPath == localPath;
  }

  @override
  int get hashCode =>
      Object.hash(kind, connectionId, remoteName, path, localPath);

  @override
  String toString() => 'SyncEndpoint(kind: $kind, path: $path)';
}

String? _asString(Object? value) => value is String ? value : null;

String? _asNullableString(Object? value) {
  final text = _asString(value);
  return text == null || text.isEmpty ? null : text;
}

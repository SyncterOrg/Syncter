/// One side of a working-folder sync pair.
class SyncEndpoint {
  const SyncEndpoint({
    this.kind = 'local',
    this.connectionId,
    this.remoteName,
    this.path = '',
    this.localPath,
    this.setUpOn,
    this.setUpPath,
  });

  /// Either `local` or `remote`. Unknown values are normalized to `local`.
  final String kind;
  final String? connectionId;
  final String? remoteName;
  final String path;
  final String? localPath;

  /// The device this side was set up on, while it is not set up on this one;
  /// empty when that device has no name. Null once this device uses it.
  final String? setUpOn;

  /// The folder on that device, only to show it. It is never synced here.
  final String? setUpPath;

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
      setUpOn: setUpOn,
      setUpPath: setUpPath,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'connectionId': connectionId,
    'remoteName': remoteName,
    'path': path,
    'localPath': localPath,
    if (setUpOn != null) 'setUpOn': setUpOn,
    if (setUpPath != null) 'setUpPath': setUpPath,
  };

  factory SyncEndpoint.fromJson(Map<String, dynamic> json) {
    final rawKind = _asString(json['kind']);
    return SyncEndpoint(
      kind: rawKind == 'remote' ? 'remote' : 'local',
      connectionId: _asNullableString(json['connectionId']),
      remoteName: _asNullableString(json['remoteName']),
      path: _asString(json['path']) ?? '',
      localPath: _asNullableString(json['localPath']),
      setUpOn: _asString(json['setUpOn']),
      setUpPath: _asNullableString(json['setUpPath']),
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
            other.localPath == localPath &&
            other.setUpOn == setUpOn &&
            other.setUpPath == setUpPath;
  }

  @override
  int get hashCode => Object.hash(
    kind,
    connectionId,
    remoteName,
    path,
    localPath,
    setUpOn,
    setUpPath,
  );

  @override
  String toString() => 'SyncEndpoint(kind: $kind, path: $path)';
}

String? _asString(Object? value) => value is String ? value : null;

String? _asNullableString(Object? value) {
  final text = _asString(value);
  return text == null || text.isEmpty ? null : text;
}

/// How files are transferred for a working-folder sync pair.
enum SyncMode {
  copy('copy'),
  mirror('mirror'),
  move('move'),
  twoWay('twoWay');

  const SyncMode(this.wireValue);

  /// Stable value persisted in the database and JSON payloads.
  final String wireValue;

  /// Parses a persisted value, falling back to [SyncMode.copy] for unknown or
  /// malformed input.
  static SyncMode fromWire(Object? value) {
    final normalized = value?.toString().trim();
    for (final mode in values) {
      if (mode.wireValue == normalized) return mode;
    }
    return SyncMode.copy;
  }
}

/// Lifecycle state of a working-folder sync pair.
enum SyncPairStatus {
  idle('idle'),
  scanning('scanning'),
  syncing('syncing'),
  verifying('verifying'),
  paused('paused'),
  offline('offline'),
  conflict('conflict'),
  needsResync('needsResync'),
  error('error'),
  disabled('disabled');

  const SyncPairStatus(this.wireValue);

  /// Stable value persisted in the database and JSON payloads.
  final String wireValue;

  /// Parses a persisted value, falling back to [SyncPairStatus.idle] for
  /// unknown or malformed input.
  static SyncPairStatus fromWire(Object? value) {
    final normalized = value?.toString().trim();
    for (final status in values) {
      if (status.wireValue == normalized) return status;
    }
    return SyncPairStatus.idle;
  }
}

/// Lifecycle state of a single working-folder sync run.
enum SyncRunStatus {
  queued('queued'),
  running('running'),
  success('success'),
  failed('failed'),
  cancelled('cancelled'),
  interrupted('interrupted');

  const SyncRunStatus(this.wireValue);

  /// Stable value persisted in the database and JSON payloads.
  final String wireValue;

  /// Parses a persisted value, falling back to [SyncRunStatus.queued] for
  /// unknown or malformed input.
  static SyncRunStatus fromWire(Object? value) {
    final normalized = value?.toString().trim();
    for (final status in values) {
      if (status.wireValue == normalized) return status;
    }
    return SyncRunStatus.queued;
  }
}

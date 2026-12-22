import 'sync_enums.dart';

/// A single execution record for a working-folder sync pair.
class SyncRun {
  const SyncRun({
    required this.id,
    required this.pairId,
    this.triggerType = 'manual',
    this.mode = SyncMode.copy,
    this.dryRun = false,
    this.status = SyncRunStatus.queued,
    required this.startedAt,
    this.finishedAt,
    this.heartbeatAt,
    this.statsJson = '{}',
    this.errorMessage,
  });

  /// A running run writes a heartbeat with every poll. Without one for this
  /// long, the app, the daemon or the device that ran it stopped.
  static const heartbeatLimit = Duration(seconds: 30);

  final String id;
  final String pairId;
  final String triggerType;
  final SyncMode mode;
  final bool dryRun;
  final SyncRunStatus status;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final DateTime? heartbeatAt;
  final String statsJson;
  final String? errorMessage;

  /// True while some process really runs it. The distance counts in both
  /// directions: a clock that was turned back must not keep a dead run alive
  /// until it has caught up.
  bool get isLive =>
      status == SyncRunStatus.running &&
      DateTime.now().difference(heartbeatAt ?? startedAt).abs() <=
          heartbeatLimit;

  SyncRun copyWith({
    String? id,
    String? pairId,
    String? triggerType,
    SyncMode? mode,
    bool? dryRun,
    SyncRunStatus? status,
    DateTime? startedAt,
    DateTime? finishedAt,
    DateTime? heartbeatAt,
    String? statsJson,
    String? errorMessage,
  }) {
    return SyncRun(
      id: id ?? this.id,
      pairId: pairId ?? this.pairId,
      triggerType: triggerType ?? this.triggerType,
      mode: mode ?? this.mode,
      dryRun: dryRun ?? this.dryRun,
      status: status ?? this.status,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      heartbeatAt: heartbeatAt ?? this.heartbeatAt,
      statsJson: statsJson ?? this.statsJson,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'pairId': pairId,
    'triggerType': triggerType,
    'mode': mode.wireValue,
    'dryRun': dryRun,
    'status': status.wireValue,
    'startedAt': startedAt.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'heartbeatAt': heartbeatAt?.toIso8601String(),
    'statsJson': statsJson,
    'errorMessage': errorMessage,
  };

  factory SyncRun.fromJson(Map<String, dynamic> json) {
    return SyncRun(
      id: _string(json['id']),
      pairId: _string(json['pairId']),
      triggerType: _string(json['triggerType'], 'manual'),
      mode: SyncMode.fromWire(json['mode']),
      dryRun: _bool(json['dryRun'], false),
      status: SyncRunStatus.fromWire(json['status']),
      startedAt:
          _dateTime(json['startedAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      finishedAt: _dateTime(json['finishedAt']),
      heartbeatAt: _dateTime(json['heartbeatAt']),
      statsJson: _string(json['statsJson'], '{}'),
      errorMessage: _nullableString(json['errorMessage']),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SyncRun &&
            other.id == id &&
            other.pairId == pairId &&
            other.triggerType == triggerType &&
            other.mode == mode &&
            other.dryRun == dryRun &&
            other.status == status &&
            other.startedAt == startedAt &&
            other.finishedAt == finishedAt &&
            other.heartbeatAt == heartbeatAt &&
            other.statsJson == statsJson &&
            other.errorMessage == errorMessage;
  }

  @override
  int get hashCode => Object.hash(
    id,
    pairId,
    triggerType,
    mode,
    dryRun,
    status,
    startedAt,
    finishedAt,
    heartbeatAt,
    statsJson,
    errorMessage,
  );

  @override
  String toString() => 'SyncRun(id: $id, status: ${status.name})';
}

String _string(Object? value, [String fallback = '']) {
  if (value is String) return value;
  if (value == null) return fallback;
  return value.toString();
}

String? _nullableString(Object? value) => value?.toString();

bool _bool(Object? value, bool fallback) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  return fallback;
}

DateTime? _dateTime(Object? value) {
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  final text = value?.toString();
  if (text == null || text.isEmpty) return null;
  return DateTime.tryParse(text);
}

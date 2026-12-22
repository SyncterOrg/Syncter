import 'dart:convert';

import '../../../core/ignore/exclude_rules.dart';
import 'sync_endpoint.dart';
import 'sync_enums.dart';

/// A persisted working-folder sync pair.
class SyncPair {
  const SyncPair({
    required this.id,
    required this.repositoryId,
    required this.name,
    this.sources = const [],
    this.destinations = const [],
    this.mode = SyncMode.copy,
    this.enabled = true,
    this.includeSourceFolder = true,
    this.destinationPrefix = '',
    this.filters = const [],
    this.excludeRules = const ExcludeRules.empty(),
    this.scheduleType = 'onChange',
    this.intervalMinutes = 30,
    this.debounceSeconds = 5,
    this.conflictPolicy = 'ask',
    this.conflictSuffix = '.syncter-conflict',
    this.maxDeleteCount = 100,
    this.maxDeletePercent = 10,
    this.trashEnabled = true,
    this.trashPath = '_syncter-trash',
    this.trashRetentionDays = 30,
    this.encryptionMode = 'required',
    this.cryptKeyId,
    this.networkConstraint = 'any',
    this.batteryAware = true,
    this.chargingOnly = false,
    this.status = SyncPairStatus.idle,
    this.needsResync = false,
    this.lastRunId,
    required this.createdAt,
    required this.updatedAt,
  });

  static const Object _unset = Object();

  final String id;
  final String repositoryId;
  final String name;
  final List<SyncEndpoint> sources;
  final List<SyncEndpoint> destinations;
  final SyncMode mode;
  final bool enabled;
  final bool includeSourceFolder;
  final String destinationPrefix;
  final List<String> filters;
  final ExcludeRules excludeRules;
  final String scheduleType;
  final int intervalMinutes;
  final int debounceSeconds;
  final String conflictPolicy;
  final String conflictSuffix;
  final int maxDeleteCount;
  final double maxDeletePercent;
  final bool trashEnabled;
  final String trashPath;
  final int trashRetentionDays;
  final String encryptionMode;
  final String? cryptKeyId;
  final String networkConstraint;
  final bool batteryAware;
  final bool chargingOnly;
  final SyncPairStatus status;
  final bool needsResync;
  final String? lastRunId;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// The device this pair was set up on, while it is not set up on this one;
  /// empty when that device has no name. Null when this device can run it.
  String? get setUpOn {
    for (final endpoint in [...sources, ...destinations]) {
      if (endpoint.setUpOn != null) return endpoint.setUpOn;
    }
    return null;
  }

  /// True when the next two-way run has to ask which side wins, because
  /// [before] was no two-way pair or had other folders.
  bool startsOver(SyncPair before) =>
      mode == SyncMode.twoWay &&
      (before.mode != SyncMode.twoWay ||
          !_listEquals(before.sources, sources) ||
          !_listEquals(before.destinations, destinations));

  SyncPair copyWith({
    String? id,
    String? repositoryId,
    String? name,
    List<SyncEndpoint>? sources,
    List<SyncEndpoint>? destinations,
    SyncMode? mode,
    bool? enabled,
    bool? includeSourceFolder,
    String? destinationPrefix,
    List<String>? filters,
    ExcludeRules? excludeRules,
    String? scheduleType,
    int? intervalMinutes,
    int? debounceSeconds,
    String? conflictPolicy,
    String? conflictSuffix,
    int? maxDeleteCount,
    double? maxDeletePercent,
    bool? trashEnabled,
    String? trashPath,
    int? trashRetentionDays,
    String? encryptionMode,
    Object? cryptKeyId = _unset,
    String? networkConstraint,
    bool? batteryAware,
    bool? chargingOnly,
    SyncPairStatus? status,
    bool? needsResync,
    Object? lastRunId = _unset,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SyncPair(
      id: id ?? this.id,
      repositoryId: repositoryId ?? this.repositoryId,
      name: name ?? this.name,
      sources: sources ?? this.sources,
      destinations: destinations ?? this.destinations,
      mode: mode ?? this.mode,
      enabled: enabled ?? this.enabled,
      includeSourceFolder: includeSourceFolder ?? this.includeSourceFolder,
      destinationPrefix: destinationPrefix ?? this.destinationPrefix,
      filters: filters ?? this.filters,
      excludeRules: excludeRules ?? this.excludeRules,
      scheduleType: scheduleType ?? this.scheduleType,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
      debounceSeconds: debounceSeconds ?? this.debounceSeconds,
      conflictPolicy: conflictPolicy ?? this.conflictPolicy,
      conflictSuffix: conflictSuffix ?? this.conflictSuffix,
      maxDeleteCount: maxDeleteCount ?? this.maxDeleteCount,
      maxDeletePercent: maxDeletePercent ?? this.maxDeletePercent,
      trashEnabled: trashEnabled ?? this.trashEnabled,
      trashPath: trashPath ?? this.trashPath,
      trashRetentionDays: trashRetentionDays ?? this.trashRetentionDays,
      encryptionMode: encryptionMode ?? this.encryptionMode,
      cryptKeyId: identical(cryptKeyId, _unset)
          ? this.cryptKeyId
          : cryptKeyId as String?,
      networkConstraint: networkConstraint ?? this.networkConstraint,
      batteryAware: batteryAware ?? this.batteryAware,
      chargingOnly: chargingOnly ?? this.chargingOnly,
      status: status ?? this.status,
      needsResync: needsResync ?? this.needsResync,
      lastRunId: identical(lastRunId, _unset)
          ? this.lastRunId
          : lastRunId as String?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'repositoryId': repositoryId,
    'name': name,
    'sources': sources.map((endpoint) => endpoint.toJson()).toList(),
    'destinations': destinations.map((endpoint) => endpoint.toJson()).toList(),
    'mode': mode.wireValue,
    'enabled': enabled,
    'includeSourceFolder': includeSourceFolder,
    'destinationPrefix': destinationPrefix,
    'filters': filters,
    'excludeRules': excludeRules.toJson(),
    'scheduleType': scheduleType,
    'intervalMinutes': intervalMinutes,
    'debounceSeconds': debounceSeconds,
    'conflictPolicy': conflictPolicy,
    'conflictSuffix': conflictSuffix,
    'maxDeleteCount': maxDeleteCount,
    'maxDeletePercent': maxDeletePercent,
    'trashEnabled': trashEnabled,
    'trashPath': trashPath,
    'trashRetentionDays': trashRetentionDays,
    'encryptionMode': encryptionMode,
    'cryptKeyId': cryptKeyId,
    'networkConstraint': networkConstraint,
    'batteryAware': batteryAware,
    'chargingOnly': chargingOnly,
    'status': status.wireValue,
    'needsResync': needsResync,
    'lastRunId': lastRunId,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory SyncPair.fromJson(Map<String, dynamic> json) {
    return SyncPair(
      id: _string(json['id']),
      repositoryId: _string(json['repositoryId']),
      name: _string(json['name']),
      sources: _endpoints(json['sources']),
      destinations: _endpoints(json['destinations']),
      mode: SyncMode.fromWire(json['mode']),
      enabled: _bool(json['enabled'], true),
      includeSourceFolder: _bool(json['includeSourceFolder'], true),
      destinationPrefix: _string(json['destinationPrefix']),
      filters: _strings(json['filters']),
      // Accept both the camelCase sync-pair JSON and the snake_case engine
      // shape, so a pair copied from another device or a request round trip
      // keeps its rules.
      excludeRules: ExcludeRules.fromJson(
        json['excludeRules'] ?? json['exclude_rules'],
      ),
      scheduleType: _string(json['scheduleType'], 'manual'),
      intervalMinutes: _int(json['intervalMinutes'], 30),
      debounceSeconds: _int(json['debounceSeconds'], 5),
      conflictPolicy: _string(json['conflictPolicy'], 'ask'),
      conflictSuffix: _string(json['conflictSuffix'], '.syncter-conflict'),
      maxDeleteCount: _int(json['maxDeleteCount'], 100),
      maxDeletePercent: _double(json['maxDeletePercent'], 10),
      trashEnabled: _bool(json['trashEnabled'], true),
      trashPath: _string(json['trashPath'], '_syncter-trash'),
      trashRetentionDays: _int(json['trashRetentionDays'], 30),
      encryptionMode: _string(json['encryptionMode'], 'required'),
      cryptKeyId: _nullableString(json['cryptKeyId']),
      networkConstraint: _string(json['networkConstraint'], 'any'),
      batteryAware: _bool(json['batteryAware'], true),
      chargingOnly: _bool(json['chargingOnly'], false),
      status: SyncPairStatus.fromWire(json['status']),
      needsResync: _bool(json['needsResync'], false),
      lastRunId: _nullableString(json['lastRunId']),
      createdAt:
          _dateTime(json['createdAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt:
          _dateTime(json['updatedAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SyncPair &&
            other.id == id &&
            other.repositoryId == repositoryId &&
            other.name == name &&
            _listEquals(other.sources, sources) &&
            _listEquals(other.destinations, destinations) &&
            other.mode == mode &&
            other.enabled == enabled &&
            other.includeSourceFolder == includeSourceFolder &&
            other.destinationPrefix == destinationPrefix &&
            _listEquals(other.filters, filters) &&
            other.excludeRules == excludeRules &&
            other.scheduleType == scheduleType &&
            other.intervalMinutes == intervalMinutes &&
            other.debounceSeconds == debounceSeconds &&
            other.conflictPolicy == conflictPolicy &&
            other.conflictSuffix == conflictSuffix &&
            other.maxDeleteCount == maxDeleteCount &&
            other.maxDeletePercent == maxDeletePercent &&
            other.trashEnabled == trashEnabled &&
            other.trashPath == trashPath &&
            other.trashRetentionDays == trashRetentionDays &&
            other.encryptionMode == encryptionMode &&
            other.cryptKeyId == cryptKeyId &&
            other.networkConstraint == networkConstraint &&
            other.batteryAware == batteryAware &&
            other.chargingOnly == chargingOnly &&
            other.status == status &&
            other.needsResync == needsResync &&
            other.lastRunId == lastRunId &&
            other.createdAt == createdAt &&
            other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    repositoryId,
    name,
    Object.hashAll(sources),
    Object.hashAll(destinations),
    mode,
    enabled,
    includeSourceFolder,
    destinationPrefix,
    Object.hashAll(filters),
    excludeRules,
    scheduleType,
    intervalMinutes,
    debounceSeconds,
    conflictPolicy,
    conflictSuffix,
    maxDeleteCount,
    maxDeletePercent,
    trashEnabled,
    trashPath,
    trashRetentionDays,
    encryptionMode,
    cryptKeyId,
    networkConstraint,
    batteryAware,
    chargingOnly,
    status,
    needsResync,
    lastRunId,
    createdAt,
    updatedAt,
  ]);

  @override
  String toString() => 'SyncPair(id: $id, name: $name, mode: ${mode.name})';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _string(Object? value, [String fallback = '']) {
  if (value is String) return value;
  if (value == null) return fallback;
  return value.toString();
}

String? _nullableString(Object? value) {
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}

int _int(Object? value, int fallback) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

double _double(Object? value, double fallback) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? fallback;
}

bool _bool(Object? value, bool fallback) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  switch (value?.toString().toLowerCase()) {
    case 'true':
      return true;
    case 'false':
      return false;
  }
  return fallback;
}

DateTime? _dateTime(Object? value) {
  if (value is DateTime) return value;
  if (value is int) {
    return DateTime.fromMillisecondsSinceEpoch(value);
  }
  final text = value?.toString();
  if (text == null || text.isEmpty) return null;
  return DateTime.tryParse(text);
}

List<String> _strings(Object? value) {
  final decoded = value is String ? _tryJson(value) : value;
  if (decoded is! List) return const [];
  return decoded.map((entry) => entry.toString()).toList(growable: false);
}

List<SyncEndpoint> _endpoints(Object? value) {
  final decoded = value is String ? _tryJson(value) : value;
  if (decoded is! List) return const [];
  final endpoints = <SyncEndpoint>[];
  for (final entry in decoded) {
    if (entry is Map) {
      try {
        endpoints.add(SyncEndpoint.fromJson(Map<String, dynamic>.from(entry)));
      } on Object {
        // Ignore malformed endpoints and keep the rest of the pair usable.
      }
    }
  }
  return endpoints;
}

Object? _tryJson(String value) {
  try {
    return jsonDecode(value);
  } on FormatException {
    return null;
  }
}

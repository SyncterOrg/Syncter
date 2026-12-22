// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'snapshot_summary.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_SnapshotSummary _$SnapshotSummaryFromJson(Map<String, dynamic> json) =>
    _SnapshotSummary(
      id: json['id'] as String,
      time: DateTime.parse(json['time'] as String),
      paths:
          (json['paths'] as List<dynamic>?)?.map((e) => e as String).toList() ??
          const [],
      hostname: json['hostname'] as String? ?? '',
      username: json['username'] as String? ?? '',
      tags:
          (json['tags'] as List<dynamic>?)?.map((e) => e as String).toList() ??
          const [],
      fileCount: (json['files'] as num?)?.toInt(),
      totalBytes: (json['size'] as num?)?.toInt(),
    );

Map<String, dynamic> _$SnapshotSummaryToJson(_SnapshotSummary instance) =>
    <String, dynamic>{
      'id': instance.id,
      'time': instance.time.toIso8601String(),
      'paths': instance.paths,
      'hostname': instance.hostname,
      'username': instance.username,
      'tags': instance.tags,
      'files': instance.fileCount,
      'size': instance.totalBytes,
    };

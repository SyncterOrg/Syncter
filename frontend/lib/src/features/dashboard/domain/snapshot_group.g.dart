// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'snapshot_group.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_SnapshotGroup _$SnapshotGroupFromJson(Map<String, dynamic> json) =>
    _SnapshotGroup(
      groupKey: json['groupKey'] as String,
      hostname: json['hostname'] as String,
      paths:
          (json['paths'] as List<dynamic>?)?.map((e) => e as String).toList() ??
          const [],
      versions:
          (json['versions'] as List<dynamic>?)
              ?.map((e) => SnapshotSummary.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );

Map<String, dynamic> _$SnapshotGroupToJson(_SnapshotGroup instance) =>
    <String, dynamic>{
      'groupKey': instance.groupKey,
      'hostname': instance.hostname,
      'paths': instance.paths,
      'versions': instance.versions,
    };

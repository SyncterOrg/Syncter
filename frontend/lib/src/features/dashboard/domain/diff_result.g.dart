// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'diff_result.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_DiffChange _$DiffChangeFromJson(Map<String, dynamic> json) => _DiffChange(
  path: json['path'] as String,
  modifier: json['modifier'] as String,
);

Map<String, dynamic> _$DiffChangeToJson(_DiffChange instance) =>
    <String, dynamic>{'path': instance.path, 'modifier': instance.modifier};

_DiffStat _$DiffStatFromJson(Map<String, dynamic> json) => _DiffStat(
  files: (json['files'] as num?)?.toInt() ?? 0,
  dirs: (json['dirs'] as num?)?.toInt() ?? 0,
  others: (json['others'] as num?)?.toInt() ?? 0,
  dataBlobs: (json['dataBlobs'] as num?)?.toInt() ?? 0,
  treeBlobs: (json['treeBlobs'] as num?)?.toInt() ?? 0,
  bytes: (json['bytes'] as num?)?.toInt() ?? 0,
);

Map<String, dynamic> _$DiffStatToJson(_DiffStat instance) => <String, dynamic>{
  'files': instance.files,
  'dirs': instance.dirs,
  'others': instance.others,
  'dataBlobs': instance.dataBlobs,
  'treeBlobs': instance.treeBlobs,
  'bytes': instance.bytes,
};

_DiffStats _$DiffStatsFromJson(Map<String, dynamic> json) => _DiffStats(
  changedFiles: (json['changedFiles'] as num?)?.toInt() ?? 0,
  added: DiffStat.fromJson(json['added'] as Map<String, dynamic>),
  removed: DiffStat.fromJson(json['removed'] as Map<String, dynamic>),
);

Map<String, dynamic> _$DiffStatsToJson(_DiffStats instance) =>
    <String, dynamic>{
      'changedFiles': instance.changedFiles,
      'added': instance.added,
      'removed': instance.removed,
    };

_DiffResult _$DiffResultFromJson(Map<String, dynamic> json) => _DiffResult(
  changes:
      (json['changes'] as List<dynamic>?)
          ?.map((e) => DiffChange.fromJson(e as Map<String, dynamic>))
          .toList() ??
      const [],
  stats: DiffStats.fromJson(json['stats'] as Map<String, dynamic>),
);

Map<String, dynamic> _$DiffResultToJson(_DiffResult instance) =>
    <String, dynamic>{'changes': instance.changes, 'stats': instance.stats};

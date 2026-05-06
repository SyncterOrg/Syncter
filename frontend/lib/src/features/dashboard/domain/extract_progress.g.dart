// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'extract_progress.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_ExtractProgress _$ExtractProgressFromJson(Map<String, dynamic> json) =>
    _ExtractProgress(
      active: json['active'] as bool? ?? false,
      filesFinished: (json['filesFinished'] as num?)?.toInt() ?? 0,
      filesTotal: (json['filesTotal'] as num?)?.toInt() ?? 0,
      bytesWritten: (json['bytesWritten'] as num?)?.toInt() ?? 0,
      bytesTotal: (json['bytesTotal'] as num?)?.toInt() ?? 0,
      currentPath: json['currentPath'] as String? ?? '',
    );

Map<String, dynamic> _$ExtractProgressToJson(_ExtractProgress instance) =>
    <String, dynamic>{
      'active': instance.active,
      'filesFinished': instance.filesFinished,
      'filesTotal': instance.filesTotal,
      'bytesWritten': instance.bytesWritten,
      'bytesTotal': instance.bytesTotal,
      'currentPath': instance.currentPath,
    };

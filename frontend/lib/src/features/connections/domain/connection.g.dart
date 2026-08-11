// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connection.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_Connection _$ConnectionFromJson(Map<String, dynamic> json) => _Connection(
  id: json['id'] as String,
  provider: json['provider'] as String,
  displayName: json['displayName'] as String,
  rcloneConfig: json['rcloneConfig'] as String,
  refreshToken: json['refreshToken'] as String?,
  tokenExpiresAt: json['tokenExpiresAt'] == null
      ? null
      : DateTime.parse(json['tokenExpiresAt'] as String),
  createdAt: DateTime.parse(json['createdAt'] as String),
  updatedAt: DateTime.parse(json['updatedAt'] as String),
);

Map<String, dynamic> _$ConnectionToJson(_Connection instance) =>
    <String, dynamic>{
      'id': instance.id,
      'provider': instance.provider,
      'displayName': instance.displayName,
      'rcloneConfig': instance.rcloneConfig,
      'refreshToken': instance.refreshToken,
      'tokenExpiresAt': instance.tokenExpiresAt?.toIso8601String(),
      'createdAt': instance.createdAt.toIso8601String(),
      'updatedAt': instance.updatedAt.toIso8601String(),
    };

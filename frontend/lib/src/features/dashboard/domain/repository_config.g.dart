// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'repository_config.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_RepositoryConfig _$RepositoryConfigFromJson(Map<String, dynamic> json) =>
    _RepositoryConfig(
      id: json['id'] as String,
      name: json['name'] as String,
      path: json['path'] as String,
      password: json['password'] as String,
      rcloneConfig: json['rcloneConfig'] as String?,
      type: json['type'] as String? ?? 'local',
      remoteName: json['remoteName'] as String? ?? '',
      defaultCompression: json['defaultCompression'] as String? ?? '',
      connectionId: json['connectionId'] as String?,
    );

Map<String, dynamic> _$RepositoryConfigToJson(_RepositoryConfig instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'path': instance.path,
      'password': instance.password,
      'rcloneConfig': instance.rcloneConfig,
      'type': instance.type,
      'remoteName': instance.remoteName,
      'defaultCompression': instance.defaultCompression,
      'connectionId': instance.connectionId,
    };

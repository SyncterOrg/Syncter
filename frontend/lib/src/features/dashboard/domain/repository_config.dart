import 'package:freezed_annotation/freezed_annotation.dart';

part 'repository_config.freezed.dart';
part 'repository_config.g.dart';

@freezed
abstract class RepositoryConfig with _$RepositoryConfig {
  const factory RepositoryConfig({
    required String id,
    required String name,
    required String path, // Local path or remote URL
    required String password, // Stored locally for repository access
    String? rcloneConfig, // Optional rclone config content
    @Default('local') String type, // 'local', 's3', 'b2'
    @Default('') String remoteName, // Actual rclone remote name (empty = local)
    @Default('') String defaultCompression, // Empty means inherit global default
    String? connectionId, // Reference to a Connection entity
  }) = _RepositoryConfig;

  factory RepositoryConfig.fromJson(Map<String, dynamic> json) =>
      _$RepositoryConfigFromJson(json);
}

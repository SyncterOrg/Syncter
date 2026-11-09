import 'package:freezed_annotation/freezed_annotation.dart';

part 'repository_config.freezed.dart';
part 'repository_config.g.dart';

@freezed
abstract class RepositoryConfig with _$RepositoryConfig {
  const factory RepositoryConfig({
    required String id,
    required String name,
    required String path, // Local path or remote URL
    // Runtime-only restic key. It is loaded from the local vault and is never
    // serialized back into SQLite or app preferences.
    @JsonKey(includeToJson: false) required String password,
    String? rcloneConfig, // Optional rclone config content
    @Default('local') String type, // 'local', 's3', 'b2'
    @Default('') String remoteName, // Actual rclone remote name (empty = local)
    @Default('')
    String defaultCompression, // Empty means inherit global default
    String? connectionId, // Reference to a Connection entity
  }) = _RepositoryConfig;

  factory RepositoryConfig.fromJson(Map<String, dynamic> json) =>
      _$RepositoryConfigFromJson({
        ...json,
        // Older persisted copies include the password; newer ones omit it
        // because the key lives in the vault.
        'password': (json['password'] as String?) ?? '',
      });
}

import 'package:flutter/foundation.dart';

@immutable
class CloudFolder {
  const CloudFolder({required this.id, required this.name, required this.path});

  /// Provider API identifier, used only for provider API calls.
  final String id;

  /// Human-readable label shown by the picker.
  final String name;

  /// Provider-neutral rclone path used when building the repository location.
  /// This is intentionally distinct from [id]: Google Drive and OneDrive IDs
  /// are not valid rclone paths.
  final String path;

  /// Joins a provider-neutral folder path with a repository directory name.
  ///
  /// Cloud APIs expose different identifiers, but rclone paths use a simple
  /// slash-delimited form. Keeping this normalization in the domain value
  /// prevents setup controllers from each implementing subtly different path
  /// rules.
  static String joinPath(String parent, String child) {
    final normalizedParent = parent.trim().replaceFirst(RegExp(r'/+$'), '');
    final normalizedChild = child.trim().replaceFirst(RegExp(r'^/+'), '');
    if (normalizedParent.isEmpty) return normalizedChild;
    return '$normalizedParent/$normalizedChild';
  }
}

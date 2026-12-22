import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../ffi/bridge_platform.dart';
import '../ffi/repository.dart';
import '../platform/app_runtime.dart';

part 'ignore_detection_service.g.dart';

/// Presence of ignore files in one chosen folder, as the engine reports it.
@immutable
class IgnoreFolderDetection {
  const IgnoreFolderDetection({
    required this.path,
    this.hasGitignore = false,
    this.hasStignore = false,
    this.hasSyncterignore = false,
  });

  final String path;
  final bool hasGitignore;
  final bool hasStignore;
  final bool hasSyncterignore;

  factory IgnoreFolderDetection.fromJson(Object? raw) {
    if (raw is! Map) return const IgnoreFolderDetection(path: '');
    return IgnoreFolderDetection(
      path: (raw['path'] ?? '').toString(),
      hasGitignore: raw['has_gitignore'] == true,
      hasStignore: raw['has_stignore'] == true,
      hasSyncterignore: raw['has_syncterignore'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoreFolderDetection &&
          other.path == path &&
          other.hasGitignore == hasGitignore &&
          other.hasStignore == hasStignore &&
          other.hasSyncterignore == hasSyncterignore;

  @override
  int get hashCode =>
      Object.hash(path, hasGitignore, hasStignore, hasSyncterignore);
}

/// The `detectIgnoreFiles` response: per-folder presence plus the aggregate
/// OR the switches use.
@immutable
class IgnoreDetectionResult {
  const IgnoreDetectionResult({
    this.folders = const [],
    this.hasGitignore = false,
    this.hasStignore = false,
    this.hasSyncterignore = false,
  });

  const IgnoreDetectionResult.empty() : this();

  final List<IgnoreFolderDetection> folders;
  final bool hasGitignore;
  final bool hasStignore;
  final bool hasSyncterignore;

  bool get hasAny => hasGitignore || hasStignore || hasSyncterignore;

  factory IgnoreDetectionResult.fromJson(Object? raw) {
    if (raw is! Map) return const IgnoreDetectionResult.empty();
    final rawFolders = raw['folders'];
    final folders = rawFolders is List
        ? rawFolders
              .map(IgnoreFolderDetection.fromJson)
              .where((folder) => folder.path.isNotEmpty)
              .toList(growable: false)
        : const <IgnoreFolderDetection>[];
    return IgnoreDetectionResult(
      folders: List.unmodifiable(folders),
      hasGitignore: raw['has_gitignore'] == true,
      hasStignore: raw['has_stignore'] == true,
      hasSyncterignore: raw['has_syncterignore'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoreDetectionResult &&
          listEquals(other.folders, folders) &&
          other.hasGitignore == hasGitignore &&
          other.hasStignore == hasStignore &&
          other.hasSyncterignore == hasSyncterignore;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(folders),
    hasGitignore,
    hasStignore,
    hasSyncterignore,
  );
}

/// The folders / uploaded files a detection run covers.
@immutable
class IgnoreDetectionQuery {
  const IgnoreDetectionQuery.folders(this.folders) : files = const [];

  const IgnoreDetectionQuery.uploadedFiles(this.files) : folders = const [];

  final List<String> folders;
  final List<String> files;

  bool get isUploadedFiles => files.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoreDetectionQuery &&
          listEquals(other.folders, folders) &&
          listEquals(other.files, files);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(folders), Object.hashAll(files));
}

/// Runs the E1 detection call on this platform: folder paths through native
/// FFI, or the uploaded-file list in the browser.
abstract class IgnoreDetectionService {
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  });

  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files);
}

class AppIgnoreDetectionService implements IgnoreDetectionService {
  AppIgnoreDetectionService({required AppVariant variant}) : _variant = variant;

  final AppVariant _variant;

  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async {
    final folders = paths
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
    if (folders.isEmpty) return const IgnoreDetectionResult.empty();
    // A browser has no local paths; uploads use [detectUploadedFiles] instead.
    if (_variant != AppVariant.native) {
      return const IgnoreDetectionResult.empty();
    }
    final request = {'paths': folders, 'recursive': recursive};
    final response = await FFIBridge.detectIgnoreFiles(request);
    return _result(response);
  }

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async {
    final paths = files
        .map((file) => file.trim())
        .where((file) => file.isNotEmpty)
        .toList(growable: false);
    if (paths.isEmpty || !kIsWeb) {
      return const IgnoreDetectionResult.empty();
    }
    final response = await FFIBridge.detectIgnoreFiles({'files': paths});
    return _result(response);
  }

  IgnoreDetectionResult _result(Map<String, dynamic> response) {
    if (response['success'] != true) {
      throw FfiException(
        (response['error'] ?? 'Could not check for ignore files').toString(),
        code: response['code']?.toString(),
      );
    }
    final data = response['data'];
    return data is Map
        ? IgnoreDetectionResult.fromJson(data)
        : const IgnoreDetectionResult.empty();
  }
}

/// Whether a backup can read a typed exclude pattern.
typedef ExcludePatternCheck = Future<bool> Function(String pattern);

/// Asks the engine about a pattern before it is saved. A check that itself
/// fails does not refuse the pattern: a backup skips an unreadable one and
/// says so.
@riverpod
ExcludePatternCheck excludePatternCheck(Ref ref) => (pattern) async {
  try {
    final response = await FFIBridge.detectIgnoreFiles({
      'paths': const <String>[],
      'patterns': [pattern],
    });
    final data = response['data'];
    final refused = data is Map ? data['invalid_patterns'] : null;
    return refused is! List || refused.isEmpty;
  } on Object catch (error) {
    debugPrint('[ExcludePatternCheck] pattern not checked: $error');
    return true;
  }
};

@riverpod
IgnoreDetectionService ignoreDetectionService(Ref ref) {
  return AppIgnoreDetectionService(variant: AppRuntime.variant);
}

/// What the detection controller currently knows.
@immutable
class IgnoreDetectionState {
  const IgnoreDetectionState({
    this.result = const IgnoreDetectionResult.empty(),
    this.phase = IgnoreDetectionPhase.loading,
    this.error,
  });

  final IgnoreDetectionResult result;

  /// `loading` until the top level answers; `topLevel` while the background
  /// subfolder scan runs; `complete` when both are known.
  final IgnoreDetectionPhase phase;
  final String? error;

  bool get isLoading => phase == IgnoreDetectionPhase.loading;

  bool get isComplete => phase == IgnoreDetectionPhase.complete;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoreDetectionState &&
          other.result == result &&
          other.phase == phase &&
          other.error == error;

  @override
  int get hashCode => Object.hash(result, phase, error);
}

enum IgnoreDetectionPhase { loading, topLevel, complete }

/// Detection for one screen. Checks the top level at once, then scans
/// subfolders in the background; a deeper file turns its switch on later
/// A new folder list is a new provider, so results for an old
/// list are never written into the new state.
@riverpod
class IgnoreDetectionController extends _$IgnoreDetectionController {
  @override
  Future<IgnoreDetectionState> build(IgnoreDetectionQuery query) async {
    final service = ref.watch(ignoreDetectionServiceProvider);
    try {
      if (query.isUploadedFiles) {
        final result = await service.detectUploadedFiles(query.files);
        return IgnoreDetectionState(
          result: result,
          phase: IgnoreDetectionPhase.complete,
        );
      }
      if (query.folders.isEmpty) {
        return const IgnoreDetectionState(phase: IgnoreDetectionPhase.complete);
      }
      final top = await service.detectPaths(query.folders);
      if (!ref.mounted) return IgnoreDetectionState(result: top);
      // The background scan only matters when the top level did not answer
      // everything; it may turn the switches on when a nested file exists.
      if (!top.hasGitignore || !top.hasStignore) {
        unawaited(_background(service, query.folders, top));
      }
      return IgnoreDetectionState(
        result: top,
        phase: top.hasGitignore && top.hasStignore
            ? IgnoreDetectionPhase.complete
            : IgnoreDetectionPhase.topLevel,
      );
    } on Object catch (error) {
      return IgnoreDetectionState(
        phase: IgnoreDetectionPhase.complete,
        error: error.toString(),
      );
    }
  }

  Future<void> _background(
    IgnoreDetectionService service,
    List<String> folders,
    IgnoreDetectionResult top,
  ) async {
    try {
      final deep = await service.detectPaths(folders, recursive: true);
      if (!ref.mounted) return;
      final current = switch (state) {
        AsyncData(:final value) => value,
        _ => null,
      };
      if (current == null || current.result != top) return;
      state = AsyncData(
        IgnoreDetectionState(
          result: deep,
          phase: IgnoreDetectionPhase.complete,
        ),
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = AsyncData(
        IgnoreDetectionState(
          result: top,
          phase: IgnoreDetectionPhase.complete,
          error: error.toString(),
        ),
      );
    }
  }
}

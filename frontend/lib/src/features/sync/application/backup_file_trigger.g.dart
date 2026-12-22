// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_file_trigger.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether this process runs Dart file watchers for backup sources. Native
/// platforms let the Go scheduler watch files; the browser keeps them here.

@ProviderFor(backupFileWatchersEnabled)
final backupFileWatchersEnabledProvider = BackupFileWatchersEnabledProvider._();

/// Whether this process runs Dart file watchers for backup sources. Native
/// platforms let the Go scheduler watch files; the browser keeps them here.

final class BackupFileWatchersEnabledProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether this process runs Dart file watchers for backup sources. Native
  /// platforms let the Go scheduler watch files; the browser keeps them here.
  BackupFileWatchersEnabledProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupFileWatchersEnabledProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupFileWatchersEnabledHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return backupFileWatchersEnabled(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$backupFileWatchersEnabledHash() =>
    r'd1e93fcba5a22c032817db9cda9a8ec7c7a28e39';

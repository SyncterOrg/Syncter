// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_list_cleaner.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(backupListCleaner)
final backupListCleanerProvider = BackupListCleanerProvider._();

final class BackupListCleanerProvider
    extends
        $FunctionalProvider<
          BackupListCleaner,
          BackupListCleaner,
          BackupListCleaner
        >
    with $Provider<BackupListCleaner> {
  BackupListCleanerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupListCleanerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupListCleanerHash();

  @$internal
  @override
  $ProviderElement<BackupListCleaner> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  BackupListCleaner create(Ref ref) {
    return backupListCleaner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BackupListCleaner value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BackupListCleaner>(value),
    );
  }
}

String _$backupListCleanerHash() => r'7b4ea20a4f518d5302f33c8d761e57407cecc80e';

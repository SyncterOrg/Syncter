// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folder_entries.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(openListings)
final openListingsProvider = OpenListingsProvider._();

final class OpenListingsProvider
    extends $FunctionalProvider<OpenListings, OpenListings, OpenListings>
    with $Provider<OpenListings> {
  OpenListingsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'openListingsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$openListingsHash();

  @$internal
  @override
  $ProviderElement<OpenListings> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  OpenListings create(Ref ref) {
    return openListings(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(OpenListings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<OpenListings>(value),
    );
  }
}

String _$openListingsHash() => r'14621d4568b299592c3f829e7e2c369bf8de4a4c';

/// Live entries of one folder. Starts a listing, appends each batch as it
/// arrives, and cancels the listing when the folder is left.

@ProviderFor(FolderEntries)
final folderEntriesProvider = FolderEntriesFamily._();

/// Live entries of one folder. Starts a listing, appends each batch as it
/// arrives, and cancels the listing when the folder is left.
final class FolderEntriesProvider
    extends $AsyncNotifierProvider<FolderEntries, FolderListing> {
  /// Live entries of one folder. Starts a listing, appends each batch as it
  /// arrives, and cancels the listing when the folder is left.
  FolderEntriesProvider._({
    required FolderEntriesFamily super.from,
    required String super.argument,
  }) : super(
         retry: _noRetry,
         name: r'folderEntriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$folderEntriesHash();

  @override
  String toString() {
    return r'folderEntriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  FolderEntries create() => FolderEntries();

  @override
  bool operator ==(Object other) {
    return other is FolderEntriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$folderEntriesHash() => r'3f9924ebf99c6c4be86746e7d63736e085eca20a';

/// Live entries of one folder. Starts a listing, appends each batch as it
/// arrives, and cancels the listing when the folder is left.

final class FolderEntriesFamily extends $Family
    with
        $ClassFamilyOverride<
          FolderEntries,
          AsyncValue<FolderListing>,
          FolderListing,
          FutureOr<FolderListing>,
          String
        > {
  FolderEntriesFamily._()
    : super(
        retry: _noRetry,
        name: r'folderEntriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Live entries of one folder. Starts a listing, appends each batch as it
  /// arrives, and cancels the listing when the folder is left.

  FolderEntriesProvider call(String folderId) =>
      FolderEntriesProvider._(argument: folderId, from: this);

  @override
  String toString() => r'folderEntriesProvider';
}

/// Live entries of one folder. Starts a listing, appends each batch as it
/// arrives, and cancels the listing when the folder is left.

abstract class _$FolderEntries extends $AsyncNotifier<FolderListing> {
  late final _$args = ref.$arg as String;
  String get folderId => _$args;

  FutureOr<FolderListing> build(String folderId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<FolderListing>, FolderListing>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<FolderListing>, FolderListing>,
              AsyncValue<FolderListing>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

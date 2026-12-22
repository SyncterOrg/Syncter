// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'phone_open_folders.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Folder pages open on a phone, bottom of the stack last. Phones have no
/// tabs, so the transfer queue reads this list to find open folders. Kept
/// alive: nothing watches it, and a reset would drop the open pages.

@ProviderFor(PhoneOpenFolders)
final phoneOpenFoldersProvider = PhoneOpenFoldersProvider._();

/// Folder pages open on a phone, bottom of the stack last. Phones have no
/// tabs, so the transfer queue reads this list to find open folders. Kept
/// alive: nothing watches it, and a reset would drop the open pages.
final class PhoneOpenFoldersProvider
    extends $NotifierProvider<PhoneOpenFolders, List<FolderPath>> {
  /// Folder pages open on a phone, bottom of the stack last. Phones have no
  /// tabs, so the transfer queue reads this list to find open folders. Kept
  /// alive: nothing watches it, and a reset would drop the open pages.
  PhoneOpenFoldersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'phoneOpenFoldersProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$phoneOpenFoldersHash();

  @$internal
  @override
  PhoneOpenFolders create() => PhoneOpenFolders();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<FolderPath> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<FolderPath>>(value),
    );
  }
}

String _$phoneOpenFoldersHash() => r'6e0c746d305f2b71e5546a7d8531f53708231002';

/// Folder pages open on a phone, bottom of the stack last. Phones have no
/// tabs, so the transfer queue reads this list to find open folders. Kept
/// alive: nothing watches it, and a reset would drop the open pages.

abstract class _$PhoneOpenFolders extends $Notifier<List<FolderPath>> {
  List<FolderPath> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<FolderPath>, List<FolderPath>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<FolderPath>, List<FolderPath>>,
              List<FolderPath>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

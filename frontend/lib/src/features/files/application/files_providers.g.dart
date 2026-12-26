// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(locationsService)
final locationsServiceProvider = LocationsServiceProvider._();

final class LocationsServiceProvider
    extends
        $FunctionalProvider<
          LocationsService,
          LocationsService,
          LocationsService
        >
    with $Provider<LocationsService> {
  LocationsServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'locationsServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$locationsServiceHash();

  @$internal
  @override
  $ProviderElement<LocationsService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  LocationsService create(Ref ref) {
    return locationsService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LocationsService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LocationsService>(value),
    );
  }
}

String _$locationsServiceHash() => r'15187d4eb37adaeb385a666393fdb72fe670b7ab';

@ProviderFor(fileActionsService)
final fileActionsServiceProvider = FileActionsServiceProvider._();

final class FileActionsServiceProvider
    extends
        $FunctionalProvider<
          FileActionsService,
          FileActionsService,
          FileActionsService
        >
    with $Provider<FileActionsService> {
  FileActionsServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'fileActionsServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$fileActionsServiceHash();

  @$internal
  @override
  $ProviderElement<FileActionsService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  FileActionsService create(Ref ref) {
    return fileActionsService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FileActionsService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FileActionsService>(value),
    );
  }
}

String _$fileActionsServiceHash() =>
    r'4f56700c5bbad4aca4323a10c916a4a56e4e2ae2';

@ProviderFor(transfersService)
final transfersServiceProvider = TransfersServiceProvider._();

final class TransfersServiceProvider
    extends
        $FunctionalProvider<
          TransfersService,
          TransfersService,
          TransfersService
        >
    with $Provider<TransfersService> {
  TransfersServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'transfersServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$transfersServiceHash();

  @$internal
  @override
  $ProviderElement<TransfersService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TransfersService create(Ref ref) {
    return transfersService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TransfersService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TransfersService>(value),
    );
  }
}

String _$transfersServiceHash() => r'aff8ef1902962fbfe02aaadbf8197b344995b04a';

/// Lets transfers go on at once that wait for the vault, the account or a
/// folder, after one of them opened. When another Syncter process holds the
/// queue, they go on there: two queues would run the same transfer twice.

@ProviderFor(continueTransfers)
final continueTransfersProvider = ContinueTransfersProvider._();

/// Lets transfers go on at once that wait for the vault, the account or a
/// folder, after one of them opened. When another Syncter process holds the
/// queue, they go on there: two queues would run the same transfer twice.

final class ContinueTransfersProvider
    extends
        $FunctionalProvider<
          Future<void> Function(),
          Future<void> Function(),
          Future<void> Function()
        >
    with $Provider<Future<void> Function()> {
  /// Lets transfers go on at once that wait for the vault, the account or a
  /// folder, after one of them opened. When another Syncter process holds the
  /// queue, they go on there: two queues would run the same transfer twice.
  ContinueTransfersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'continueTransfersProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$continueTransfersHash();

  @$internal
  @override
  $ProviderElement<Future<void> Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<void> Function() create(Ref ref) {
    return continueTransfers(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<void> Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Future<void> Function()>(value),
    );
  }
}

String _$continueTransfersHash() => r'a935bc40bad7fc91552f390378f5a6c36c16c409';

@ProviderFor(pinsService)
final pinsServiceProvider = PinsServiceProvider._();

final class PinsServiceProvider
    extends $FunctionalProvider<PinsService, PinsService, PinsService>
    with $Provider<PinsService> {
  PinsServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pinsServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pinsServiceHash();

  @$internal
  @override
  $ProviderElement<PinsService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PinsService create(Ref ref) {
    return pinsService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PinsService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PinsService>(value),
    );
  }
}

String _$pinsServiceHash() => r'dfb2847ca0126ed9e97d23c6dd15b298ca4fa1f7';

@ProviderFor(nameIndexService)
final nameIndexServiceProvider = NameIndexServiceProvider._();

final class NameIndexServiceProvider
    extends
        $FunctionalProvider<
          NameIndexService,
          NameIndexService,
          NameIndexService
        >
    with $Provider<NameIndexService> {
  NameIndexServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nameIndexServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nameIndexServiceHash();

  @$internal
  @override
  $ProviderElement<NameIndexService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  NameIndexService create(Ref ref) {
    return nameIndexService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NameIndexService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NameIndexService>(value),
    );
  }
}

String _$nameIndexServiceHash() => r'7db2017001cfc29449c8f5a216e4e5323f0a4ef9';

@ProviderFor(filesPreferencesStore)
final filesPreferencesStoreProvider = FilesPreferencesStoreProvider._();

final class FilesPreferencesStoreProvider
    extends
        $FunctionalProvider<
          FilesPreferencesStore,
          FilesPreferencesStore,
          FilesPreferencesStore
        >
    with $Provider<FilesPreferencesStore> {
  FilesPreferencesStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'filesPreferencesStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$filesPreferencesStoreHash();

  @$internal
  @override
  $ProviderElement<FilesPreferencesStore> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  FilesPreferencesStore create(Ref ref) {
    return filesPreferencesStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FilesPreferencesStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FilesPreferencesStore>(value),
    );
  }
}

String _$filesPreferencesStoreHash() =>
    r'4b8eb5c25414bdba7fea2b072a290ec028c81aab';

/// Asks for a folder on this device. Tests replace it with a fake picker.

@ProviderFor(folderPicker)
final folderPickerProvider = FolderPickerProvider._();

/// Asks for a folder on this device. Tests replace it with a fake picker.

final class FolderPickerProvider
    extends
        $FunctionalProvider<
          Future<String?> Function(),
          Future<String?> Function(),
          Future<String?> Function()
        >
    with $Provider<Future<String?> Function()> {
  /// Asks for a folder on this device. Tests replace it with a fake picker.
  FolderPickerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'folderPickerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$folderPickerHash();

  @$internal
  @override
  $ProviderElement<Future<String?> Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<String?> Function() create(Ref ref) {
    return folderPicker(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<String?> Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Future<String?> Function()>(value),
    );
  }
}

String _$folderPickerHash() => r'3b4eb8bf2755996ce76ca6742d3426b11347bb0b';

/// Asks for the folder at [root], which the system opens to the app once the
/// person confirms it. Tests replace it with a fake.

@ProviderFor(closedFolderPicker)
final closedFolderPickerProvider = ClosedFolderPickerProvider._();

/// Asks for the folder at [root], which the system opens to the app once the
/// person confirms it. Tests replace it with a fake.

final class ClosedFolderPickerProvider
    extends
        $FunctionalProvider<
          Future<String?> Function(String root),
          Future<String?> Function(String root),
          Future<String?> Function(String root)
        >
    with $Provider<Future<String?> Function(String root)> {
  /// Asks for the folder at [root], which the system opens to the app once the
  /// person confirms it. Tests replace it with a fake.
  ClosedFolderPickerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'closedFolderPickerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$closedFolderPickerHash();

  @$internal
  @override
  $ProviderElement<Future<String?> Function(String root)> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<String?> Function(String root) create(Ref ref) {
    return closedFolderPicker(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<String?> Function(String root) value) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<Future<String?> Function(String root)>(value),
    );
  }
}

String _$closedFolderPickerHash() =>
    r'bc4d0e02c424cd739cf82fd6ee4c64c26f356baf';

/// Asks for the folder a download goes into. Tests replace it with a fake.

@ProviderFor(downloadFolderPicker)
final downloadFolderPickerProvider = DownloadFolderPickerProvider._();

/// Asks for the folder a download goes into. Tests replace it with a fake.

final class DownloadFolderPickerProvider
    extends
        $FunctionalProvider<
          Future<String?> Function(),
          Future<String?> Function(),
          Future<String?> Function()
        >
    with $Provider<Future<String?> Function()> {
  /// Asks for the folder a download goes into. Tests replace it with a fake.
  DownloadFolderPickerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'downloadFolderPickerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$downloadFolderPickerHash();

  @$internal
  @override
  $ProviderElement<Future<String?> Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<String?> Function() create(Ref ref) {
    return downloadFolderPicker(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<String?> Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Future<String?> Function()>(value),
    );
  }
}

String _$downloadFolderPickerHash() =>
    r'c6df817ba546a6078aeda3a02b14767cadaf72ee';

/// Asks for files, or for one folder when [folder] is true, to upload.
/// Returns their paths. Tests replace it with a fake.

@ProviderFor(uploadPicker)
final uploadPickerProvider = UploadPickerProvider._();

/// Asks for files, or for one folder when [folder] is true, to upload.
/// Returns their paths. Tests replace it with a fake.

final class UploadPickerProvider
    extends
        $FunctionalProvider<
          Future<List<String>> Function({required bool folder}),
          Future<List<String>> Function({required bool folder}),
          Future<List<String>> Function({required bool folder})
        >
    with $Provider<Future<List<String>> Function({required bool folder})> {
  /// Asks for files, or for one folder when [folder] is true, to upload.
  /// Returns their paths. Tests replace it with a fake.
  UploadPickerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'uploadPickerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$uploadPickerHash();

  @$internal
  @override
  $ProviderElement<Future<List<String>> Function({required bool folder})>
  $createElement($ProviderPointer pointer) => $ProviderElement(pointer);

  @override
  Future<List<String>> Function({required bool folder}) create(Ref ref) {
    return uploadPicker(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(
    Future<List<String>> Function({required bool folder}) value,
  ) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<
            Future<List<String>> Function({required bool folder})
          >(value),
    );
  }
}

String _$uploadPickerHash() => r'da0c117cab2bc274d648d45c0ad86b1ccc51d712';

/// Capabilities of a folder's place, for showing New folder and the like.

@ProviderFor(folderLocation)
final folderLocationProvider = FolderLocationFamily._();

/// Capabilities of a folder's place, for showing New folder and the like.

final class FolderLocationProvider
    extends
        $FunctionalProvider<
          AsyncValue<FileLocation>,
          FileLocation,
          FutureOr<FileLocation>
        >
    with $FutureModifier<FileLocation>, $FutureProvider<FileLocation> {
  /// Capabilities of a folder's place, for showing New folder and the like.
  FolderLocationProvider._({
    required FolderLocationFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'folderLocationProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$folderLocationHash();

  @override
  String toString() {
    return r'folderLocationProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<FileLocation> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<FileLocation> create(Ref ref) {
    final argument = this.argument as String;
    return folderLocation(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is FolderLocationProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$folderLocationHash() => r'c6ebac3ff672fb1a1682f051f033173e6a69916d';

/// Capabilities of a folder's place, for showing New folder and the like.

final class FolderLocationFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<FileLocation>, String> {
  FolderLocationFamily._()
    : super(
        retry: null,
        name: r'folderLocationProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Capabilities of a folder's place, for showing New folder and the like.

  FolderLocationProvider call(String id) =>
      FolderLocationProvider._(argument: id, from: this);

  @override
  String toString() => r'folderLocationProvider';
}

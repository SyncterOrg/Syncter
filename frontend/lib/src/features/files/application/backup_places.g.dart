// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_places.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(backupVersionsService)
final backupVersionsServiceProvider = BackupVersionsServiceProvider._();

final class BackupVersionsServiceProvider
    extends
        $FunctionalProvider<
          BackupVersionsService,
          BackupVersionsService,
          BackupVersionsService
        >
    with $Provider<BackupVersionsService> {
  BackupVersionsServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupVersionsServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupVersionsServiceHash();

  @$internal
  @override
  $ProviderElement<BackupVersionsService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  BackupVersionsService create(Ref ref) {
    return backupVersionsService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BackupVersionsService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BackupVersionsService>(value),
    );
  }
}

String _$backupVersionsServiceHash() =>
    r'0bc34941e156e2c6513b4cba6021410e36e965d0';

/// The backups the engine can open, keyed by their `snap:` token. A backup the
/// engine cannot open is left out.

@ProviderFor(backupsByToken)
final backupsByTokenProvider = BackupsByTokenProvider._();

/// The backups the engine can open, keyed by their `snap:` token. A backup the
/// engine cannot open is left out.

final class BackupsByTokenProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, RepositoryConfig>>,
          Map<String, RepositoryConfig>,
          FutureOr<Map<String, RepositoryConfig>>
        >
    with
        $FutureModifier<Map<String, RepositoryConfig>>,
        $FutureProvider<Map<String, RepositoryConfig>> {
  /// The backups the engine can open, keyed by their `snap:` token. A backup the
  /// engine cannot open is left out.
  BackupsByTokenProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupsByTokenProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupsByTokenHash();

  @$internal
  @override
  $FutureProviderElement<Map<String, RepositoryConfig>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Map<String, RepositoryConfig>> create(Ref ref) {
    return backupsByToken(ref);
  }
}

String _$backupsByTokenHash() => r'c2753f4f46b0e41035f6b0cb85a89f0660cc5f79';

/// Reads one file of a backup version into a copy on this device and returns
/// its path, as the version browser does. The engine keeps the copy, so the
/// next read of the same file is immediate.

@ProviderFor(backupItemCopy)
final backupItemCopyProvider = BackupItemCopyProvider._();

/// Reads one file of a backup version into a copy on this device and returns
/// its path, as the version browser does. The engine keeps the copy, so the
/// next read of the same file is immediate.

final class BackupItemCopyProvider
    extends
        $FunctionalProvider<
          Future<String> Function(FileEntry entry),
          Future<String> Function(FileEntry entry),
          Future<String> Function(FileEntry entry)
        >
    with $Provider<Future<String> Function(FileEntry entry)> {
  /// Reads one file of a backup version into a copy on this device and returns
  /// its path, as the version browser does. The engine keeps the copy, so the
  /// next read of the same file is immediate.
  BackupItemCopyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupItemCopyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupItemCopyHash();

  @$internal
  @override
  $ProviderElement<Future<String> Function(FileEntry entry)> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<String> Function(FileEntry entry) create(Ref ref) {
    return backupItemCopy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<String> Function(FileEntry entry) value) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<Future<String> Function(FileEntry entry)>(value),
    );
  }
}

String _$backupItemCopyHash() => r'e92df581b94da80fcf7a9957240eafb7f0de5eab';

/// The live file a backup item came from on this device, or null. An engine
/// error reads as "not live": the restore sheet then offers only a folder.

@ProviderFor(backupLiveItem)
final backupLiveItemProvider = BackupLiveItemFamily._();

/// The live file a backup item came from on this device, or null. An engine
/// error reads as "not live": the restore sheet then offers only a folder.

final class BackupLiveItemProvider
    extends
        $FunctionalProvider<
          AsyncValue<LiveItem?>,
          LiveItem?,
          FutureOr<LiveItem?>
        >
    with $FutureModifier<LiveItem?>, $FutureProvider<LiveItem?> {
  /// The live file a backup item came from on this device, or null. An engine
  /// error reads as "not live": the restore sheet then offers only a folder.
  BackupLiveItemProvider._({
    required BackupLiveItemFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'backupLiveItemProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$backupLiveItemHash();

  @override
  String toString() {
    return r'backupLiveItemProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<LiveItem?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<LiveItem?> create(Ref ref) {
    final argument = this.argument as String;
    return backupLiveItem(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is BackupLiveItemProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$backupLiveItemHash() => r'e2ed8d4def780aa8a2fb58840805a3bf89ce59c5';

/// The live file a backup item came from on this device, or null. An engine
/// error reads as "not live": the restore sheet then offers only a folder.

final class BackupLiveItemFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<LiveItem?>, String> {
  BackupLiveItemFamily._()
    : super(
        retry: null,
        name: r'backupLiveItemProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The live file a backup item came from on this device, or null. An engine
  /// error reads as "not live": the restore sheet then offers only a folder.

  BackupLiveItemProvider call(String id) =>
      BackupLiveItemProvider._(argument: id, from: this);

  @override
  String toString() => r'backupLiveItemProvider';
}

/// The backup behind [token] with its snapshots. Null when the engine does not
/// know the backup.

@ProviderFor(backupTimeline)
final backupTimelineProvider = BackupTimelineFamily._();

/// The backup behind [token] with its snapshots. Null when the engine does not
/// know the backup.

final class BackupTimelineProvider
    extends
        $FunctionalProvider<
          AsyncValue<BackupTimeline?>,
          BackupTimeline?,
          FutureOr<BackupTimeline?>
        >
    with $FutureModifier<BackupTimeline?>, $FutureProvider<BackupTimeline?> {
  /// The backup behind [token] with its snapshots. Null when the engine does not
  /// know the backup.
  BackupTimelineProvider._({
    required BackupTimelineFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'backupTimelineProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$backupTimelineHash();

  @override
  String toString() {
    return r'backupTimelineProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<BackupTimeline?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<BackupTimeline?> create(Ref ref) {
    final argument = this.argument as String;
    return backupTimeline(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is BackupTimelineProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$backupTimelineHash() => r'0af2670540da9a119ec7e494db0920112a52813d';

/// The backup behind [token] with its snapshots. Null when the engine does not
/// know the backup.

final class BackupTimelineFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<BackupTimeline?>, String> {
  BackupTimelineFamily._()
    : super(
        retry: null,
        name: r'backupTimelineProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The backup behind [token] with its snapshots. Null when the engine does not
  /// know the backup.

  BackupTimelineProvider call(String token) =>
      BackupTimelineProvider._(argument: token, from: this);

  @override
  String toString() => r'backupTimelineProvider';
}

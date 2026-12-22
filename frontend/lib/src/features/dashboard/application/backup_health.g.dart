// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_health.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// [BackupRunTimes] of [repositoryId] from the records that outlive the app:
/// the activity list and the scheduled runs. Read again on every change, also
/// one written by the background service.

@ProviderFor(backupRunTimes)
final backupRunTimesProvider = BackupRunTimesFamily._();

/// [BackupRunTimes] of [repositoryId] from the records that outlive the app:
/// the activity list and the scheduled runs. Read again on every change, also
/// one written by the background service.

final class BackupRunTimesProvider
    extends
        $FunctionalProvider<
          AsyncValue<BackupRunTimes>,
          BackupRunTimes,
          FutureOr<BackupRunTimes>
        >
    with $FutureModifier<BackupRunTimes>, $FutureProvider<BackupRunTimes> {
  /// [BackupRunTimes] of [repositoryId] from the records that outlive the app:
  /// the activity list and the scheduled runs. Read again on every change, also
  /// one written by the background service.
  BackupRunTimesProvider._({
    required BackupRunTimesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'backupRunTimesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$backupRunTimesHash();

  @override
  String toString() {
    return r'backupRunTimesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<BackupRunTimes> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<BackupRunTimes> create(Ref ref) {
    final argument = this.argument as String;
    return backupRunTimes(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is BackupRunTimesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$backupRunTimesHash() => r'8d933fbd3e364a32665cf4760a9e08b3c2842111';

/// [BackupRunTimes] of [repositoryId] from the records that outlive the app:
/// the activity list and the scheduled runs. Read again on every change, also
/// one written by the background service.

final class BackupRunTimesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<BackupRunTimes>, String> {
  BackupRunTimesFamily._()
    : super(
        retry: null,
        name: r'backupRunTimesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// [BackupRunTimes] of [repositoryId] from the records that outlive the app:
  /// the activity list and the scheduled runs. Read again on every change, also
  /// one written by the background service.

  BackupRunTimesProvider call(String repositoryId) =>
      BackupRunTimesProvider._(argument: repositoryId, from: this);

  @override
  String toString() => r'backupRunTimesProvider';
}

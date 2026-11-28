// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(BackupController)
final backupControllerProvider = BackupControllerProvider._();

final class BackupControllerProvider
    extends $AsyncNotifierProvider<BackupController, BackupState> {
  BackupControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupControllerHash();

  @$internal
  @override
  BackupController create() => BackupController();
}

String _$backupControllerHash() => r'd203084a5aea4033c8de3e3e53b5d5f070b6f4f4';

abstract class _$BackupController extends $AsyncNotifier<BackupState> {
  FutureOr<BackupState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<BackupState>, BackupState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<BackupState>, BackupState>,
              AsyncValue<BackupState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

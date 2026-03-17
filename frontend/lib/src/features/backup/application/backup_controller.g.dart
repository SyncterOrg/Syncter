// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(BackupController)
const backupControllerProvider = BackupControllerProvider._();

final class BackupControllerProvider
    extends $AsyncNotifierProvider<BackupController, BackupState> {
  const BackupControllerProvider._()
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

String _$backupControllerHash() => r'899acf5c982378c9ce9a8325c9f2c8a9718c2695';

abstract class _$BackupController extends $AsyncNotifier<BackupState> {
  FutureOr<BackupState> build();
  @$mustCallSuper
  @override
  void runBuild() {
    final created = build();
    final ref = this.ref as $Ref<AsyncValue<BackupState>, BackupState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<BackupState>, BackupState>,
              AsyncValue<BackupState>,
              Object?,
              Object?
            >;
    element.handleValue(ref, created);
  }
}

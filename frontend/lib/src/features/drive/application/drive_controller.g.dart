// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'drive_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(driveService)
final driveServiceProvider = DriveServiceProvider._();

final class DriveServiceProvider
    extends $FunctionalProvider<DriveService, DriveService, DriveService>
    with $Provider<DriveService> {
  DriveServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'driveServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$driveServiceHash();

  @$internal
  @override
  $ProviderElement<DriveService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DriveService create(Ref ref) {
    return driveService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DriveService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DriveService>(value),
    );
  }
}

String _$driveServiceHash() => r'8782de5d16fd48ea41fc0b3f4677a1fa9ac8e981';

@ProviderFor(driveDesktop)
final driveDesktopProvider = DriveDesktopProvider._();

final class DriveDesktopProvider
    extends $FunctionalProvider<DriveDesktop, DriveDesktop, DriveDesktop>
    with $Provider<DriveDesktop> {
  DriveDesktopProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'driveDesktopProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$driveDesktopHash();

  @$internal
  @override
  $ProviderElement<DriveDesktop> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DriveDesktop create(Ref ref) {
    return driveDesktop(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DriveDesktop value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DriveDesktop>(value),
    );
  }
}

String _$driveDesktopHash() => r'2e1b176f389ba54567492bbc0d8b7651447c8efd';

@ProviderFor(DriveController)
final driveControllerProvider = DriveControllerProvider._();

final class DriveControllerProvider
    extends $AsyncNotifierProvider<DriveController, DriveState> {
  DriveControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'driveControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$driveControllerHash();

  @$internal
  @override
  DriveController create() => DriveController();
}

String _$driveControllerHash() => r'3e7bbe09725b013778b65683887f84ef2f92673a';

abstract class _$DriveController extends $AsyncNotifier<DriveState> {
  FutureOr<DriveState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<DriveState>, DriveState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<DriveState>, DriveState>,
              AsyncValue<DriveState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

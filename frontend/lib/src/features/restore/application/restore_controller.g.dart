// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'restore_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The paused restore or archive download, or null when none is paused.

@ProviderFor(RestorePaused)
final restorePausedProvider = RestorePausedProvider._();

/// The paused restore or archive download, or null when none is paused.
final class RestorePausedProvider
    extends $NotifierProvider<RestorePaused, TransferRequest?> {
  /// The paused restore or archive download, or null when none is paused.
  RestorePausedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'restorePausedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$restorePausedHash();

  @$internal
  @override
  RestorePaused create() => RestorePaused();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TransferRequest? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TransferRequest?>(value),
    );
  }
}

String _$restorePausedHash() => r'1c3f734bd9cc1e8f5c36be5ec68fb8c5090c5241';

/// The paused restore or archive download, or null when none is paused.

abstract class _$RestorePaused extends $Notifier<TransferRequest?> {
  TransferRequest? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TransferRequest?, TransferRequest?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TransferRequest?, TransferRequest?>,
              TransferRequest?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(RestoreController)
final restoreControllerProvider = RestoreControllerProvider._();

final class RestoreControllerProvider
    extends $AsyncNotifierProvider<RestoreController, void> {
  RestoreControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'restoreControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$restoreControllerHash();

  @$internal
  @override
  RestoreController create() => RestoreController();
}

String _$restoreControllerHash() => r'dd4974d5e4647c2892557828029c2f143620a221';

abstract class _$RestoreController extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

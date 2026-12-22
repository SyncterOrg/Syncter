// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_lock_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The optional app lock: it covers the app's screens on start and after the
/// chosen idle time. Background work is not touched.

@ProviderFor(AppLockController)
final appLockControllerProvider = AppLockControllerProvider._();

/// The optional app lock: it covers the app's screens on start and after the
/// chosen idle time. Background work is not touched.
final class AppLockControllerProvider
    extends $NotifierProvider<AppLockController, AppLockState> {
  /// The optional app lock: it covers the app's screens on start and after the
  /// chosen idle time. Background work is not touched.
  AppLockControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appLockControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appLockControllerHash();

  @$internal
  @override
  AppLockController create() => AppLockController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppLockState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppLockState>(value),
    );
  }
}

String _$appLockControllerHash() => r'8dadde9147ee2fc479c6f454081f0813d86abd63';

/// The optional app lock: it covers the app's screens on start and after the
/// chosen idle time. Background work is not touched.

abstract class _$AppLockController extends $Notifier<AppLockState> {
  AppLockState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppLockState, AppLockState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppLockState, AppLockState>,
              AppLockState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(appLockStore)
final appLockStoreProvider = AppLockStoreProvider._();

final class AppLockStoreProvider
    extends $FunctionalProvider<AppLockStore, AppLockStore, AppLockStore>
    with $Provider<AppLockStore> {
  AppLockStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appLockStoreProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appLockStoreHash();

  @$internal
  @override
  $ProviderElement<AppLockStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AppLockStore create(Ref ref) {
    return appLockStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppLockStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppLockStore>(value),
    );
  }
}

String _$appLockStoreHash() => r'12bbbabfac767ac4b6aaf35f82d4829d4f148c92';

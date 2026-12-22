// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_pass_runner.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept for the app's life, so the start and resume calls share one runner.

@ProviderFor(accountPassRunner)
final accountPassRunnerProvider = AccountPassRunnerProvider._();

/// Kept for the app's life, so the start and resume calls share one runner.

final class AccountPassRunnerProvider
    extends
        $FunctionalProvider<
          AccountPassRunner,
          AccountPassRunner,
          AccountPassRunner
        >
    with $Provider<AccountPassRunner> {
  /// Kept for the app's life, so the start and resume calls share one runner.
  AccountPassRunnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountPassRunnerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountPassRunnerHash();

  @$internal
  @override
  $ProviderElement<AccountPassRunner> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  AccountPassRunner create(Ref ref) {
    return accountPassRunner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AccountPassRunner value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AccountPassRunner>(value),
    );
  }
}

String _$accountPassRunnerHash() => r'6dd7db16b0504b92a25e6390b3d7dd1132fddd85';

/// True while this device is signed in but has no copy of the account's keys:
/// it must be added with another device, the recovery key or the password.

@ProviderFor(AccountKeysMissing)
final accountKeysMissingProvider = AccountKeysMissingProvider._();

/// True while this device is signed in but has no copy of the account's keys:
/// it must be added with another device, the recovery key or the password.
final class AccountKeysMissingProvider
    extends $NotifierProvider<AccountKeysMissing, bool> {
  /// True while this device is signed in but has no copy of the account's keys:
  /// it must be added with another device, the recovery key or the password.
  AccountKeysMissingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountKeysMissingProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountKeysMissingHash();

  @$internal
  @override
  AccountKeysMissing create() => AccountKeysMissing();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$accountKeysMissingHash() =>
    r'48d7572ad46536040de6fb3d620a6063ba0a5d8a';

/// True while this device is signed in but has no copy of the account's keys:
/// it must be added with another device, the recovery key or the password.

abstract class _$AccountKeysMissing extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

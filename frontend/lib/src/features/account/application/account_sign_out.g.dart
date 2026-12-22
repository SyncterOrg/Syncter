// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_sign_out.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Signs this device out of the account. The value is true while a sign-out
/// runs; one runs at a time.

@ProviderFor(AccountSignOut)
final accountSignOutProvider = AccountSignOutProvider._();

/// Signs this device out of the account. The value is true while a sign-out
/// runs; one runs at a time.
final class AccountSignOutProvider
    extends $NotifierProvider<AccountSignOut, bool> {
  /// Signs this device out of the account. The value is true while a sign-out
  /// runs; one runs at a time.
  AccountSignOutProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountSignOutProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountSignOutHash();

  @$internal
  @override
  AccountSignOut create() => AccountSignOut();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$accountSignOutHash() => r'3eae7987962bc3e8c39028662f8589790abae102';

/// Signs this device out of the account. The value is true while a sign-out
/// runs; one runs at a time.

abstract class _$AccountSignOut extends $Notifier<bool> {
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

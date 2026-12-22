// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_pass_runner.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(accountPassRunner)
final accountPassRunnerProvider = AccountPassRunnerProvider._();

final class AccountPassRunnerProvider
    extends
        $FunctionalProvider<
          AccountPassRunner,
          AccountPassRunner,
          AccountPassRunner
        >
    with $Provider<AccountPassRunner> {
  AccountPassRunnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountPassRunnerProvider',
        isAutoDispose: true,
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

String _$accountPassRunnerHash() => r'85ccfc188eabf83324c9662069754a35dc325bbc';

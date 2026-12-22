// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_browser_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The browser sign-in methods the server offers. A list that cannot be
/// loaded is empty, so the sign-in screens show only the email form.

@ProviderFor(accountBrowserProviders)
final accountBrowserProvidersProvider = AccountBrowserProvidersProvider._();

/// The browser sign-in methods the server offers. A list that cannot be
/// loaded is empty, so the sign-in screens show only the email form.

final class AccountBrowserProvidersProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<String>>,
          List<String>,
          FutureOr<List<String>>
        >
    with $FutureModifier<List<String>>, $FutureProvider<List<String>> {
  /// The browser sign-in methods the server offers. A list that cannot be
  /// loaded is empty, so the sign-in screens show only the email form.
  AccountBrowserProvidersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountBrowserProvidersProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountBrowserProvidersHash();

  @$internal
  @override
  $FutureProviderElement<List<String>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<String>> create(Ref ref) {
    return accountBrowserProviders(ref);
  }
}

String _$accountBrowserProvidersHash() =>
    r'4f0f285749df9ab9a28b97ccaa919c7d36f100ee';

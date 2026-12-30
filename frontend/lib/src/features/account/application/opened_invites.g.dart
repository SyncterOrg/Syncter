// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'opened_invites.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The tokens of the invite links that open the app: the page address on the
/// web, a link that Android or iOS hands over on a phone. A raw stream, because
/// the same link can be opened twice.

@ProviderFor(openedInvites)
final openedInvitesProvider = OpenedInvitesProvider._();

/// The tokens of the invite links that open the app: the page address on the
/// web, a link that Android or iOS hands over on a phone. A raw stream, because
/// the same link can be opened twice.

final class OpenedInvitesProvider
    extends
        $FunctionalProvider<
          Raw<Stream<String>>,
          Raw<Stream<String>>,
          Raw<Stream<String>>
        >
    with $Provider<Raw<Stream<String>>> {
  /// The tokens of the invite links that open the app: the page address on the
  /// web, a link that Android or iOS hands over on a phone. A raw stream, because
  /// the same link can be opened twice.
  OpenedInvitesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'openedInvitesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$openedInvitesHash();

  @$internal
  @override
  $ProviderElement<Raw<Stream<String>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Raw<Stream<String>> create(Ref ref) {
    return openedInvites(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Raw<Stream<String>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Raw<Stream<String>>>(value),
    );
  }
}

String _$openedInvitesHash() => r'15721abd762d5590418388bc2673ee5425f5eec7';

// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'restore_approval_requests.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(restoreApprovalRequests)
final restoreApprovalRequestsProvider = RestoreApprovalRequestsProvider._();

final class RestoreApprovalRequestsProvider
    extends
        $FunctionalProvider<
          RestoreApprovalRequests,
          RestoreApprovalRequests,
          RestoreApprovalRequests
        >
    with $Provider<RestoreApprovalRequests> {
  RestoreApprovalRequestsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'restoreApprovalRequestsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$restoreApprovalRequestsHash();

  @$internal
  @override
  $ProviderElement<RestoreApprovalRequests> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  RestoreApprovalRequests create(Ref ref) {
    return restoreApprovalRequests(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RestoreApprovalRequests value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RestoreApprovalRequests>(value),
    );
  }
}

String _$restoreApprovalRequestsHash() =>
    r'7944a1b22dc4ace0454d9a9fc178e85472a9a39f';

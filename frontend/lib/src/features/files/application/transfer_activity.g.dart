// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'transfer_activity.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Active transfer jobs as activity pill rows, so the pill shows them next to
/// backups and syncs.

@ProviderFor(transferActivityJobs)
final transferActivityJobsProvider = TransferActivityJobsProvider._();

/// Active transfer jobs as activity pill rows, so the pill shows them next to
/// backups and syncs.

final class TransferActivityJobsProvider
    extends
        $FunctionalProvider<
          List<ActivityJob>,
          List<ActivityJob>,
          List<ActivityJob>
        >
    with $Provider<List<ActivityJob>> {
  /// Active transfer jobs as activity pill rows, so the pill shows them next to
  /// backups and syncs.
  TransferActivityJobsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'transferActivityJobsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$transferActivityJobsHash();

  @$internal
  @override
  $ProviderElement<List<ActivityJob>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<ActivityJob> create(Ref ref) {
    return transferActivityJobs(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ActivityJob> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ActivityJob>>(value),
    );
  }
}

String _$transferActivityJobsHash() =>
    r'b63b4bc497cc9f35c3d0b51b5ba80cc709932c25';

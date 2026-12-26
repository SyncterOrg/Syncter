// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'keep_running_jobs.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Tells the phone about the running job, so that it does not stop Syncter
/// halfway. Lives as long as somebody listens.

@ProviderFor(keepRunningJobs)
final keepRunningJobsProvider = KeepRunningJobsProvider._();

/// Tells the phone about the running job, so that it does not stop Syncter
/// halfway. Lives as long as somebody listens.

final class KeepRunningJobsProvider
    extends $FunctionalProvider<void, void, void>
    with $Provider<void> {
  /// Tells the phone about the running job, so that it does not stop Syncter
  /// halfway. Lives as long as somebody listens.
  KeepRunningJobsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'keepRunningJobsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$keepRunningJobsHash();

  @$internal
  @override
  $ProviderElement<void> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  void create(Ref ref) {
    return keepRunningJobs(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$keepRunningJobsHash() => r'b9e5e79029d859139069d13b75bc15db779b16e6';

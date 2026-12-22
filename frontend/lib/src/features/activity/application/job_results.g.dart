// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'job_results.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Reports the end of a background job.
///
/// The result appears as a toast over whatever screen is open, through the
/// app's root navigator. When the app is in the background it also posts an
/// OS notification with the same text.

@ProviderFor(JobResults)
final jobResultsProvider = JobResultsProvider._();

/// Reports the end of a background job.
///
/// The result appears as a toast over whatever screen is open, through the
/// app's root navigator. When the app is in the background it also posts an
/// OS notification with the same text.
final class JobResultsProvider extends $NotifierProvider<JobResults, int> {
  /// Reports the end of a background job.
  ///
  /// The result appears as a toast over whatever screen is open, through the
  /// app's root navigator. When the app is in the background it also posts an
  /// OS notification with the same text.
  JobResultsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'jobResultsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$jobResultsHash();

  @$internal
  @override
  JobResults create() => JobResults();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$jobResultsHash() => r'192e5782798138f0d87e392ca3caad07723853da';

/// Reports the end of a background job.
///
/// The result appears as a toast over whatever screen is open, through the
/// app's root navigator. When the app is in the background it also posts an
/// OS notification with the same text.

abstract class _$JobResults extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

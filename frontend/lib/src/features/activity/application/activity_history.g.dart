// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'activity_history.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Per-backup cutoffs set by Activity's Clear history. Entries older than the
/// stored timestamp are hidden on this device; versions are never deleted.

@ProviderFor(ActivityHistoryCuts)
final activityHistoryCutsProvider = ActivityHistoryCutsProvider._();

/// Per-backup cutoffs set by Activity's Clear history. Entries older than the
/// stored timestamp are hidden on this device; versions are never deleted.
final class ActivityHistoryCutsProvider
    extends $NotifierProvider<ActivityHistoryCuts, Map<String, DateTime>> {
  /// Per-backup cutoffs set by Activity's Clear history. Entries older than the
  /// stored timestamp are hidden on this device; versions are never deleted.
  ActivityHistoryCutsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activityHistoryCutsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activityHistoryCutsHash();

  @$internal
  @override
  ActivityHistoryCuts create() => ActivityHistoryCuts();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, DateTime> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, DateTime>>(value),
    );
  }
}

String _$activityHistoryCutsHash() =>
    r'a73aa4405da822a7f344c50573240df1a3d2db47';

/// Per-backup cutoffs set by Activity's Clear history. Entries older than the
/// stored timestamp are hidden on this device; versions are never deleted.

abstract class _$ActivityHistoryCuts extends $Notifier<Map<String, DateTime>> {
  Map<String, DateTime> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, DateTime>, Map<String, DateTime>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, DateTime>, Map<String, DateTime>>,
              Map<String, DateTime>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

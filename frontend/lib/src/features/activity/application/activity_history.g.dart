// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'activity_history.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How many rows a history [list] reads, newest first. "Show older" adds a
/// step. [list] is a backup ID, or [syncActivityList].

@ProviderFor(HistoryLimit)
final historyLimitProvider = HistoryLimitFamily._();

/// How many rows a history [list] reads, newest first. "Show older" adds a
/// step. [list] is a backup ID, or [syncActivityList].
final class HistoryLimitProvider extends $NotifierProvider<HistoryLimit, int> {
  /// How many rows a history [list] reads, newest first. "Show older" adds a
  /// step. [list] is a backup ID, or [syncActivityList].
  HistoryLimitProvider._({
    required HistoryLimitFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'historyLimitProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$historyLimitHash();

  @override
  String toString() {
    return r'historyLimitProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  HistoryLimit create() => HistoryLimit();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is HistoryLimitProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$historyLimitHash() => r'cc7d6ac4cd61916772a4c3668501583ffe6333c9';

/// How many rows a history [list] reads, newest first. "Show older" adds a
/// step. [list] is a backup ID, or [syncActivityList].

final class HistoryLimitFamily extends $Family
    with $ClassFamilyOverride<HistoryLimit, int, int, int, String> {
  HistoryLimitFamily._()
    : super(
        retry: null,
        name: r'historyLimitProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// How many rows a history [list] reads, newest first. "Show older" adds a
  /// step. [list] is a backup ID, or [syncActivityList].

  HistoryLimitProvider call(String list) =>
      HistoryLimitProvider._(argument: list, from: this);

  @override
  String toString() => r'historyLimitProvider';
}

/// How many rows a history [list] reads, newest first. "Show older" adds a
/// step. [list] is a backup ID, or [syncActivityList].

abstract class _$HistoryLimit extends $Notifier<int> {
  late final _$args = ref.$arg as String;
  String get list => _$args;

  int build(String list);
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
    return element.handleCreate(ref, () => build(_$args));
  }
}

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

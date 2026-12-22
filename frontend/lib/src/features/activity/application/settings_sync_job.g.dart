// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_sync_job.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Runs the account sync as a job ("Syncing settings") and reports its
/// result through [jobResultsProvider].

@ProviderFor(SettingsSyncJob)
final settingsSyncJobProvider = SettingsSyncJobProvider._();

/// Runs the account sync as a job ("Syncing settings") and reports its
/// result through [jobResultsProvider].
final class SettingsSyncJobProvider
    extends $NotifierProvider<SettingsSyncJob, bool> {
  /// Runs the account sync as a job ("Syncing settings") and reports its
  /// result through [jobResultsProvider].
  SettingsSyncJobProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'settingsSyncJobProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$settingsSyncJobHash();

  @$internal
  @override
  SettingsSyncJob create() => SettingsSyncJob();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$settingsSyncJobHash() => r'958684be3818c0f143b64a9279e47e3c4060d765';

/// Runs the account sync as a job ("Syncing settings") and reports its
/// result through [jobResultsProvider].

abstract class _$SettingsSyncJob extends $Notifier<bool> {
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

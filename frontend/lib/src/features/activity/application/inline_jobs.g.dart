// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'inline_jobs.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Activity job ids that a visible screen is currently drawing inline .
///
/// The shell hides these jobs from the job pill and its count until the user
/// leaves the screen that started them.

@ProviderFor(InlineActivityJobIds)
final inlineActivityJobIdsProvider = InlineActivityJobIdsProvider._();

/// Activity job ids that a visible screen is currently drawing inline .
///
/// The shell hides these jobs from the job pill and its count until the user
/// leaves the screen that started them.
final class InlineActivityJobIdsProvider
    extends $NotifierProvider<InlineActivityJobIds, Set<String>> {
  /// Activity job ids that a visible screen is currently drawing inline .
  ///
  /// The shell hides these jobs from the job pill and its count until the user
  /// leaves the screen that started them.
  InlineActivityJobIdsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inlineActivityJobIdsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$inlineActivityJobIdsHash();

  @$internal
  @override
  InlineActivityJobIds create() => InlineActivityJobIds();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$inlineActivityJobIdsHash() =>
    r'bd80505b9c4320a0db95bd3143de41b7b3cb6057';

/// Activity job ids that a visible screen is currently drawing inline .
///
/// The shell hides these jobs from the job pill and its count until the user
/// leaves the screen that started them.

abstract class _$InlineActivityJobIds extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

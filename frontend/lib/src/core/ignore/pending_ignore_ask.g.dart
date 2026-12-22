// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'pending_ignore_ask.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Shows the ask-once sheet for one backup or sync pair at a time. The sheet
/// cannot be dismissed: the returned future completes only
/// after [answer] is called.

@ProviderFor(PendingIgnoreAskController)
final pendingIgnoreAskControllerProvider =
    PendingIgnoreAskControllerProvider._();

/// Shows the ask-once sheet for one backup or sync pair at a time. The sheet
/// cannot be dismissed: the returned future completes only
/// after [answer] is called.
final class PendingIgnoreAskControllerProvider
    extends
        $NotifierProvider<PendingIgnoreAskController, PendingIgnoreAskState> {
  /// Shows the ask-once sheet for one backup or sync pair at a time. The sheet
  /// cannot be dismissed: the returned future completes only
  /// after [answer] is called.
  PendingIgnoreAskControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pendingIgnoreAskControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pendingIgnoreAskControllerHash();

  @$internal
  @override
  PendingIgnoreAskController create() => PendingIgnoreAskController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PendingIgnoreAskState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PendingIgnoreAskState>(value),
    );
  }
}

String _$pendingIgnoreAskControllerHash() =>
    r'97dafd34f33ef24c4661f303ecf5e94bb91acc0c';

/// Shows the ask-once sheet for one backup or sync pair at a time. The sheet
/// cannot be dismissed: the returned future completes only
/// after [answer] is called.

abstract class _$PendingIgnoreAskController
    extends $Notifier<PendingIgnoreAskState> {
  PendingIgnoreAskState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PendingIgnoreAskState, PendingIgnoreAskState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PendingIgnoreAskState, PendingIgnoreAskState>,
              PendingIgnoreAskState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'pending_sign_out_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether a sign-out is inside its five-second Undo window. Settings reads
/// this to show the signed-out state before `logout()` runs; the command
/// palette and Settings both drive the same window.

@ProviderFor(PendingSignOut)
final pendingSignOutProvider = PendingSignOutProvider._();

/// Whether a sign-out is inside its five-second Undo window. Settings reads
/// this to show the signed-out state before `logout()` runs; the command
/// palette and Settings both drive the same window.
final class PendingSignOutProvider
    extends $NotifierProvider<PendingSignOut, bool> {
  /// Whether a sign-out is inside its five-second Undo window. Settings reads
  /// this to show the signed-out state before `logout()` runs; the command
  /// palette and Settings both drive the same window.
  PendingSignOutProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pendingSignOutProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pendingSignOutHash();

  @$internal
  @override
  PendingSignOut create() => PendingSignOut();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$pendingSignOutHash() => r'2bd7ffcbf651c03dc503165b02ca9fe0c010f86f';

/// Whether a sign-out is inside its five-second Undo window. Settings reads
/// this to show the signed-out state before `logout()` runs; the command
/// palette and Settings both drive the same window.

abstract class _$PendingSignOut extends $Notifier<bool> {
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

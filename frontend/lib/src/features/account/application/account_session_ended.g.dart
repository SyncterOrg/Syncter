// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_session_ended.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Routes the app to first run once when the engine drops this device's keys
/// and session. Its value is true while the first-run screen owes the person
/// the "This session ended" notice.
///
/// Once the app is on first run, later answers of the same kind do nothing,
/// so a pass and a screen that fail together show the notice once.

@ProviderFor(AccountSessionEnded)
final accountSessionEndedProvider = AccountSessionEndedProvider._();

/// Routes the app to first run once when the engine drops this device's keys
/// and session. Its value is true while the first-run screen owes the person
/// the "This session ended" notice.
///
/// Once the app is on first run, later answers of the same kind do nothing,
/// so a pass and a screen that fail together show the notice once.
final class AccountSessionEndedProvider
    extends $NotifierProvider<AccountSessionEnded, bool> {
  /// Routes the app to first run once when the engine drops this device's keys
  /// and session. Its value is true while the first-run screen owes the person
  /// the "This session ended" notice.
  ///
  /// Once the app is on first run, later answers of the same kind do nothing,
  /// so a pass and a screen that fail together show the notice once.
  AccountSessionEndedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountSessionEndedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountSessionEndedHash();

  @$internal
  @override
  AccountSessionEnded create() => AccountSessionEnded();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$accountSessionEndedHash() =>
    r'2f76bd803ed28f1183caa0d71781efaf8f60143b';

/// Routes the app to first run once when the engine drops this device's keys
/// and session. Its value is true while the first-run screen owes the person
/// the "This session ended" notice.
///
/// Once the app is on first run, later answers of the same kind do nothing,
/// so a pass and a screen that fail together show the notice once.

abstract class _$AccountSessionEnded extends $Notifier<bool> {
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

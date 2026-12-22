// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_session_ended.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Follows the engine's word that this device's session is over.
///
/// With the keys still here ([EngineAccountStatus.sessionExpired]) the app
/// stays open: the account status is read again, and the app asks the person to
/// sign in. When the keys are gone as well, the app goes to first run once, and
/// the value is true while that screen owes the person the "This session ended"
/// notice.
///
/// Once the app is on first run, later answers of the same kind do nothing,
/// so a pass and a screen that fail together show the notice once.

@ProviderFor(AccountSessionEnded)
final accountSessionEndedProvider = AccountSessionEndedProvider._();

/// Follows the engine's word that this device's session is over.
///
/// With the keys still here ([EngineAccountStatus.sessionExpired]) the app
/// stays open: the account status is read again, and the app asks the person to
/// sign in. When the keys are gone as well, the app goes to first run once, and
/// the value is true while that screen owes the person the "This session ended"
/// notice.
///
/// Once the app is on first run, later answers of the same kind do nothing,
/// so a pass and a screen that fail together show the notice once.
final class AccountSessionEndedProvider
    extends $NotifierProvider<AccountSessionEnded, bool> {
  /// Follows the engine's word that this device's session is over.
  ///
  /// With the keys still here ([EngineAccountStatus.sessionExpired]) the app
  /// stays open: the account status is read again, and the app asks the person to
  /// sign in. When the keys are gone as well, the app goes to first run once, and
  /// the value is true while that screen owes the person the "This session ended"
  /// notice.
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
    r'177c8a72389629136c98fa6019f6e8e40c577032';

/// Follows the engine's word that this device's session is over.
///
/// With the keys still here ([EngineAccountStatus.sessionExpired]) the app
/// stays open: the account status is read again, and the app asks the person to
/// sign in. When the keys are gone as well, the app goes to first run once, and
/// the value is true while that screen owes the person the "This session ended"
/// notice.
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

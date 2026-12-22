// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'two_step_status_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The account's two-step methods. Read only while signed in; a two-step
/// change invalidates it.

@ProviderFor(accountTwoStepStatus)
final accountTwoStepStatusProvider = AccountTwoStepStatusProvider._();

/// The account's two-step methods. Read only while signed in; a two-step
/// change invalidates it.

final class AccountTwoStepStatusProvider
    extends
        $FunctionalProvider<
          AsyncValue<EngineTwoStepStatus>,
          EngineTwoStepStatus,
          FutureOr<EngineTwoStepStatus>
        >
    with
        $FutureModifier<EngineTwoStepStatus>,
        $FutureProvider<EngineTwoStepStatus> {
  /// The account's two-step methods. Read only while signed in; a two-step
  /// change invalidates it.
  AccountTwoStepStatusProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountTwoStepStatusProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountTwoStepStatusHash();

  @$internal
  @override
  $FutureProviderElement<EngineTwoStepStatus> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<EngineTwoStepStatus> create(Ref ref) {
    return accountTwoStepStatus(ref);
  }
}

String _$accountTwoStepStatusHash() =>
    r'54957e1eac549e31f3c4c054721d1b548c431bc9';

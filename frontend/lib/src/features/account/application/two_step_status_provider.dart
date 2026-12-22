import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/engine_account.dart';

part 'two_step_status_provider.g.dart';

/// The account's two-step methods. Read only while signed in; a two-step
/// change invalidates it.
@riverpod
Future<EngineTwoStepStatus> accountTwoStepStatus(Ref ref) {
  return ref.read(engineAccountProvider).twoStepStatus();
}

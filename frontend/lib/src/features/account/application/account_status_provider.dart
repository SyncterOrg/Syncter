import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/engine_account.dart';

part 'account_status_provider.g.dart';

/// The engine's account state for this device. Screens that depend on a
/// session read it; a sign-in or sign-out invalidates it.
@riverpod
Future<EngineAccountStatus> engineAccountStatus(Ref ref) {
  return ref.read(engineAccountProvider).status();
}

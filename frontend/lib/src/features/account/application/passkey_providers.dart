import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../auth/data/sync_client_service.dart';
import '../data/engine_account.dart';
import '../data/passkey_platform.dart';
import '../data/passkey_platform_base.dart';

part 'passkey_providers.g.dart';

/// The prompt this build can show. Tests replace it with a fake.
@Riverpod(keepAlive: true)
PasskeyPlatform passkeyPlatform(Ref ref) =>
    // ignore: riverpod_lint/only_use_keep_alive_inside_keep_alive, read once per call.
    createPasskeyPlatform(() => ref.read(syncServerUrlProvider.future));

/// The account's passkeys and security keys. Screens invalidate it after a
/// change.
@riverpod
Future<List<AccountPasskey>> accountPasskeys(Ref ref) {
  return ref.watch(engineAccountProvider).passkeyList();
}

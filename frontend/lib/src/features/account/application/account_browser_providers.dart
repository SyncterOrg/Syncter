import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/engine_account.dart';

part 'account_browser_providers.g.dart';

/// The browser sign-in methods the server offers. A list that cannot be
/// loaded is empty, so the sign-in screens show only the email form.
@riverpod
Future<List<String>> accountBrowserProviders(Ref ref) async {
  try {
    return await ref.read(engineAccountProvider).browserProviders();
  } on Object {
    return const [];
  }
}

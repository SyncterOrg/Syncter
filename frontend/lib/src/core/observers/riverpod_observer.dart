import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A [ProviderObserver] that logs every provider state change in debug mode.
///
/// Attach to the root [ProviderScope] during development to trace provider
/// lifecycle and state mutations:
///
/// ```dart
/// runApp(
///   ProviderScope(
///     observers: [SyncterRiverpodObserver()],
///     child: const MyApp(),
///   ),
/// );
/// ```
///
/// Debug builds only: main.dart attaches it under [kDebugMode], and
/// [_debugLog] checks it too, so profile and release builds pay nothing.
/// Secret-looking fields are masked: provider values include repository
/// configs (password, rclone config with access keys and tokens).
final class SyncterRiverpodObserver extends ProviderObserver {
  @override
  void didUpdateProvider(
    ProviderObserverContext context,
    Object? previousValue,
    Object? newValue,
  ) {
    final name = context.provider.name ?? '${context.provider.runtimeType}';
    _debugLog('[$name] $previousValue → $newValue');
  }

  @override
  void didDisposeProvider(ProviderObserverContext context) {
    final name = context.provider.name ?? '${context.provider.runtimeType}';
    _debugLog('[$name] disposed');
  }

  void _debugLog(String message) {
    if (!kDebugMode) return;
    debugPrint('[RiverpodObserver] ${redactSecrets(message)}');
  }

  static final _secretFields = RegExp(
    r'(\b\w*(?:password|secret|token|rcloneConfig|key)\w*: )([^,)]*)',
    caseSensitive: false,
  );
  static final _secretJsonValues = RegExp(
    r'("\w*(?:pass|secret|token|key|account)\w*"\s*:\s*)"[^"]*"',
    caseSensitive: false,
  );

  /// [message] with the values of secret-looking fields replaced by `***`.
  @visibleForTesting
  static String redactSecrets(String message) => message
      .replaceAllMapped(_secretJsonValues, (m) => '${m[1]}"***"')
      .replaceAllMapped(_secretFields, (m) => '${m[1]}***');
}

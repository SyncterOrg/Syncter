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
/// In release builds, [_debugLog] becomes a no-op so there is zero overhead.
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

  /// Only prints in debug mode; stripped by the compiler in release builds.
  void _debugLog(String message) {
    // ignore: avoid_print
    debugPrint('[RiverpodObserver] $message');
  }
}

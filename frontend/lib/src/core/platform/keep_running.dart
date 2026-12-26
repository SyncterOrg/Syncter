import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../platform_detection.dart';

part 'keep_running.g.dart';

@Riverpod(keepAlive: true)
KeepRunning keepRunning(Ref ref) => KeepRunning();

/// Asks a phone not to stop Syncter while a job runs. Android shows the job in a
/// notification and lets it go on in the background. An iPhone only keeps its
/// screen on, and gives a short time after the app is left.
class KeepRunning {
  static const _channel = MethodChannel('org.syncter/keep_running');

  bool _held = false;

  /// Whether the running job goes on after the person leaves the app.
  bool get held => _held;

  /// Names the running [work], or null when there is none.
  Future<void> set(String? work, {int? percent}) async {
    if (!isPhonePlatform()) return;
    try {
      _held =
          await _channel.invokeMethod<bool>('set', {
            'work': work,
            'percent': percent,
          }) ??
          false;
    } on Object catch (error) {
      // The job itself goes on for as long as the app is open.
      _held = false;
      debugPrint('[KeepRunning] not asked: ${error.runtimeType}');
    }
  }
}

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/engine_account.dart';

part 'account_pass_runner.g.dart';

/// Runs the engine's account pass at app start and on resume. One pass runs at
/// a time: a call made while one runs does nothing, so the start and resume
/// calls never stack.
class AccountPassRunner {
  AccountPassRunner(this._account);

  final EngineAccount _account;
  bool _running = false;

  bool get running => _running;

  /// Runs one pass. Returns false when a pass was already running. Errors are
  /// logged and not thrown: the next start or resume tries again.
  Future<bool> run() async {
    if (_running) return false;
    _running = true;
    try {
      await _account.pass();
    } on Object catch (error) {
      debugPrint('[AccountPassRunner] pass failed: ${error.runtimeType}');
    } finally {
      _running = false;
    }
    return true;
  }
}

@riverpod
AccountPassRunner accountPassRunner(Ref ref) {
  return AccountPassRunner(ref.read(engineAccountProvider));
}

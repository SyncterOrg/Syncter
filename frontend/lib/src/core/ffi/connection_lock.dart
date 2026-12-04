import 'dart:async';
import 'dart:collection';

/// Guards a connection that the whole app shares and that only one target
/// can hold at a time (the native side's connected repository).
///
/// Calls on the connected repository run concurrently. Connecting another
/// one waits until they finish, and calls queued behind that switch wait
/// for it (first come, first served). Without this, the dashboard visiting
/// another location between a screen's connect and its call made the call
/// run against the wrong repository ("wrong password", missing versions).
final class ConnectionLock {
  String? current;
  int _running = 0;
  bool _changing = false;
  final Queue<_Turn> _queue = Queue();

  static String keyFor(String remote, String path) => '$remote\u0000$path';

  bool isCurrent(String key) => current == key;

  /// Runs [call] while [key] stays connected; [connect] connects it.
  Future<T> use<T>(
    String key,
    Future<void> Function() connect,
    Future<T> Function() call,
  ) async {
    if (_queue.isEmpty && !_changing && current == key) {
      _running++;
    } else {
      final turn = _Turn.shared(key, connect);
      _queue.add(turn);
      _pump();
      await turn.done.future;
    }
    try {
      return await call();
    } finally {
      _running--;
      _pump();
    }
  }

  /// Runs [change] with no other call running; it returns the repository
  /// connected afterwards.
  Future<void> exclusive(Future<String?> Function() change) {
    final turn = _Turn.exclusive(change);
    _queue.add(turn);
    _pump();
    return turn.done.future;
  }

  void _pump() {
    while (_queue.isNotEmpty && !_changing) {
      final turn = _queue.first;
      if (turn.change == null && turn.key == current) {
        _queue.removeFirst();
        _running++;
        turn.done.complete();
        continue;
      }
      if (_running > 0) return;
      _queue.removeFirst();
      _changing = true;
      () async {
        try {
          if (turn.change != null) {
            current = await turn.change!();
          } else {
            await turn.connect!();
            current = turn.key;
            _running++;
          }
          turn.done.complete();
        } catch (error, stackTrace) {
          turn.done.completeError(error, stackTrace);
        } finally {
          _changing = false;
          _pump();
        }
      }();
      return;
    }
  }
}

final class _Turn {
  _Turn.shared(this.key, this.connect) : change = null;
  _Turn.exclusive(this.change) : key = null, connect = null;

  final String? key;
  final Future<void> Function()? connect;
  final Future<String?> Function()? change;
  final Completer<void> done = Completer<void>();
}

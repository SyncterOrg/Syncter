import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/widgets/tone/tone_toast.dart';
import '../../account/application/account_status_provider.dart';
import '../../account/data/engine_account.dart';

part 'pending_sign_out_provider.g.dart';

/// Whether a sign-out is inside its five-second Undo window. Settings reads
/// this to show the signed-out state before `logout()` runs; the command
/// palette and Settings both drive the same window.
@Riverpod(keepAlive: true)
class PendingSignOut extends _$PendingSignOut {
  @override
  bool build() => false;

  void markPending() {
    if (!ref.mounted || state) return;
    state = true;
  }

  void clear() {
    if (!ref.mounted || !state) return;
    state = false;
  }
}

/// Starts the shared sign-out: the UI shows the signed-out state at once,
/// `logout()` runs once when the five-second Undo toast expires, and Undo
/// restores the signed-in view without calling `logout()`.
///
/// Returns `false` when a sign-out is already in its undo window.
bool startPendingSignOut(
  BuildContext context, {
  required String logPrefix,
  void Function(Object error)? onError,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final pending = container.read(pendingSignOutProvider.notifier);
  if (container.read(pendingSignOutProvider)) return false;
  pending.markPending();

  // Keep the account status alive past the screen that triggered sign-out so
  // the commit still runs if the user leaves during the undo window.
  final keepAlive = container.listen(engineAccountStatusProvider, (_, _) {});
  var released = false;
  void release() {
    if (released) return;
    released = true;
    keepAlive.close();
  }

  unawaited(
    showUndoToast(
      context,
      message: 'Signed out',
      icon: 'log-out',
      duration: const Duration(seconds: 5),
      onCommit: () => unawaited(() async {
        try {
          if (container.read(pendingSignOutProvider)) {
            await container.read(engineAccountProvider).signOutThisDevice();
            container.invalidate(engineAccountStatusProvider);
          }
        } on Object catch (error) {
          pending.clear();
          release();
          debugPrint('[$logPrefix] logout failed: $error');
          onError?.call(error);
        } finally {
          pending.clear();
          release();
        }
      }()),
      onUndo: () {
        pending.clear();
        release();
      },
    ),
  );
  return true;
}

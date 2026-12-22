import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/drive_environment.dart';
import '../data/drive_service.dart';
import '../domain/drive_desktop.dart';
import '../domain/drive_models.dart';

part 'drive_controller.g.dart';

/// What the Settings → Drive section shows. Holds no password.
class DriveState {
  const DriveState({
    required this.status,
    this.windowsLimit,
    this.fixResult,
    this.busy = false,
    this.error,
  });

  final DriveStatus status;

  /// Set on Windows only.
  final DriveWindowsLimit? windowsLimit;

  /// Result of the last "Fix the limit" press, until the next press.
  final DriveFixResult? fixResult;
  final bool busy;

  /// Short message for the last failed action.
  final String? error;

  DriveState copyWith({
    DriveStatus? status,
    DriveWindowsLimit? windowsLimit,
    DriveFixResult? fixResult,
    bool? busy,
    String? error,
    bool clearError = false,
  }) {
    return DriveState(
      status: status ?? this.status,
      windowsLimit: windowsLimit ?? this.windowsLimit,
      fixResult: fixResult ?? this.fixResult,
      busy: busy ?? this.busy,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

@riverpod
DriveService driveService(Ref ref) => const EngineDriveService();

@riverpod
DriveDesktop driveDesktop(Ref ref) {
  if (kIsWeb) return DriveDesktop.none;
  return driveDesktopFor(
    defaultTargetPlatform,
    desktopEnvironment: readEnvironment('XDG_CURRENT_DESKTOP'),
  );
}

@riverpod
class DriveController extends _$DriveController {
  static const _waitingCheck = Duration(seconds: 3);

  bool _busy = false;
  Timer? _waitingTimer;

  DriveService get _service => ref.read(driveServiceProvider);

  @override
  Future<DriveState> build() async {
    ref.onDispose(() => _waitingTimer?.cancel());
    listenSelf((_, next) => _watchWaiting(next.value?.status));
    final status = await _service.status();
    final limit = ref.read(driveDesktopProvider) == DriveDesktop.windows
        ? await _service.windowsLimit()
        : null;
    return DriveState(status: status, windowsLimit: limit);
  }

  /// The engine starts the drive on its own a moment after the app starts, and
  /// when another Syncter process ends. Nothing announces it, so a drive that
  /// waits is asked again while it is on screen.
  void _watchWaiting(DriveStatus? status) {
    _waitingTimer?.cancel();
    if (status == null || !status.waiting) return;
    _waitingTimer = Timer(_waitingCheck, () => unawaited(_checkWaiting()));
  }

  Future<void> _checkWaiting() async {
    final current = state.value;
    if (_busy || current == null) return;
    final status = await _statusNow(current.status);
    if (!ref.mounted || _busy) return;
    state = AsyncData((state.value ?? current).copyWith(status: status));
  }

  /// The drive as it is now, or [last] when the engine cannot say.
  Future<DriveStatus> _statusNow(DriveStatus last) async {
    try {
      return await _service.status();
    } on Object catch (e) {
      debugPrint('[DriveController] status ${e.runtimeType}');
      return last;
    }
  }

  /// Turns the drive on or off.
  Future<void> setEnabled(bool on) => _run((current) async {
    final status = on ? await _service.start() : await _service.stop();
    return current.copyWith(status: status);
  });

  /// Adds the drive to Finder, Explorer or the file manager.
  Future<void> open() => _run((current) async {
    await _service.mount();
    return current;
  });

  /// Runs the Windows limit fix (asks for an administrator).
  Future<void> fixWindowsLimit() => _run((current) async {
    final result = await _service.windowsLimitFix();
    final limit = await _service.windowsLimit();
    return current.copyWith(windowsLimit: limit, fixResult: result);
  });

  /// Saves the drive name. Returns null when saved, else the message for the
  /// sheet to show. The state keeps the name the engine saved.
  Future<String?> rename(String name) async {
    final current = state.value;
    if (_busy || current == null) return driveErrorMessage('');
    _busy = true;
    try {
      final status = await _service.rename(name);
      state = AsyncData((state.value ?? current).copyWith(status: status));
      return null;
    } on DriveException catch (e) {
      debugPrint('[DriveController] rename ${e.code}');
      return driveErrorMessage(e.code);
    } catch (e) {
      debugPrint('[DriveController] rename ${e.runtimeType}');
      return driveErrorMessage('');
    } finally {
      _busy = false;
    }
  }

  /// Text for the copy button. On Linux desktops other than GNOME and KDE the
  /// engine returns the address with the password, which the caller copies
  /// and drops; it never enters state.
  Future<String?> addressToCopy() async {
    final current = state.value;
    if (current == null) return null;
    if (ref.read(driveDesktopProvider) != DriveDesktop.linuxOther) {
      return current.status.address;
    }
    try {
      return (await _service.mount()).address;
    } on DriveException catch (e) {
      debugPrint('[DriveController] copy failed: ${e.code}');
      state = AsyncData(current.copyWith(error: driveErrorMessage(e.code)));
      return null;
    }
  }

  Future<void> _run(
    Future<DriveState> Function(DriveState current) action,
  ) async {
    final current = state.value;
    if (_busy || current == null) return;
    _busy = true;
    state = AsyncData(current.copyWith(busy: true, clearError: true));
    try {
      final next = await action(current);
      if (!ref.mounted) return;
      state = AsyncData(next.copyWith(busy: false));
    } on Object catch (e) {
      final code = e is DriveException ? e.code : '';
      debugPrint('[DriveController] ${code.isEmpty ? e.runtimeType : code}');
      // A start that fails can still leave the drive turned on.
      final status = await _statusNow(current.status);
      if (!ref.mounted) return;
      state = AsyncData(
        current.copyWith(
          status: status,
          busy: false,
          error: driveErrorMessage(code),
        ),
      );
    } finally {
      _busy = false;
    }
  }
}

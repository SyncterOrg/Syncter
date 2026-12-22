import 'package:flutter/foundation.dart';

import 'tray_menu_model.dart';

/// The app window as the shell sees it. Tests use a fake; the app uses
/// the native implementation in desktop_native_io.dart.
abstract interface class DesktopWindowPort {
  bool get isVisible;

  /// Set by the shell. Called when the user asks to close the window; the port
  /// has already cancelled the native close.
  set onCloseRequested(void Function()? handler);

  /// Set by the shell. Called with the arguments of a second launch.
  set onSecondInstance(void Function(List<String> arguments)? handler);

  /// Shows and focuses the window.
  void show();
  void hide();
  void minimize();
  void setTaskbarVisible(bool visible);

  /// macOS only: the Dock icon follows the window, so a hidden app has none.
  void setDockIconVisible(bool visible);

  void dispose();
}

/// The tray icon and its menu. Tests use a fake; the app uses
/// the native implementation in desktop_native_io.dart.
abstract interface class DesktopTrayPort {
  bool get isSupported;

  /// Set by the shell. Called on a primary click on the icon.
  set onPrimaryClick(VoidCallback? handler);

  Future<void> show(String iconPath);
  Future<void> setToolTip(String text);
  Future<void> setTitle(String? text);
  Future<void> setMenu(
    List<TrayMenuEntry> entries,
    void Function(TrayActionKind action, String? targetId) onAction,
  );

  /// Relabels the two status rows without rebuilding the menu.
  Future<void> setStatusLabels(String status, String detail);
  Future<void> destroy();
}

/// Login-item registration. [isEnabled] is null where the OS does not say.
abstract interface class LoginItemPort {
  bool get isSupported;
  void configure(String executablePath, List<String> arguments);
  bool? get isEnabled;
  bool enable();
  bool disable();
}

/// Used where the app has no desktop window (web, mobile).
final class NoopDesktopWindowPort implements DesktopWindowPort {
  const NoopDesktopWindowPort();

  @override
  bool get isVisible => false;
  @override
  set onCloseRequested(void Function()? handler) {}
  @override
  set onSecondInstance(void Function(List<String>)? handler) {}
  @override
  void show() {}
  @override
  void hide() {}
  @override
  void minimize() {}
  @override
  void setTaskbarVisible(bool visible) {}
  @override
  void setDockIconVisible(bool visible) {}
  @override
  void dispose() {}
}

/// Used where the platform has no tray (web).
final class NoopDesktopTrayPort implements DesktopTrayPort {
  const NoopDesktopTrayPort();

  @override
  bool get isSupported => false;
  @override
  set onPrimaryClick(VoidCallback? handler) {}
  @override
  Future<void> show(String iconPath) async {}
  @override
  Future<void> setToolTip(String text) async {}
  @override
  Future<void> setTitle(String? text) async {}
  @override
  Future<void> setMenu(
    List<TrayMenuEntry> entries,
    void Function(TrayActionKind action, String? targetId) onAction,
  ) async {}
  @override
  Future<void> setStatusLabels(String status, String detail) async {}
  @override
  Future<void> destroy() async {}
}

/// Used where the platform has no login items (web).
final class NoopLoginItemPort implements LoginItemPort {
  const NoopLoginItemPort();

  @override
  bool get isSupported => false;
  @override
  void configure(String executablePath, List<String> arguments) {}
  @override
  bool? get isEnabled => null;
  @override
  bool enable() => false;
  @override
  bool disable() => false;
}

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:nativeapi/nativeapi.dart' as native;
import 'package:tray_manager/tray_manager.dart' show ImageAsset;

import 'desktop_ports.dart';
import 'tray_menu_model.dart';

/// The window the app opened, or a no-op port where there is none.
DesktopWindowPort createNativeWindowPort() {
  final window = native.WindowManager.instance.getCurrent();
  if (window == null) return const NoopDesktopWindowPort();
  return NativeDesktopWindowPort(window);
}

DesktopTrayPort createNativeTrayPort() => NativeDesktopTrayPort();

String nativeExecutablePath() => Platform.resolvedExecutable;

/// Where the build put the syncter program, or null when it is not there.
String? nativeCommandLineToolPath() {
  final folder = File(Platform.resolvedExecutable).parent;
  final path = switch (Platform.operatingSystem) {
    'macos' => '${folder.parent.path}/Helpers/syncter',
    'linux' => '${folder.path}/bin/syncter',
    'windows' => '${folder.path}\\bin\\syncter.exe',
    _ => null,
  };
  return path != null && File(path).existsSync() ? path : null;
}

/// Claims the single-instance lock. False means another instance owns it.
bool nativeClaimSingleInstance(String identifier, List<String> arguments) {
  return native.Application.instance.requestSingleInstanceLock(
    identifier,
    arguments,
  );
}

void nativeExitProcess() => exit(0);

bool nativeStartedAtLoginEnvironment() =>
    Platform.environment['SYNCTER_STARTED_AT_LOGIN'] == '1';

LoginItemPort createNativeLoginItemPort() => NativeLoginItemPort();

final class NativeDesktopWindowPort implements DesktopWindowPort {
  NativeDesktopWindowPort(this._window) {
    _windowListener = _window.addListener(_onWindowEvent);
    _appListener = native.Application.instance.addListener(_onAppEvent);
  }

  final native.Window _window;
  native.ListenerId? _windowListener;
  native.ListenerId? _appListener;
  void Function()? _onCloseRequested;
  void Function(List<String>)? _onSecondInstance;

  @override
  bool get isVisible => _window.isVisible;

  @override
  set onCloseRequested(void Function()? handler) => _onCloseRequested = handler;

  @override
  set onSecondInstance(void Function(List<String>)? handler) =>
      _onSecondInstance = handler;

  void _onWindowEvent(native.WindowEvent event) {
    if (event is! native.WindowCloseRequestedEvent) return;
    // The shell decides between hiding and quitting; the close never
    // happens here.
    event.request.cancel();
    _onCloseRequested?.call();
  }

  void _onAppEvent(native.ApplicationEvent event) {
    if (event is native.ApplicationSecondInstanceEvent) {
      _onSecondInstance?.call(event.arguments);
    }
  }

  @override
  void show() {
    _window.show();
    _window.focus();
  }

  @override
  void hide() => _window.hide();

  @override
  void minimize() => _window.minimize();

  @override
  void setTaskbarVisible(bool visible) => _window.isVisibleInTaskbar = visible;

  @override
  void setDockIconVisible(bool visible) {
    if (!Platform.isMacOS) return;
    native.Application.instance.setDockIconVisible(visible);
  }

  @override
  void dispose() {
    final windowListener = _windowListener;
    if (windowListener != null) _window.removeListener(windowListener);
    final appListener = _appListener;
    if (appListener != null) {
      native.Application.instance.removeListener(appListener);
    }
  }
}

final class NativeDesktopTrayPort implements DesktopTrayPort {
  native.TrayIcon? _icon;
  native.Menu? _menu;
  native.MenuItem? _statusItem;
  native.MenuItem? _detailItem;
  VoidCallback? _onPrimaryClick;

  @override
  bool get isSupported => native.TrayManager.instance.isSupported();

  @override
  set onPrimaryClick(VoidCallback? handler) => _onPrimaryClick = handler;

  @override
  Future<void> show(String iconPath) async {
    if (_icon != null) return;
    final image = ImageAsset.fromAsset(iconPath);
    final icon = native.TrayIcon.create();
    if (icon == null) throw StateError('The tray icon could not be created.');
    if (image == null) {
      icon.dispose();
      throw ArgumentError.value(
        iconPath,
        'iconPath',
        'Unable to load tray icon',
      );
    }
    icon.icon = image;
    icon.setTooltip('Syncter');
    // Right click opens the menu and the primary click opens the window.
    // Linux panels draw the menu themselves, so their trigger stays as is.
    if (!Platform.isLinux) {
      icon.setContextMenuTrigger(native.ContextMenuTrigger.rightClicked);
    }
    icon.addListener((event) {
      if (event is native.TrayIconClickedEvent) _onPrimaryClick?.call();
    });
    icon.setVisible(true);
    _icon = icon;
  }

  @override
  Future<void> setToolTip(String text) async => _icon?.setTooltip(text);

  @override
  Future<void> setTitle(String? text) async {
    if (!Platform.isMacOS) return;
    _icon?.setTitle(text ?? '');
  }

  @override
  Future<void> setMenu(
    List<TrayMenuEntry> entries,
    void Function(TrayActionKind action, String? targetId) onAction,
  ) async {
    final icon = _icon;
    if (icon == null) return;
    final menu = native.Menu.create();
    if (menu == null) return;
    _statusItem = null;
    _detailItem = null;
    for (final entry in entries) {
      if (entry.isSeparator) {
        menu.addSeparator();
        continue;
      }
      final item = native.MenuItem.createWithLabelAndType(
        entry.label,
        native.MenuItemType.normal,
      );
      if (item == null) continue;
      if (entry.key == 'status') _statusItem = item;
      if (entry.key == 'detail') _detailItem = item;
      final action = entry.action;
      item.isEnabled = action != null;
      if (action != null) {
        final targetId = entry.targetId;
        item.addListener((event) {
          if (event is native.MenuItemClickedEvent) {
            onAction(action, targetId);
          }
        });
      }
      menu.addItem(item);
    }
    icon.setContextMenu(menu);
    _menu?.dispose();
    _menu = menu;
  }

  @override
  Future<void> setStatusLabels(String status, String detail) async {
    _statusItem?.label = status;
    _detailItem?.label = detail;
  }

  @override
  Future<void> destroy() async {
    _icon?.setVisible(false);
    _icon?.dispose();
    _icon = null;
    _menu?.dispose();
    _menu = null;
    _statusItem = null;
    _detailItem = null;
  }
}

/// Launch-at-login through nativeapi's `LaunchAtLogin`, which
/// launch_at_startup re-exports.
final class NativeLoginItemPort implements LoginItemPort {
  NativeLoginItemPort({
    this.identifier = 'org.syncter.app',
    this.displayName = 'Syncter',
  });

  final String identifier;
  final String displayName;
  LaunchAtLogin? _item;

  @override
  bool get isSupported => !kIsWeb && LaunchAtLogin.isSupported();

  @override
  void configure(String executablePath, List<String> arguments) {
    if (!isSupported) return;
    final item = LaunchAtLogin.createWithIdAndDisplayName(
      identifier,
      displayName,
    );
    item?.setProgram(executablePath, arguments);
    _item = item;
  }

  @override
  bool? get isEnabled => _item?.isEnabled;

  @override
  bool enable() => _item?.enable() ?? false;

  @override
  bool disable() => _item?.disable() ?? false;
}

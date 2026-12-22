import 'desktop_ports.dart';

// Web builds have no native window, tray or login item.
DesktopWindowPort createNativeWindowPort() => const NoopDesktopWindowPort();

DesktopTrayPort createNativeTrayPort() => const NoopDesktopTrayPort();

LoginItemPort createNativeLoginItemPort() => const NoopLoginItemPort();

String nativeExecutablePath() => '';

String? nativeCommandLineToolPath() => null;

bool nativeStartedAtLoginEnvironment() => false;

bool nativeClaimSingleInstance(String identifier, List<String> arguments) =>
    true;

void nativeExitProcess() {}

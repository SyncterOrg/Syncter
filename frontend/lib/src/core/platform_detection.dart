import 'package:flutter/foundation.dart';

/// Whether the current runtime is a native desktop platform (not web, not
/// mobile).
///
/// Returns `true` on Linux, macOS, and Windows; `false` on web, Android,
/// and iOS.
bool isDesktopPlatform() {
  if (kIsWeb) return false;
  switch (defaultTargetPlatform) {
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
      return true;
    default:
      return false;
  }
}

/// Whether this is the Android or iPhone app (not the web app on a phone).
bool isPhonePlatform() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Whether the window manager should use a virtual window frame
/// ([VirtualWindowFrame]) to support non-native window dragging.
///
/// Currently required on Windows where the native title bar is hidden.
bool usesVirtualWindowFrame() {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.windows;
}

/// Whether the window manager should use a [DragToResizeArea] wrapper so
/// the user can resize the window by dragging edges.
///
/// Required on Linux where the window manager may not provide automatic
/// edge resizing when the title bar is hidden.
bool usesLinuxResizeFrame() {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.linux;
}

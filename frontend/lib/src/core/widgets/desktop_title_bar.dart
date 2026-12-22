import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';

import '../theme/app_theme.dart';
import 'app_icons.dart';

/// Height of the custom desktop title bar (DS-5: hairline at y 44).
const double kDesktopTitleBarHeight = 45.0;

/// The app's one window. Null when no native window exists, as in widget tests.
Window? _currentWindow() => WindowManager.instance.getCurrent();

/// Custom desktop title bar with Screen tone chrome — canvas, one hairline,
/// the Syncter mark + tracked wordmark, the ⌘P palette hint and
/// platform-aware window controls.
///
/// - **macOS:** traffic-light dots (close / minimize / maximize) on the left.
/// - **Windows / Linux:** compact window buttons on the right.
/// - **Center:** `DragToMoveArea` — double-tap toggles maximize.
/// - **Background:** canvas with a single hairline bottom border. No glass,
///   gradients or elevated surfaces.
///
/// This widget replaces the native window frame on desktop and is injected
/// at the `MaterialApp.builder` level so every route gets framed.
class DesktopTitleBar extends StatefulWidget {
  const DesktopTitleBar({super.key});

  @override
  State<DesktopTitleBar> createState() => _DesktopTitleBarState();
}

class _DesktopTitleBarState extends State<DesktopTitleBar> {
  bool _isMaximized = false;
  Window? _window;
  ListenerId? _listenerId;

  @override
  void initState() {
    super.initState();
    _window = _currentWindow();
    _listenerId = _window?.addListener(_onWindowEvent);
    _isMaximized = _window?.isMaximized ?? false;
  }

  @override
  void dispose() {
    final listenerId = _listenerId;
    if (listenerId != null) _window?.removeListener(listenerId);
    super.dispose();
  }

  // Restore covers unmaximize, so the state is read back from the window.
  void _onWindowEvent(WindowEvent event) {
    if (event is! WindowMaximizedEvent && event is! WindowRestoredEvent) {
      return;
    }
    if (!mounted) return;
    setState(() => _isMaximized = _window?.isMaximized ?? false);
  }

  void _toggleMaximize() {
    final window = _window;
    if (window == null) return;
    if (_isMaximized) {
      window.unmaximize();
    } else {
      window.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final isMacOS = Theme.of(context).platform == TargetPlatform.macOS;

    return Material(
      color: mono.canvas,
      child: Container(
        height: kDesktopTitleBarHeight,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: mono.line)),
        ),
        child: isMacOS
            ? _MacTitleBarLayout(
                isMaximized: _isMaximized,
                onToggleMaximize: _toggleMaximize,
              )
            : _WinTitleBarLayout(
                isMaximized: _isMaximized,
                onToggleMaximize: _toggleMaximize,
              ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// macOS layout
// ═══════════════════════════════════════════════════════════════════════════════

class _MacTitleBarLayout extends StatelessWidget {
  const _MacTitleBarLayout({
    required this.isMaximized,
    required this.onToggleMaximize,
  });

  final bool isMaximized;
  final VoidCallback onToggleMaximize;

  @override
  Widget build(BuildContext context) {
    final faint = context.mono.faint;
    return Row(
      children: [
        // Native spacing: 12 px dots, 8 px gaps, first dot ~14 px from the edge.
        const SizedBox(width: 12),
        _MacDot(
          label: 'Close window',
          color: faint,
          onPressed: () => _currentWindow()?.close(),
        ),
        _MacDot(
          label: 'Minimize window',
          color: faint,
          onPressed: () => _currentWindow()?.minimize(),
        ),
        _MacDot(
          label: isMaximized ? 'Restore window' : 'Maximize window',
          color: faint,
          onPressed: onToggleMaximize,
        ),
        // Branding — drag-to-move.
        Expanded(child: _DragBranding(onDoubleTap: onToggleMaximize)),
        const _CommandPaletteHint(),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Windows / Linux layout
// ═══════════════════════════════════════════════════════════════════════════════

class _WinTitleBarLayout extends StatelessWidget {
  const _WinTitleBarLayout({
    required this.isMaximized,
    required this.onToggleMaximize,
  });

  final bool isMaximized;
  final VoidCallback onToggleMaximize;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // Branding — drag-to-move.
        Expanded(child: _DragBranding(onDoubleTap: onToggleMaximize)),
        const _CommandPaletteHint(),
        // Window buttons.
        _WinButton(
          label: 'Minimize window',
          glyph: 'minus',
          onPressed: () => _currentWindow()?.minimize(),
        ),
        _WinButton(
          label: isMaximized ? 'Restore window' : 'Maximize window',
          glyph: isMaximized ? 'copy' : 'square',
          onPressed: onToggleMaximize,
        ),
        _WinButton(
          label: 'Close window',
          glyph: 'x',
          onPressed: () => _currentWindow()?.close(),
          isClose: true,
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Shared sub-widgets
// ═══════════════════════════════════════════════════════════════════════════════

/// macOS traffic-light dot with the whole title-bar cell as its hit area.
class _MacDot extends StatelessWidget {
  const _MacDot({
    required this.label,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: SizedBox(
          width: 20,
          height: kDesktopTitleBarHeight,
          child: InkWell(
            onTap: onPressed,
            child: Center(
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Windows / Linux window control button.
class _WinButton extends StatelessWidget {
  const _WinButton({
    required this.label,
    required this.glyph,
    required this.onPressed,
    this.isClose = false,
  });

  final String label;
  final String glyph;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;

    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: SizedBox(
          width: 46,
          height: kDesktopTitleBarHeight,
          child: InkWell(
            onTap: onPressed,
            hoverColor: isClose
                ? Theme.of(context).colorScheme.error.withValues(alpha: 0.16)
                : mono.ink.withValues(alpha: 0.06),
            child: Center(
              child: QuietGlyph(
                glyph,
                size: 16,
                color: isClose ? mono.ink : mono.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Drag-to-move area wrapping the wordmark, with double-tap support.
class _DragBranding extends StatelessWidget {
  const _DragBranding({required this.onDoubleTap});

  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onDoubleTap: onDoubleTap,
      child: DragToMoveArea(
        child: Padding(
          padding: const EdgeInsets.only(left: 26),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SvgPicture.asset(
                'assets/brand/syncter-logo.svg',
                width: 13,
                height: 13,
                colorFilter: ColorFilter.mode(
                  context.mono.ink,
                  BlendMode.srcIn,
                ),
              ),
              const SizedBox(width: 9),
              Text(
                'SYNCTER',
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 10,
                  height: 14 / 10,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w400,
                  color: mono.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A quiet text hint showing "⌘P" (macOS) or "Ctrl+P" (other desktop) for the
/// command-palette shortcut.
class _CommandPaletteHint extends StatelessWidget {
  const _CommandPaletteHint();

  @override
  Widget build(BuildContext context) {
    final isMacOS = Theme.of(context).platform == TargetPlatform.macOS;
    final label = isMacOS ? '\u{2318}P' : 'Ctrl+P';

    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'JetBrains Mono',
          fontSize: 11,
          height: 16 / 11,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
          color: context.mono.muted,
        ),
      ),
    );
  }
}

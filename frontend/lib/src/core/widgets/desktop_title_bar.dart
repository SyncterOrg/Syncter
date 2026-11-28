import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app_icons.dart';
import 'quiet_ui.dart';

/// Height of the custom desktop title bar (compact 38px).
const double kDesktopTitleBarHeight = 38.0;

/// Custom desktop title bar with quiet chrome — canvas, one hairline, the
/// Syncter mark + tracked wordmark, and platform-aware window controls.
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

class _DesktopTitleBarState extends State<DesktopTitleBar> with WindowListener {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _syncWindowState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    if (!mounted) return;
    setState(() => _isMaximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (!mounted) return;
    setState(() => _isMaximized = false);
  }

  Future<void> _syncWindowState() async {
    final isMaximized = await windowManager.isMaximized();
    if (!mounted) return;
    setState(() => _isMaximized = isMaximized);
  }

  Future<void> _toggleMaximize() async {
    if (_isMaximized) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMacOS = Theme.of(context).platform == TargetPlatform.macOS;

    return Material(
      color: context.quietCanvas,
      child: Container(
        height: kDesktopTitleBarHeight,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.quietHair)),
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
    return Row(
      children: [
        // Native spacing: 12 px dots, 8 px gaps, first dot ~14 px from the edge.
        const SizedBox(width: 10),
        _MacDot(
          label: 'Close window',
          color: _trafficLightRed,
          onPressed: () => windowManager.close(),
        ),
        _MacDot(
          label: 'Minimize window',
          color: _trafficLightOrange,
          onPressed: () => windowManager.minimize(),
        ),
        _MacDot(
          label: isMaximized ? 'Restore window' : 'Maximize window',
          color: _trafficLightGreen,
          onPressed: onToggleMaximize,
        ),
        // Branding — drag-to-move.
        Expanded(child: _DragBranding(onDoubleTap: onToggleMaximize)),
        const _CommandPaletteHint(),
        const SizedBox(width: 12),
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
          onPressed: () => windowManager.minimize(),
        ),
        _WinButton(
          label: isMaximized ? 'Restore window' : 'Maximize window',
          glyph: isMaximized ? 'copy' : 'square',
          onPressed: onToggleMaximize,
        ),
        _WinButton(
          label: 'Close window',
          glyph: 'x',
          onPressed: () => windowManager.close(),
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
    final colorScheme = Theme.of(context).colorScheme;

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
                ? colorScheme.error.withValues(alpha: 0.16)
                : colorScheme.onSurface.withValues(alpha: 0.06),
            child: Center(
              child: QuietIcon(
                glyph,
                size: 16,
                color: isClose
                    ? colorScheme.onSurface
                    : colorScheme.onSurface.withValues(alpha: 0.72),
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
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onDoubleTap: onDoubleTap,
      child: DragToMoveArea(
        child: const Padding(
          padding: EdgeInsets.only(left: 14),
          child: QuietWordmark(),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Traffic-light color helpers — macOS system colours. Window controls are
// platform chrome, so close, minimize and zoom must stay distinguishable.
// ═══════════════════════════════════════════════════════════════════════════════

const _trafficLightRed = Color(0xFFFF5F57);

const _trafficLightOrange = Color(0xFFFEBC2E);

const _trafficLightGreen = Color(0xFF28C840);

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
        style: context.quietHint.copyWith(
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

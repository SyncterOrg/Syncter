import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';

import '../theme/app_theme.dart';

/// Height of the custom desktop title bar (compact 38px).
const double kDesktopTitleBarHeight = 38.0;

/// Custom desktop title bar with the Syncter Midnight design — near-black
/// canvas (dark) or warm off-white (light) with the SVG wordmark + "SYNCER"
/// label, and platform-aware window controls.
///
/// - **macOS:** traffic-light dots (close / minimize / maximize) on the left.
/// - **Windows / Linux:** compact window buttons on the right.
/// - **Center:** `DragToMoveArea` — double-tap toggles maximize.
/// - **Background:** `surface` with backdrop blur when `glassBlurSigma > 0`,
///   solid `surface` otherwise. Bottom border at `borderOpacity`.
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
    final appTheme = context.appTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final useGlass = appTheme.glassBlurSigma > 0;

    return Material(
      color: Colors.transparent,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: colorScheme.outlineVariant.withValues(
                alpha: appTheme.borderOpacity,
              ),
            ),
          ),
        ),
        child: ClipRect(
          child: SizedBox(
            height: kDesktopTitleBarHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background layer — glass blur or solid surface.
                if (useGlass)
                  BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: appTheme.glassBlurSigma,
                      sigmaY: appTheme.glassBlurSigma,
                    ),
                    child: Container(color: colorScheme.surface),
                  )
                else
                  Container(color: colorScheme.surface),

                // Foreground content.
                if (isMacOS)
                  _MacTitleBarLayout(
                    isMaximized: _isMaximized,
                    onToggleMaximize: _toggleMaximize,
                  )
                else
                  _WinTitleBarLayout(
                    isMaximized: _isMaximized,
                    onToggleMaximize: _toggleMaximize,
                  ),
              ],
            ),
          ),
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
        // Traffic-light buttons — hit areas provide their own padding.
        _MacDot(
          label: 'Close window',
          color: _trafficLightRed(context),
          onPressed: () => windowManager.close(),
        ),
        _MacDot(
          label: 'Minimize window',
          color: _trafficLightOrange(context),
          onPressed: () => windowManager.minimize(),
        ),
        _MacDot(
          label: isMaximized ? 'Restore window' : 'Maximize window',
          color: _trafficLightGreen(context),
          onPressed: onToggleMaximize,
        ),
        // Branding — drag-to-move.
        Expanded(child: _DragBranding(onDoubleTap: onToggleMaximize)),
        _CommandPaletteHint(),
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
        _CommandPaletteHint(),
        // Window buttons.
        _WinButton(
          label: 'Minimize window',
          icon: Icons.minimize,
          onPressed: () => windowManager.minimize(),
        ),
        _WinButton(
          label: isMaximized ? 'Restore window' : 'Maximize window',
          icon: isMaximized ? Icons.filter_none : Icons.crop_square,
          onPressed: onToggleMaximize,
        ),
        _WinButton(
          label: 'Close window',
          icon: Icons.close,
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
          width: 44,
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
    required this.icon,
    required this.onPressed,
    this.isClose = false,
  });

  final String label;
  final IconData icon;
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
              child: Icon(
                icon,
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

/// App branding: the SVG mark + "SYNCTER" wordmark.
///
/// The mark is a vector "S" with two horizontal sync arrows — see DESIGN.md.
/// On dark canvas the mark is rendered in primary (white); on light canvas
/// the mark is rendered in the primary which is near-black. Both render
/// correctly because the SVG ships in pure black and we tint it at runtime.
class _AppBranding extends StatelessWidget {
  const _AppBranding();

  static const _logoAsset = 'assets/brand/syncter-logo.svg';

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // Monochrome mark: ink on canvas. White on dark, black on light.
    final markColor = colorScheme.primary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 18,
          height: 18,
          child: SvgPicture.asset(
            _logoAsset,
            colorFilter: ColorFilter.mode(markColor, BlendMode.srcIn),
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          'SYNCTER',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            fontWeight: FontWeight.w500,
            letterSpacing: 1.04,
            color: colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

/// Drag-to-move area wrapping the app branding, with double-tap support.
class _DragBranding extends StatelessWidget {
  const _DragBranding({required this.onDoubleTap});

  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onDoubleTap: onDoubleTap,
      child: DragToMoveArea(
        child: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: _AppBranding(),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Traffic-light color helpers — monochrome: white on dark canvas,
// black-muted on light canvas.
// ═══════════════════════════════════════════════════════════════════════════════

Color _trafficLightRed(BuildContext context) {
  // Pure accent (white / black) so it reads on either canvas.
  return Theme.of(context).colorScheme.primary;
}

Color _trafficLightOrange(BuildContext context) {
  // ink-muted: #9A9A9A on dark, #5A5A5A on light.
  return Theme.of(context).colorScheme.onSurfaceVariant;
}

Color _trafficLightGreen(BuildContext context) {
  return Theme.of(context).colorScheme.primary;
}

/// A small pill showing "⌘P" (macOS) or "Ctrl+P" (other desktop) to hint
/// at the command palette keyboard shortcut.
class _CommandPaletteHint extends StatelessWidget {
  const _CommandPaletteHint();

  @override
  Widget build(BuildContext context) {
    final isMacOS = Theme.of(context).platform == TargetPlatform.macOS;
    final colorScheme = Theme.of(context).colorScheme;

    final label = isMacOS ? '\u{2318}P' : 'Ctrl+P';

    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: colorScheme.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_rounded,
              size: 11,
              color: colorScheme.onSurface.withValues(alpha: 0.65),
            ),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: colorScheme.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

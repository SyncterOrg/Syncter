import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../theme/app_theme.dart';

const double kDesktopTitleBarHeight = 46.0;
const double _kDesktopToolbarButtonSize = 30.0;

/// A custom title bar for desktop platforms (macOS, Windows, Linux) that
/// replaces the native window frame with a design-system-aware chrome.
///
/// Uses [DragToMoveArea] for window dragging, platform-appropriate window
/// buttons (macOS traffic-light dots / Windows-style icon buttons), and
/// optional leading navigation / trailing settings callbacks.
class DesktopTitleBar extends StatefulWidget implements PreferredSizeWidget {
  const DesktopTitleBar({
    super.key,
    required this.title,
    this.onNavigationPressed,
    this.onSettingsPressed,
  });

  final String title;
  final VoidCallback? onNavigationPressed;
  final VoidCallback? onSettingsPressed;

  @override
  Size get preferredSize => const Size.fromHeight(kDesktopTitleBarHeight);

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
      color: Theme.of(context).colorScheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant.withValues(
                alpha: context.appTheme.borderOpacity,
              ),
            ),
          ),
        ),
        child: SizedBox(
          height: kDesktopTitleBarHeight,
          child: isMacOS
              ? _buildMacTitleBar(context)
              : _buildWindowsTitleBar(context),
        ),
      ),
    );
  }

  Widget _buildMacTitleBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onDoubleTap: _toggleMaximize,
          child: DragToMoveArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 96),
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _MacWindowButton(
                  color: _trafficLightRed(context),
                  tooltip: 'Close',
                  onPressed: () => windowManager.close(),
                ),
                const SizedBox(width: 6),
                _MacWindowButton(
                  color: _trafficLightOrange(context),
                  tooltip: 'Minimize',
                  onPressed: () => windowManager.minimize(),
                ),
                const SizedBox(width: 6),
                _MacWindowButton(
                  color: _trafficLightGreen(context),
                  tooltip: _isMaximized ? 'Restore' : 'Maximize',
                  onPressed: _toggleMaximize,
                ),
                if (widget.onNavigationPressed != null) ...[
                  const SizedBox(width: 12),
                  _DesktopActionButton(
                    tooltip: 'Toggle navigation',
                    icon: Icons.menu_rounded,
                    onPressed: widget.onNavigationPressed!,
                    buttonSize: 28,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (widget.onSettingsPressed != null)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: _DesktopActionButton(
                tooltip: 'Settings',
                icon: Icons.settings_outlined,
                onPressed: widget.onSettingsPressed!,
                buttonSize: 28,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildWindowsTitleBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onDoubleTap: _toggleMaximize,
            child: DragToMoveArea(
              child: Padding(
                padding: const EdgeInsets.only(left: 14, right: 8),
                child: Row(
                  children: [
                    if (widget.onNavigationPressed != null) ...[
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _DesktopActionButton(
                          tooltip: 'Toggle navigation',
                          icon: Icons.menu_rounded,
                          onPressed: widget.onNavigationPressed!,
                        ),
                      ),
                    ],
                    _DesktopAppBadge(),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelLarge?.copyWith(
                          color: colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.onSettingsPressed != null)
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: _DesktopActionButton(
              tooltip: 'Settings',
              icon: Icons.settings_outlined,
              onPressed: widget.onSettingsPressed!,
            ),
          ),
        _DesktopWindowButton(
          tooltip: 'Minimize',
          icon: Icons.minimize,
          onPressed: () => windowManager.minimize(),
        ),
        _DesktopWindowButton(
          tooltip: _isMaximized ? 'Restore' : 'Maximize',
          icon: _isMaximized ? Icons.filter_none : Icons.crop_square,
          onPressed: _toggleMaximize,
        ),
        _DesktopWindowButton(
          tooltip: 'Close',
          icon: Icons.close,
          onPressed: () => windowManager.close(),
          isClose: true,
        ),
      ],
    );
  }

  Color _trafficLightRed(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF5F56)
        : const Color(0xFFFE5F57);
  }

  Color _trafficLightOrange(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFFBD2E)
        : const Color(0xFFFEBC2E);
  }

  Color _trafficLightGreen(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF28C840)
        : const Color(0xFF28C840);
  }
}

// ---------------------------------------------------------------------------
// Window control buttons – Windows/Linux style
// ---------------------------------------------------------------------------

class _DesktopWindowButton extends StatelessWidget {
  const _DesktopWindowButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.isClose = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: 46,
      height: double.infinity,
      child: IconButton(
        onPressed: onPressed,
        tooltip: Overlay.maybeOf(context) == null ? null : tooltip,
        visualDensity: VisualDensity.compact,
        splashRadius: 18,
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: isClose ? 18 : 16),
        color: colorScheme.onSurface.withValues(
          alpha: context.appTheme.mutedMedium,
        ),
        hoverColor: isClose
            ? colorScheme.error.withValues(alpha: 0.18)
            : colorScheme.onSurface.withValues(alpha: 0.06),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Window control buttons – macOS traffic-light style
// ---------------------------------------------------------------------------

class _MacWindowButton extends StatelessWidget {
  const _MacWindowButton({
    required this.color,
    required this.tooltip,
    required this.onPressed,
  });

  final Color color;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final button = InkResponse(
      onTap: onPressed,
      radius: 10,
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.9),
          shape: BoxShape.circle,
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
      ),
    );

    if (Overlay.maybeOf(context) == null) return button;
    return Tooltip(message: tooltip, child: button);
  }
}

// ---------------------------------------------------------------------------
// Generic icon action button used inside the title bar
// ---------------------------------------------------------------------------

class _DesktopActionButton extends StatelessWidget {
  const _DesktopActionButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.buttonSize = _kDesktopToolbarButtonSize,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final double buttonSize;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: buttonSize,
      height: buttonSize,
      child: IconButton(
        onPressed: onPressed,
        tooltip: Overlay.maybeOf(context) == null ? null : tooltip,
        visualDensity: VisualDensity.compact,
        splashRadius: 18,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: buttonSize,
          height: buttonSize,
        ),
        icon: Icon(icon, size: 18),
        color: colorScheme.onSurface.withValues(
          alpha: context.appTheme.mutedMedium,
        ),
        hoverColor: colorScheme.onSurface.withValues(alpha: 0.06),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Small app badge dot shown on Windows/Linux title bars
// ---------------------------------------------------------------------------

class _DesktopAppBadge extends StatelessWidget {
  const _DesktopAppBadge();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(
            alpha: context.appTheme.borderOpacity,
          ),
        ),
      ),
      child: Center(
        child: Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: colorScheme.primary,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

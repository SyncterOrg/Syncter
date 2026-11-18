import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/snapshot_browser/presentation/files_screen.dart';
import 'app_icons.dart';
import 'quiet_ui.dart';

/// Shared tab selection, also used by the command palette.
final backupNavigatorKey = GlobalKey<NavigatorState>();

final threeTabIndexProvider = Provider<ValueNotifier<int>>((ref) {
  final notifier = ValueNotifier<int>(0);
  ref.onDispose(notifier.dispose);
  return notifier;
});

/// The three destinations that remain after the Files-first simplification.
class ThreeTabShell extends ConsumerWidget {
  const ThreeTabShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(threeTabIndexProvider);
    return ValueListenableBuilder<int>(
      valueListenable: selected,
      builder: (context, index, _) {
        final pages = <Widget>[
          const FilesScreen(),
          NavigatorPopHandler<void>(
            enabled: index == 1,
            onPopWithResult: (_) => backupNavigatorKey.currentState?.maybePop(),
            child: const _BackupTabStack(),
          ),
          const SettingsScreen(rootTab: true),
        ];
        final body = IndexedStack(index: index, children: pages);

        if (MediaQuery.sizeOf(context).width >= 760) {
          return Scaffold(
            backgroundColor: context.quietCanvas,
            body: Row(
              children: [
                _DesktopRail(
                  selected: index,
                  onSelected: (next) => selected.value = next,
                ),
                Expanded(child: body),
              ],
            ),
          );
        }

        final backupCanPop =
            index == 1 && (backupNavigatorKey.currentState?.canPop() ?? false);
        return Scaffold(
          backgroundColor: context.quietCanvas,
          extendBody: true,
          body: PopScope(
            canPop: !backupCanPop,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && index == 1) {
                backupNavigatorKey.currentState?.maybePop();
              }
            },
            child: body,
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _GlassBar(
              selected: index,
              onSelected: (next) => selected.value = next,
            ),
          ),
        );
      },
    );
  }
}

class _GlassBar extends StatelessWidget {
  const _GlassBar({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  static const _icons = ['folder-open', 'hard-drive-upload', 'settings'];
  static const _labels = ['Files', 'Backup', 'Settings'];

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(33),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.42),
            borderRadius: BorderRadius.circular(33),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Row(
            children: [
              for (var i = 0; i < 3; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: selected == i,
                    label: _labels[i],
                    child: InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap: () => onSelected(i),
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 58,
                          height: 40,
                          decoration: BoxDecoration(
                            color: selected == i
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                            border: selected == i
                                ? Border.all(
                                    color: Colors.white.withValues(alpha: 0.12),
                                  )
                                : null,
                          ),
                          child: Center(
                            child: QuietGlyph(
                              _icons[i],
                              size: 19,
                              color: selected == i
                                  ? context.quietInk
                                  : context.quietMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopRail extends StatelessWidget {
  const _DesktopRail({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  static const _icons = ['folder-open', 'hard-drive-upload', 'settings'];
  static const _labels = ['Files', 'Backup', 'Settings'];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 72,
      decoration: BoxDecoration(
        color: context.quietCanvas,
        border: Border(right: BorderSide(color: context.quietHair)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          children: [
            const SizedBox(height: 14),
            QuietGlyph('folder-open', size: 18, color: context.quietFaint),
            const SizedBox(height: 28),
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Semantics(
                  button: true,
                  selected: selected == i,
                  label: _labels[i],
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => onSelected(i),
                    child: Container(
                      width: 44,
                      height: 38,
                      decoration: BoxDecoration(
                        color: selected == i
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(19),
                      ),
                      child: QuietGlyph(
                        _icons[i],
                        size: 20,
                        color: selected == i
                            ? context.quietInk
                            : context.quietMuted,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BackupTabStack extends StatelessWidget {
  const _BackupTabStack();

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: backupNavigatorKey,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'backup-home'),
        builder: (_) => const DashboardScreen(embedded: true),
      ),
    );
  }
}

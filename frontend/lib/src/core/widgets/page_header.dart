import 'package:flutter/material.dart';

import '../platform_detection.dart';

/// A subtle page title shown only on desktop platforms where the
/// [DesktopTitleBar] replaces native window chrome and per-screen AppBars
/// are hidden.
///
/// On mobile and web this widget collapses to [SizedBox.shrink].
class PageHeader extends StatelessWidget {
  final String title;
  final Widget? leading;
  final List<Widget>? actions;

  const PageHeader({
    super.key,
    required this.title,
    this.leading,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    if (!isDesktopPlatform()) return const SizedBox.shrink();

    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 10)],
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (actions != null) ...actions!,
        ],
      ),
    );
  }
}

/// A sliver version of [PageHeader] for use inside [CustomScrollView].
class SliverPageHeader extends StatelessWidget {
  final String title;
  final Widget? leading;
  final List<Widget>? actions;

  const SliverPageHeader({
    super.key,
    required this.title,
    this.leading,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    if (!isDesktopPlatform()) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverToBoxAdapter(
      child: PageHeader(title: title, leading: leading, actions: actions),
    );
  }
}

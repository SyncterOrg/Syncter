import 'package:flutter/material.dart';

import '../platform_detection.dart';
import 'quiet_ui.dart';

/// A quiet page title shown only on desktop platforms where the
/// `DesktopTitleBar` replaces native window chrome and per-screen AppBars
/// are hidden.
///
/// Typography follows [QuietHeader]: one title at `display` weight and an
/// optional single-line subtitle. There are no eyebrows, icon tiles or
/// uppercase labels.
///
/// On mobile and web this widget collapses to [SizedBox.shrink].
class PageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget>? actions;

  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    if (!isDesktopPlatform()) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.quietDisplay.copyWith(
                    fontSize: 22,
                    height: 1.2,
                    letterSpacing: -0.6,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.quietBodySm.copyWith(fontSize: 14),
                  ),
                ],
              ],
            ),
          ),
          if (actions != null) ...[const SizedBox(width: 12), ...actions!],
        ],
      ),
    );
  }
}

/// A sliver version of [PageHeader] for use inside [CustomScrollView].
class SliverPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget>? actions;

  const SliverPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    if (!isDesktopPlatform()) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverToBoxAdapter(
      child: PageHeader(
        title: title,
        subtitle: subtitle,
        leading: leading,
        actions: actions,
      ),
    );
  }
}

import 'dart:async';

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'quiet_ui.dart';

/// Card-to-detail container transform for a card whose detail page needs a
/// lookup first. The lookup runs on tap, and the card grows into the page only
/// once the page is ready, so the page never opens empty.
class AsyncOpenContainer extends StatefulWidget {
  const AsyncOpenContainer({
    super.key,
    required this.closedBuilder,
    required this.resolve,
  });

  /// Builds the card. [onTap] starts the lookup and then opens the page.
  final Widget Function(BuildContext context, VoidCallback onTap) closedBuilder;

  /// Looks up the detail page. Null keeps the card closed.
  final Future<Widget?> Function() resolve;

  @override
  State<AsyncOpenContainer> createState() => _AsyncOpenContainerState();
}

class _AsyncOpenContainerState extends State<AsyncOpenContainer> {
  VoidCallback? _open;
  Widget? _page;

  void _tap() => unawaited(_openWhenResolved());

  Future<void> _openWhenResolved() async {
    final page = await widget.resolve();
    if (page == null || !mounted) return;
    _page = page;
    _open?.call();
  }

  @override
  Widget build(BuildContext context) {
    return OpenContainer<void>(
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.page,
      closedElevation: 0,
      openElevation: 0,
      closedColor: context.mono.surface,
      openColor: context.quietCanvas,
      closedShape: const RoundedRectangleBorder(),
      closedBuilder: (context, open) {
        _open = open;
        return widget.closedBuilder(context, _tap);
      },
      openBuilder: (context, _) => _page ?? const SizedBox.shrink(),
    );
  }
}

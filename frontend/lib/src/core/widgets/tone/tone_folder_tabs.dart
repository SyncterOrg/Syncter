import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import 'tone_tokens.dart';

/// The folders of one parent, and which of them is open.
@immutable
class SiblingFolders {
  const SiblingFolders({
    required this.parent,
    required this.names,
    required this.open,
  });

  final String parent;
  final List<String> names;
  final int open;
}

/// Columns on a phone: the open folder and the ones beside it, as tabs over
/// the list. [ToneFolderSwipe] goes around that list.
class ToneFolderTabs extends StatefulWidget {
  const ToneFolderTabs({
    super.key,
    required this.siblings,
    required this.onSelect,
    required this.gutter,
  });

  final SiblingFolders siblings;

  /// Gets an index in [SiblingFolders.names].
  final ValueChanged<int> onSelect;

  /// Space before the first name, so it lines up with the page.
  final double gutter;

  @override
  State<ToneFolderTabs> createState() => _ToneFolderTabsState();
}

class _ToneFolderTabsState extends State<ToneFolderTabs>
    with TickerProviderStateMixin {
  static const double _labelPadding = 13;

  // shortcut: 100 folders on each side of the open one, because every tab is
  // built. Use a lazy strip when people miss the ones further away.
  static const int _reach = 100;

  late int _first;
  late List<String> _shown;
  late TabController _tabs;

  @override
  void initState() {
    super.initState();
    _readWindow();
    _tabs = _controller();
  }

  @override
  void didUpdateWidget(ToneFolderTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = _shown;
    _readWindow();
    if (!listEquals(before, _shown)) {
      _tabs.dispose();
      _tabs = _controller();
    } else {
      _tabs.animateTo(widget.siblings.open - _first);
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _readWindow() {
    final SiblingFolders(:names, :open) = widget.siblings;
    _first = math.max(0, open - _reach);
    _shown = names.sublist(_first, math.min(names.length, open + _reach + 1));
  }

  TabController _controller() => TabController(
    length: _shown.length,
    initialIndex: widget.siblings.open - _first,
    animationDuration: AppMotion.slow,
    vsync: this,
  );

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final style = context.toneBody.copyWith(fontSize: 14, height: 20 / 14);
    return TabBar(
      controller: _tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      padding: EdgeInsets.symmetric(horizontal: widget.gutter - _labelPadding),
      labelPadding: const EdgeInsets.symmetric(horizontal: _labelPadding),
      labelColor: mono.ink,
      labelStyle: style.copyWith(fontWeight: FontWeight.w600),
      unselectedLabelColor: mono.muted,
      unselectedLabelStyle: style.copyWith(fontWeight: FontWeight.w500),
      indicatorColor: ToneRole.device.accent(Theme.of(context).brightness),
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: mono.line,
      splashBorderRadius: BorderRadius.circular(ToneRadius.control),
      onTap: (index) {
        if (_first + index != widget.siblings.open) {
          widget.onSelect(_first + index);
        }
      },
      tabs: [
        for (final name in _shown)
          Tab(
            height: 44,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
      ],
    );
  }
}

/// A sideways swipe over [child] opens the folder beside the open one, which
/// comes in from that side. The tabs do the same for a screen reader.
class ToneFolderSwipe extends StatefulWidget {
  const ToneFolderSwipe({
    super.key,
    required this.folder,
    required this.siblings,
    required this.onSelect,
    required this.child,
  });

  /// Names the folder that [child] shows. A new one starts a new child.
  final String folder;

  /// Null leaves out the swipe.
  final SiblingFolders? siblings;
  final ValueChanged<int> onSelect;
  final Widget child;

  @override
  State<ToneFolderSwipe> createState() => _ToneFolderSwipeState();
}

class _ToneFolderSwipeState extends State<ToneFolderSwipe> {
  static const double _distance = 60;
  static const double _velocity = 300;

  double _dragged = 0;
  double _from = 0;

  @override
  void didUpdateWidget(ToneFolderSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.folder == widget.folder) return;
    final before = oldWidget.siblings;
    final now = widget.siblings;
    _from = before == null || now == null || before.parent != now.parent
        ? 0
        : 24.0 * (now.open - before.open).sign;
  }

  void _end(DragEndDetails details) {
    final siblings = widget.siblings!;
    final velocity = details.primaryVelocity ?? 0;
    final way = velocity.abs() >= _velocity
        ? velocity
        : (_dragged.abs() >= _distance ? _dragged : 0);
    if (way == 0) return;
    final next = siblings.open + (way < 0 ? 1 : -1);
    if (next >= 0 && next < siblings.names.length) widget.onSelect(next);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.siblings != null;
    return GestureDetector(
      excludeFromSemantics: true,
      onHorizontalDragStart: on ? (_) => _dragged = 0 : null,
      onHorizontalDragUpdate: on
          ? (details) => _dragged += details.primaryDelta ?? 0
          : null,
      onHorizontalDragEnd: on ? _end : null,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(('folder', widget.folder)),
        tween: Tween(
          begin: MediaQuery.disableAnimationsOf(context) ? 0 : _from,
          end: 0,
        ),
        duration: AppMotion.slow,
        curve: AppMotion.standardCurve,
        builder: (context, dx, child) =>
            Transform.translate(offset: Offset(dx, 0), child: child),
        child: widget.child,
      ),
    );
  }
}

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// Pushed-page motion for every `MaterialPageRoute`: the new page slides in
/// from the trailing edge over the old one, which drifts back and dims.
///
/// Enter takes [AppMotion.page]; exit takes three quarters of it. The back
/// swipe follows the finger on iOS and Android. Reduced motion keeps only a
/// fade, and the back swipe still pops.
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.page;

  @override
  Duration get reverseTransitionDuration => AppMotion.page * 0.75;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final enter = CurvedAnimation(
      parent: animation,
      curve: AppMotion.standardCurve,
      reverseCurve: AppMotion.standardCurve,
    );

    final Widget page;
    if (MediaQuery.disableAnimationsOf(context)) {
      page = FadeTransition(opacity: enter, child: child);
    } else {
      // Right-to-left layouts mirror the slide: the page enters from the
      // leading edge and the old page drifts toward the trailing edge.
      final sign = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
      final outgoing = CurvedAnimation(
        parent: secondaryAnimation,
        curve: AppMotion.standardCurve,
        reverseCurve: AppMotion.standardCurve,
      );
      page = SlideTransition(
        position: Tween<Offset>(
          begin: Offset(sign, 0),
          end: Offset.zero,
        ).animate(enter),
        child: SlideTransition(
          position: Tween<Offset>(
            begin: Offset.zero,
            end: Offset(-sign * _driftFraction, 0),
          ).animate(outgoing),
          child: Stack(
            children: [
              child,
              Positioned.fill(
                child: IgnorePointer(
                  child: FadeTransition(
                    opacity: Tween<double>(
                      begin: 0,
                      end: _dimAlpha,
                    ).animate(outgoing),
                    child: const ColoredBox(color: Colors.black),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!_swipeBackPlatform(context) || !route.popGestureEnabled) {
      return page;
    }
    return Stack(
      children: [
        page,
        _BackSwipeEdge(route: route),
      ],
    );
  }

  /// The old page moves this far left, as a share of its width.
  static const double _driftFraction = 0.3;

  /// Black veil over the old page at full drift; 0.4 matches the agreed
  /// demo, which dimmed the old page to 60% brightness.
  static const double _dimAlpha = 0.4;

  /// Touch platforms only: desktop and web keep keyboard and button back.
  static bool _swipeBackPlatform(BuildContext context) {
    if (kIsWeb) return false;
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.iOS || platform == TargetPlatform.android;
  }
}

/// Edge strip that drives the route's own transition controller, so the page
/// follows the finger and then either pops or settles back.
class _BackSwipeEdge extends StatefulWidget {
  const _BackSwipeEdge({required this.route});

  final PageRoute<dynamic> route;

  @override
  State<_BackSwipeEdge> createState() => _BackSwipeEdgeState();
}

class _BackSwipeEdgeState extends State<_BackSwipeEdge> {
  static const double _edgeWidth = 20;

  /// Fling speed in logical pixels per second that counts as a pop.
  static const double _flingVelocity = 365;

  bool _rtl = false;
  double _width = 1;

  @override
  Widget build(BuildContext context) {
    _rtl = Directionality.of(context) == TextDirection.rtl;
    return PositionedDirectional(
      start: 0,
      top: 0,
      bottom: 0,
      width: _edgeWidth,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _start(),
        onHorizontalDragUpdate: (details) => _update(details.primaryDelta),
        onHorizontalDragEnd: (details) => _end(details.primaryVelocity ?? 0),
        onHorizontalDragCancel: _cancel,
      ),
    );
  }

  // Flutter marks the transition controller protected; the iOS back gesture
  // drives it the same way, so the route's own transition stays in charge.
  // ignore: invalid_use_of_protected_member
  AnimationController? get _controller => widget.route.controller;

  void _start() {
    final controller = _controller;
    if (controller == null || !widget.route.isCurrent) return;
    controller.stop();
    _width = MediaQuery.sizeOf(context).width;
    widget.route.navigator?.didStartUserGesture();
  }

  void _update(double? delta) {
    final controller = _controller;
    if (controller == null || delta == null || _width <= 0) return;
    // Dragging toward the trailing edge reveals the page underneath.
    final direction = _rtl ? -1.0 : 1.0;
    controller.value -= direction * delta / _width;
  }

  void _end(double velocity) {
    final controller = _controller;
    final navigator = widget.route.navigator;
    if (controller == null || navigator == null) return;
    final towardEdge = _rtl ? -velocity : velocity;
    final pop =
        towardEdge > _BackSwipeEdgeState._flingVelocity ||
        (towardEdge > -_BackSwipeEdgeState._flingVelocity &&
            controller.value < 0.5);
    if (pop) {
      navigator.pop();
    } else {
      controller.animateTo(1, duration: AppMotion.standard);
    }
    navigator.didStopUserGesture();
  }

  void _cancel() {
    final controller = _controller;
    if (controller == null) return;
    controller.animateTo(1, duration: AppMotion.standard);
    widget.route.navigator?.didStopUserGesture();
  }
}

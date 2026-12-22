import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Expands a control's tap area to at least [minSize] without changing the
/// space it occupies in its parent.
///
/// The child is laid out at the full hit size (so its gesture detectors and
/// ink wells cover the whole target) and painted centred; this widget reports
/// [layoutWidth] / [layoutHeight] (the drawn size) to the parent.
class ToneTapTarget extends SingleChildRenderObjectWidget {
  const ToneTapTarget({
    super.key,
    required this.minSize,
    this.layoutWidth,
    this.layoutHeight,
    this.maxExtendLeft,
    this.maxExtendRight,
    this.maxExtendTop,
    this.maxExtendBottom,
    required super.child,
  });

  final double minSize;
  final double? layoutWidth;
  final double? layoutHeight;

  /// Caps how far the invisible hit area may extend past the drawn box on
  /// that side, so it never covers a close neighbour's visible control.
  final double? maxExtendLeft;
  final double? maxExtendRight;
  final double? maxExtendTop;
  final double? maxExtendBottom;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      ToneTapTargetRenderBox(
        minSize: minSize,
        layoutWidth: layoutWidth,
        layoutHeight: layoutHeight,
        maxExtendLeft: maxExtendLeft,
        maxExtendRight: maxExtendRight,
        maxExtendTop: maxExtendTop,
        maxExtendBottom: maxExtendBottom,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant ToneTapTargetRenderBox renderObject,
  ) {
    renderObject
      ..minSize = minSize
      ..layoutWidth = layoutWidth
      ..layoutHeight = layoutHeight
      ..maxExtendLeft = maxExtendLeft
      ..maxExtendRight = maxExtendRight
      ..maxExtendTop = maxExtendTop
      ..maxExtendBottom = maxExtendBottom;
  }
}

class ToneTapTargetRenderBox extends RenderProxyBox {
  ToneTapTargetRenderBox({
    required double minSize,
    required double? layoutWidth,
    required double? layoutHeight,
    double? maxExtendLeft,
    double? maxExtendRight,
    double? maxExtendTop,
    double? maxExtendBottom,
  }) : _minSize = minSize,
       _layoutWidth = layoutWidth,
       _layoutHeight = layoutHeight,
       _maxExtendLeft = maxExtendLeft,
       _maxExtendRight = maxExtendRight,
       _maxExtendTop = maxExtendTop,
       _maxExtendBottom = maxExtendBottom;

  double _minSize;
  double? _layoutWidth;
  double? _layoutHeight;
  double? _maxExtendLeft;
  double? _maxExtendRight;
  double? _maxExtendTop;
  double? _maxExtendBottom;
  Offset _childOffset = Offset.zero;

  set minSize(double value) {
    if (_minSize == value) return;
    _minSize = value;
    markNeedsLayout();
  }

  set layoutWidth(double? value) {
    if (_layoutWidth == value) return;
    _layoutWidth = value;
    markNeedsLayout();
  }

  set layoutHeight(double? value) {
    if (_layoutHeight == value) return;
    _layoutHeight = value;
    markNeedsLayout();
  }

  set maxExtendLeft(double? value) {
    if (_maxExtendLeft == value) return;
    _maxExtendLeft = value;
  }

  set maxExtendRight(double? value) {
    if (_maxExtendRight == value) return;
    _maxExtendRight = value;
  }

  set maxExtendTop(double? value) {
    if (_maxExtendTop == value) return;
    _maxExtendTop = value;
  }

  set maxExtendBottom(double? value) {
    if (_maxExtendBottom == value) return;
    _maxExtendBottom = value;
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      _childOffset = Offset.zero;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    final childSize = child.size;
    final width = _layoutWidth ?? childSize.width;
    final height = _layoutHeight ?? childSize.height;
    size = constraints.constrain(Size(width, height));
    _childOffset = Offset(
      (size.width - childSize.width) / 2,
      (size.height - childSize.height) / 2,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    context.paintChild(child, offset + _childOffset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final hitWidth = math.max(size.width, _minSize);
    final hitHeight = math.max(size.height, _minSize);
    final horizontal = math.max(0.0, (hitWidth - size.width) / 2);
    final vertical = math.max(0.0, (hitHeight - size.height) / 2);
    final left = math.min(horizontal, _maxExtendLeft ?? horizontal);
    final right = math.min(horizontal, _maxExtendRight ?? horizontal);
    final top = math.min(vertical, _maxExtendTop ?? vertical);
    final bottom = math.min(vertical, _maxExtendBottom ?? vertical);
    final area = Rect.fromLTRB(
      -left,
      -top,
      size.width + right,
      size.height + bottom,
    );
    if (!area.contains(position)) return false;
    final child = this.child;
    if (child == null) return false;
    var childPosition = position - _childOffset;
    final childSize = child.size;
    if (childSize.isEmpty) return false;
    // A child smaller than the expanded target still takes taps in the
    // extra ring: clamp the position to the child's nearest edge.
    if (!(Offset.zero & childSize).contains(childPosition)) {
      childPosition = Offset(
        childPosition.dx.clamp(0.0, childSize.width - 0.001),
        childPosition.dy.clamp(0.0, childSize.height - 0.001),
      );
    }
    return child.hitTest(result, position: childPosition);
  }
}

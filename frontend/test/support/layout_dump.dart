import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Status-bar offset a phone frame assumes, from the design's
/// `status_bar()` helper: "9:41" is drawn at y=16 (14 px type) and the
/// battery at y=14 (19 px), so the phone content column starts at y=32
/// (`nested_head` puts the back row at 64 = 32 status bar + 32 page padding).
///
/// Pass it as [setLayoutSurface]'s `topPadding` and the dumped y values
/// compare with design y values directly.
const double kBoardStatusBarHeight = 32;

/// Sizes a test surface like a design frame: 390x844 phone (1440x900 desktop).
///
/// Call this *before* `pumpWidget`: layout is computed while pumping, so the
/// view has to be set first. `addTearDown` restores the view.
void setLayoutSurface(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double topPadding = kBoardStatusBarHeight,
  double bottomPadding = 0,
}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(top: topPadding, bottom: bottomPadding);
  addTearDown(tester.view.reset);
}

/// Writes the pumped screen's layout as JSON for the visual comparison tool.
///
/// Every [RichText] becomes a text entry (plain text, global rect, resolved
/// font size, weight, colour as `#RRGGBBAA`, letter spacing). Every
/// [DecoratedBox], [Material] and [ClipRRect] with a visible decoration
/// becomes a shape entry (rect, radius, colour).
Future<void> dumpLayout(WidgetTester tester, String path) async {
  final texts = <Map<String, Object?>>[];
  final shapes = <Map<String, Object?>>[];
  var backgroundArea = 0.0;
  Color? background;

  for (final element in tester.allElements) {
    final widget = element.widget;
    if (widget is RichText) {
      final entry = _textEntry(element, widget);
      if (entry != null) texts.add(entry);
      continue;
    }
    Map<String, Object?>? shape;
    if (widget is DecoratedBox) {
      final decoration = widget.decoration;
      if (decoration is BoxDecoration) {
        final paint = decoration.color ?? _borderColor(decoration.border);
        final visible =
            paint != null ||
            decoration.gradient != null ||
            decoration.border != null;
        if (visible) {
          shape = _shapeEntry(
            element,
            type: 'DecoratedBox',
            color: paint,
            radius: _uniformRadius(decoration.borderRadius),
          );
        }
      }
    } else if (widget is Material) {
      if (widget.color != null) {
        shape = _shapeEntry(
          element,
          type: 'Material',
          color: widget.color,
          radius: null,
        );
        final rect = _boxRect(element);
        final area = rect == null ? 0.0 : rect.width * rect.height;
        if (area > backgroundArea) {
          backgroundArea = area;
          background = widget.color;
        }
      }
    } else if (widget is ClipRRect) {
      final radius = _uniformRadius(widget.borderRadius);
      if (radius != null && radius > 0) {
        shape = _shapeEntry(
          element,
          type: 'ClipRRect',
          color: null,
          radius: radius,
        );
      }
    }
    if (shape != null) shapes.add(shape);
  }

  texts.sort((a, b) {
    final byY = (a['y'] as double? ?? 0).compareTo(b['y'] as double? ?? 0);
    return byY != 0
        ? byY
        : (a['x'] as double? ?? 0).compareTo(b['x'] as double? ?? 0);
  });
  shapes.sort((a, b) {
    final byY = (a['y'] as double? ?? 0).compareTo(b['y'] as double? ?? 0);
    return byY != 0
        ? byY
        : (a['x'] as double? ?? 0).compareTo(b['x'] as double? ?? 0);
  });

  final view = tester.view;
  final dpr = view.devicePixelRatio;
  final padding = view.padding;
  final payload = <String, Object?>{
    'surface': {
      'width': view.physicalSize.width / dpr,
      'height': view.physicalSize.height / dpr,
      'topPadding': padding.top / dpr,
      'bottomPadding': padding.bottom / dpr,
      'devicePixelRatio': dpr,
    },
    'background': background == null ? null : _hex(background),
    'texts': texts,
    'shapes': shapes,
  };

  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(payload));
}

Map<String, Object?>? _textEntry(Element element, RichText richText) {
  final inline = richText.text;
  final plain = inline.toPlainText();
  if (plain.trim().isEmpty) return null;

  // Resolve the style the way RenderParagraph does: the inherited default,
  // then the span style (Text already merges the default into its span).
  var style = const TextStyle();
  DefaultTextStyle? inherited;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is DefaultTextStyle) {
      inherited = widget;
      return false;
    }
    return true;
  });
  if (inherited != null) style = style.merge(inherited!.style);
  if (inline is TextSpan && inline.style != null)
    style = style.merge(inline.style);

  final fontSize = style.fontSize ?? 14.0;
  final rect = _boxRect(element);
  return <String, Object?>{
    'text': plain,
    'x': rect?.left,
    'y': rect?.top,
    'w': rect?.width,
    'h': rect?.height,
    'fontSize': fontSize,
    'fontWeight': (style.fontWeight ?? FontWeight.w400).value,
    'color': style.color == null ? null : _hex(style.color!),
    'letterSpacing': style.letterSpacing ?? 0.0,
    'fontFamily': style.fontFamily,
    'lineHeight': style.height == null ? null : fontSize * style.height!,
    'align': switch (richText.textAlign) {
      TextAlign.center => 'center',
      TextAlign.right => 'right',
      TextAlign.end => 'right',
      _ => 'left',
    },
  };
}

Map<String, Object?> _shapeEntry(
  Element element, {
  required String type,
  required Color? color,
  required double? radius,
}) {
  final rect = _boxRect(element);
  return <String, Object?>{
    'type': type,
    'x': rect?.left,
    'y': rect?.top,
    'w': rect?.width,
    'h': rect?.height,
    'radius': radius,
    'color': color == null ? null : _hex(color),
  };
}

Rect? _boxRect(Element element) {
  final renderObject = element.renderObject;
  if (renderObject is! RenderBox || !renderObject.hasSize) return null;
  final topLeft = renderObject.localToGlobal(Offset.zero);
  return Rect.fromLTWH(
    topLeft.dx,
    topLeft.dy,
    renderObject.size.width,
    renderObject.size.height,
  );
}

/// The border's paint when the box has no fill: hairlines in the app are a
/// one-pixel border, on the design they are a one-pixel rect.
Color? _borderColor(Object? border) {
  if (border is! Border) return null;
  for (final side in [border.top, border.right, border.bottom, border.left]) {
    if (side.width > 0 && side.style != BorderStyle.none) return side.color;
  }
  return null;
}

/// The corner radius when all four corners match, else null (not reported).
double? _uniformRadius(BorderRadiusGeometry? borderRadius) {
  if (borderRadius == null) return null;
  final resolved = borderRadius.resolve(TextDirection.ltr);
  final tl = resolved.topLeft.x;
  final uniform =
      resolved.topLeft == resolved.topRight &&
      resolved.topLeft == resolved.bottomLeft &&
      resolved.topLeft == resolved.bottomRight;
  return uniform ? tl : null;
}

/// `#RRGGBBAA`, the same order the design paints use.
String _hex(Color color) {
  int channel(double value) => (value * 255).round().clamp(0, 255);
  final rgba =
      (channel(color.r) << 24) |
      (channel(color.g) << 16) |
      (channel(color.b) << 8) |
      channel(color.a);
  return '#${rgba.toRadixString(16).padLeft(8, '0').toUpperCase()}';
}

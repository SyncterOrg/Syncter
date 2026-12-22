import 'package:flutter/material.dart';

import '../../../core/platform/extracted_file_actions.dart';
import '../domain/file_actions.dart';
import 'files_svg_picture_web.dart'
    if (dart.library.io) 'files_svg_picture_io.dart';

/// A picture of the local image at [path] (named [name]): SVG through
/// flutter_svg, other types through the core preview. [maxDimension] bounds
/// the decoded size of raster images only.
Widget filePicture(String name, String path, {int? maxDimension}) {
  if (extensionOf(name) == 'svg') return svgFilePicture(path);
  return buildExtractedImagePreview(path, maxDimension: maxDimension);
}

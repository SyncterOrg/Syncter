import 'package:flutter/widgets.dart';

/// Decodes [image] to fit within [maxDimension]² pixels, keeping its aspect
/// ratio, or at full size when [maxDimension] is null. Decoding costs
/// memory and time by pixel count: a 48 MP photo is 190 MB at full size.
ImageProvider<Object> boundedImage(
  ImageProvider<Object> image,
  int? maxDimension,
) {
  if (maxDimension == null) return image;
  return ResizeImage(
    image,
    width: maxDimension,
    height: maxDimension,
    policy: ResizeImagePolicy.fit,
  );
}

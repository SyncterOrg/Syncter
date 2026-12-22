import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';

import 'bounded_image.dart';

Future<String?> openExtractedFile(String localPath) async {
  final result = await OpenFile.open(localPath);
  if (result.type == ResultType.done) {
    return null;
  }
  return result.message;
}

Future<String?> downloadExtractedFile(
  String localPath, {
  String? downloadName,
}) {
  return openExtractedFile(localPath);
}

/// [maxDimension] bounds the decoded size: a 48 MP photo decodes to 190 MB
/// at full size, far more pixels than any screen shows.
Widget buildExtractedImagePreview(String localPath, {int? maxDimension}) {
  return Image(
    image: boundedImage(FileImage(File(localPath)), maxDimension),
    fit: BoxFit.contain,
    errorBuilder: (context, error, stackTrace) => const Padding(
      padding: EdgeInsets.all(24),
      child: Text(
        "Couldn't show this image.",
        style: TextStyle(color: Colors.white),
      ),
    ),
  );
}

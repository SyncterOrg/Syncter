import 'dart:io';
import 'dart:typed_data';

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
    errorBuilder: (context, error, stackTrace) => Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        'Could not render image: $error',
        style: const TextStyle(color: Colors.white),
      ),
    ),
  );
}

Future<Uint8List> readExtractedFileBytes(String localPath) {
  return File(localPath).readAsBytes();
}

Future<String> writeShareTempFile(Uint8List bytes, String name) async {
  final dir = await Directory.systemTemp.createTemp('syncter-share-');
  final file = File(
    '${dir.path}/${name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}',
  );
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

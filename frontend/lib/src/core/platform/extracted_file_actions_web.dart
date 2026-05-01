// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:html' as html;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

bool _isBrowserReadableUri(Uri? uri) {
  if (uri == null) {
    return false;
  }

  return uri.hasScheme &&
      (uri.scheme == 'https' ||
          uri.scheme == 'http' ||
          uri.scheme == 'blob' ||
          uri.scheme == 'data');
}

Future<String?> openExtractedFile(String localPath) async {
  final uri = Uri.tryParse(localPath);
  if (!_isBrowserReadableUri(uri)) {
    return 'The web build can only open extracted files when the backend returns a browser-accessible URL.';
  }

  final launched = await launchUrl(
    uri!,
    mode: LaunchMode.platformDefault,
    webOnlyWindowName: '_blank',
  );
  if (!launched) {
    return 'Could not open the extracted file in the browser.';
  }
  return null;
}

Future<String?> downloadExtractedFile(
  String localPath, {
  String? downloadName,
}) async {
  final uri = Uri.tryParse(localPath);
  if (!_isBrowserReadableUri(uri)) {
    return 'The web build can only download extracted files when the backend returns a browser-accessible URL.';
  }

  final anchor = html.AnchorElement(href: localPath)..style.display = 'none';
  final normalizedName = downloadName?.trim() ?? '';
  if (normalizedName.isNotEmpty) {
    anchor.download = normalizedName;
  }

  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  return null;
}

Widget buildExtractedImagePreview(String localPath) {
  final uri = Uri.tryParse(localPath);
  if (_isBrowserReadableUri(uri)) {
    return InteractiveViewer(
      child: Image.network(
        localPath,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'The browser could not render this extracted image URL.',
              style: TextStyle(color: Colors.white),
              textAlign: TextAlign.center,
            ),
          );
        },
      ),
    );
  }

  return const Padding(
    padding: EdgeInsets.all(24),
    child: Text(
      'Image preview is available in the web build when the backend returns a browser-accessible URL.',
      style: TextStyle(color: Colors.white),
      textAlign: TextAlign.center,
    ),
  );
}

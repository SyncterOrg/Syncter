import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// An SVG file on this device, drawn at the size its box gives.
Widget svgFilePicture(String path) =>
    SvgPicture.file(File(path), fit: BoxFit.contain, errorBuilder: _svgError);

Widget _svgError(BuildContext context, Object error, StackTrace? stack) =>
    const Padding(
      padding: EdgeInsets.all(24),
      child: Text(
        "Couldn't show this image.",
        style: TextStyle(color: Colors.white),
        textAlign: TextAlign.center,
      ),
    );

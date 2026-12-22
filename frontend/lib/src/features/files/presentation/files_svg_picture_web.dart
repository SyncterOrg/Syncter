import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// An SVG at a browser-readable URL, drawn at the size its box gives.
Widget svgFilePicture(String url) =>
    SvgPicture.network(url, fit: BoxFit.contain, errorBuilder: _svgError);

Widget _svgError(BuildContext context, Object error, StackTrace? stack) =>
    const Padding(
      padding: EdgeInsets.all(24),
      child: Text(
        "Couldn't show this image.",
        style: TextStyle(color: Colors.white),
        textAlign: TextAlign.center,
      ),
    );

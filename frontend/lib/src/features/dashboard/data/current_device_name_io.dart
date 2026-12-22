import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('org.syncter/device_name');

Future<String?> readDeviceName() {
  if (Platform.isMacOS) return macOSComputerName();
  if (Platform.isLinux) return linuxComputerName();
  if (Platform.isWindows) {
    return Future.value(windowsComputerName());
  }
  if (Platform.isAndroid || Platform.isIOS) return phoneDeviceName();
  return Future.value();
}

/// The phone's own name: Android's configured device name or model, and
/// iOS's device name. Never logged.
Future<String?> phoneDeviceName({MethodChannel channel = _channel}) async {
  try {
    final name = (await channel.invokeMethod<String>('deviceName'))?.trim();
    return name == null || name.isEmpty ? null : name;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// The macOS Sharing name (System Settings > General > Sharing).
Future<String?> macOSComputerName({MethodChannel channel = _channel}) async {
  try {
    final name = (await channel.invokeMethod<String>('computerName'))?.trim();
    return name == null || name.isEmpty ? null : name;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// The Linux pretty host name from /etc/machine-info, else the host name.
Future<String?> linuxComputerName({
  String machineInfoPath = '/etc/machine-info',
  String? hostname,
}) async {
  String? pretty;
  try {
    pretty = prettyHostnameFromMachineInfo(
      await File(machineInfoPath).readAsString(),
    );
  } on FileSystemException {
    pretty = null;
  }
  return _nonEmpty(pretty ?? hostname ?? Platform.localHostname);
}

String? prettyHostnameFromMachineInfo(String contents) {
  for (final line in const LineSplitter().convert(contents)) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('PRETTY_HOSTNAME=')) continue;
    var value = trimmed.substring('PRETTY_HOSTNAME='.length).trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    return _nonEmpty(value);
  }
  return null;
}

/// The Windows computer name, shown as is.
String? windowsComputerName({String? hostname}) =>
    _nonEmpty(hostname ?? Platform.localHostname);

String? _nonEmpty(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

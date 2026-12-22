import 'dart:io' show Platform;

String? readEnvironment(String name) => Platform.environment[name];

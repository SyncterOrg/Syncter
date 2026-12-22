import 'package:flutter/widgets.dart';

/// Stable widget identifiers shared by accessibility tooling and end-to-end
/// tests. These keys describe user actions instead of visual layout so UI
/// refactors do not make the test suite brittle.
abstract final class AppTestKeys {
  static const account = ValueKey('account.open');
  static const addRepository = ValueKey('repository.add');

  static const loginEmail = ValueKey('auth.email');
  static const loginPassword = ValueKey('auth.password');
  static const loginName = ValueKey('auth.name');
  static const loginSubmit = ValueKey('auth.submit');
  static const loginToggleMode = ValueKey('auth.toggle-mode');

  static ValueKey<String> provider(String provider) =>
      ValueKey('connection.provider.$provider');

  static ValueKey<String> workspaceStorage(String connectionId) =>
      ValueKey('connection.workspace.$connectionId');

  static ValueKey<String> connectionField(String field) =>
      ValueKey('connection.field.$field');

  static const connectionSubmit = ValueKey('connection.submit');

  static const repositoryPath = ValueKey('repository.path');
  static const repositoryPassword = ValueKey('repository.password');
  static const repositoryCreate = ValueKey('repository.create');
  static const repositoryConnect = ValueKey('repository.connect');
}

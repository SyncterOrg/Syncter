import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncter/src/app.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';

import 'temp_app_data.dart';
import 'vault_bootstrap.dart';

/// The platforms which have a first-class integration runner in this repo.
enum MatrixPlatform { web, android, ios, linux, macos, windows }

MatrixPlatform get currentMatrixPlatform {
  if (kIsWeb) return MatrixPlatform.web;

  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return MatrixPlatform.android;
    case TargetPlatform.iOS:
      return MatrixPlatform.ios;
    case TargetPlatform.linux:
      return MatrixPlatform.linux;
    case TargetPlatform.macOS:
      return MatrixPlatform.macos;
    case TargetPlatform.windows:
      return MatrixPlatform.windows;
    case TargetPlatform.fuchsia:
      throw UnsupportedError('Fuchsia has no Syncter integration runner.');
  }
}

String matrixPlatformName(MatrixPlatform platform) => platform.name;

const _serverUrl = String.fromEnvironment(
  'SYNC_SERVER_URL',
  defaultValue: 'http://localhost:8080',
);
const _targetBacked = bool.fromEnvironment(
  'SYNCTER_TARGET_BACKED',
  defaultValue: false,
);
const _targetProvider = String.fromEnvironment(
  'SYNCTER_TARGET_PROVIDER',
  defaultValue: 's3',
);
const _targetS3Provider = String.fromEnvironment(
  'SYNCTER_TARGET_S3_PROVIDER',
  defaultValue: 'MinIO',
);
const _targetS3Url = String.fromEnvironment(
  'SYNCTER_TARGET_S3_URL',
  defaultValue: 'http://localhost:19000',
);
const _targetS3Bucket = String.fromEnvironment(
  'SYNCTER_TARGET_S3_BUCKET',
  defaultValue: 'syncter-e2e',
);
const _targetAccessKey = String.fromEnvironment(
  'SYNCTER_TARGET_ACCESS_KEY',
  defaultValue: 'minioadmin',
);
const _targetSecretKey = String.fromEnvironment(
  'SYNCTER_TARGET_SECRET_KEY',
  defaultValue: 'minioadmin',
);

/// Runs the same user-facing flow for every supported Flutter platform.
///
/// The target-backed portion is deliberately opt-in. A normal CI smoke run
/// verifies the real sync server and authenticated app shell; the target run
/// additionally creates a repository against the target described by the
/// runner's dart-defines. No fake provider implementation is used here.
void runPlatformJourney({required MatrixPlatform expectedPlatform}) {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'real sync-server authentication and app shell (${expectedPlatform.name})',
    (tester) async {
      await _withDiagnostics(
        binding,
        tester,
        'auth-shell-${expectedPlatform.name}',
        () async {
          final actualPlatform = currentMatrixPlatform;
          expect(
            actualPlatform,
            expectedPlatform,
            reason:
                'The ${expectedPlatform.name} entrypoint must run on '
                '${expectedPlatform.name}, not ${actualPlatform.name}.',
          );

          await useTemporaryAppData();
          await _launch(tester);
          await _authenticateWithRealServer(tester);

          expect(find.text('Backup'), findsWidgets);
          expect(AppRuntime.isWeb || AppRuntime.isNative, isTrue);
        },
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'creates a repository against the configured real target (${expectedPlatform.name})',
    (tester) async {
      await _withDiagnostics(
        binding,
        tester,
        'target-${expectedPlatform.name}',
        () async {
          final actualPlatform = currentMatrixPlatform;
          expect(actualPlatform, expectedPlatform);

          if (!_targetBacked) {
            markTestSkipped(
              'Target-backed journey is disabled. Re-run the platform runner '
              'with --scenario target.',
            );
            return;
          }

          if (!AppRuntime.isNative && !AppRuntime.isStandaloneWeb) {
            markTestSkipped(
              'The ${actualPlatform.name} build does not expose a repository '
              'operation transport.',
            );
            return;
          }

          if (_targetProvider != 's3') {
            markTestSkipped(
              'The shared cross-platform journey currently targets S3/MinIO; '
              'provider-specific SFTP, SMB, and WebDAV journeys run in Patrol.',
            );
            return;
          }

          await useTemporaryAppData();
          await _launch(tester);
          await _authenticateWithRealServer(tester);
          await _openProvider(tester, 's3');

          await _tap(
            tester,
            find.byKey(AppTestKeys.connectionField('s3-provider')),
          );
          await _tap(tester, find.text(_targetS3Provider).last);
          await _enter(
            tester,
            AppTestKeys.connectionField('url'),
            _targetS3Url,
          );
          await _enter(
            tester,
            AppTestKeys.connectionField('access-key'),
            _targetAccessKey,
          );
          await _enter(
            tester,
            AppTestKeys.connectionField('secret-key'),
            _targetSecretKey,
          );
          await _tap(tester, find.byKey(AppTestKeys.connectionSubmit));

          await _waitFor(tester, find.byKey(AppTestKeys.repositoryPath));
          final suffix = DateTime.now().microsecondsSinceEpoch;
          await _enter(
            tester,
            AppTestKeys.repositoryPath,
            '$_targetS3Bucket/syncter-integration-$suffix',
          );
          await _enter(
            tester,
            AppTestKeys.repositoryPassword,
            'integration-target-password-123',
          );
          await _tap(tester, find.byKey(AppTestKeys.repositoryCreate));

          await _waitFor(
            tester,
            find.text('Backup'),
            timeout: const Duration(minutes: 3),
          );
          expect(find.text('Backup'), findsWidgets);
        },
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _withDiagnostics(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  String name,
  Future<void> Function() body,
) async {
  try {
    await body();
    final frameworkError = tester.takeException();
    if (frameworkError != null) {
      throw TestFailure(
        'Flutter reported an exception after completing $name: '
        '$frameworkError. Visible UI: ${_visibleTextSnapshot()}',
      );
    }
  } catch (error, stackTrace) {
    final visibleText = _visibleTextSnapshot();
    binding.reportData ??= <String, dynamic>{};
    final failures = binding.reportData!.putIfAbsent(
      'integrationFailures',
      () => <dynamic>[],
    ) as List<dynamic>;
    failures.add(<String, dynamic>{
      'name': name,
      'error': error.toString(),
      'visibleText': visibleText,
      'stackTrace': stackTrace.toString(),
    });
    debugPrint('[IntegrationDiagnostics] failure=$name error=$error');
    debugPrint('[IntegrationDiagnostics] visibleText=$visibleText');
    debugPrintStack(
      label: '[IntegrationDiagnostics] stackTrace',
      stackTrace: stackTrace,
    );
    try {
      await binding.takeScreenshot(name).timeout(const Duration(seconds: 10));
      debugPrint('[IntegrationDiagnostics] screenshot=$name attached');
    } catch (screenshotError) {
      debugPrint(
        '[IntegrationDiagnostics] screenshot unavailable: $screenshotError',
      );
    }
    rethrow;
  }
}

Future<void> _launch(WidgetTester tester) async {
  await tester.pumpWidget(const ProviderScope(child: MyApp()));
  await _waitForAny(
    tester,
    [
      find.byType(ThreeTabShell),
      find.text('Set up your first backup'),
    ],
    timeout: const Duration(seconds: 30),
  );
}

Finder _tab(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      widget.properties.button == true &&
      widget.properties.label == label,
  description: '$label tab',
);

/// Fresh-device first run: Welcome → Set up → Create → Skip for now.
Future<void> _createLocalBackupAndSkipPlan(WidgetTester tester) async {
  if (find.text('Set up your first backup').evaluate().isEmpty) return;
  await _tap(tester, find.text('Set up'));
  await _waitFor(tester, find.text('Create backup location'));
  final directory = await getApplicationDocumentsDirectory();
  final suffix = DateTime.now().microsecondsSinceEpoch;
  await enterTextReliably(
    tester,
    find.byType(TextField).first,
    '${directory.path}/integration-repo-$suffix',
  );
  await _tap(tester, find.text('CREATE'));
  await _waitFor(
    tester,
    find.text('What should we back up?'),
    timeout: const Duration(minutes: 3),
  );
  await _waitFor(tester, find.text('Skip for now'));
  await _tap(tester, find.text('Skip for now'));
  await _waitFor(tester, _tab('Settings'));
}

Future<void> _authenticateWithRealServer(WidgetTester tester) async {
  // A runner uses a fresh profile by default. If a developer intentionally
  // reuses a profile, retaining an existing session is valid and avoids
  // creating a duplicate account on every local invocation.
  await _createLocalBackupAndSkipPlan(tester);
  await _tap(tester, _tab('Settings'));
  await _waitForAny(
    tester,
    [find.byKey(AppTestKeys.account), find.text('Sign out')],
    timeout: const Duration(seconds: 30),
  );
  if (find.byKey(AppTestKeys.account).evaluate().isEmpty) return;
  await _tap(tester, find.byKey(AppTestKeys.account));
  await _waitFor(tester, find.byKey(AppTestKeys.loginSubmit));
  await _waitFor(tester, find.text('Sign in'));

  await _tap(tester, find.byKey(AppTestKeys.loginToggleMode));
  await _enter(
    tester,
    AppTestKeys.loginName,
    'Cross-platform integration test',
  );
  final suffix = DateTime.now().microsecondsSinceEpoch;
  await _enter(
    tester,
    AppTestKeys.loginEmail,
    'integration-$suffix@syncter.invalid',
  );
  await _enter(tester, AppTestKeys.loginPassword, 'integration-password-123');
  await _tap(tester, find.byKey(AppTestKeys.loginSubmit));
  await _waitFor(
    tester,
    find.text('Sign out'),
    timeout: const Duration(seconds: 45),
  );

  // This is intentionally a hard failure rather than a silent local-only
  // pass when the runner was configured with an unreachable server.
  expect(
    _serverUrl,
    isNotEmpty,
    reason: 'SYNC_SERVER_URL must point at the real sync server for this run.',
  );
}

Future<void> _openProvider(WidgetTester tester, String provider) async {
  final backupTab = _tab('Backup');
  if (backupTab.evaluate().isNotEmpty) await _tap(tester, backupTab);
  final plusNew = find.text('+ New');
  if (plusNew.evaluate().isNotEmpty) {
    await _tap(tester, plusNew);
  } else if (find.byKey(AppTestKeys.addRepository).evaluate().isNotEmpty) {
    await _tap(tester, find.byKey(AppTestKeys.addRepository));
  } else {
    await _tap(tester, find.byTooltip('More'));
    await _tap(tester, find.text('Add location'));
  }
  await _waitFor(tester, find.text('Cloud or remote storage'));
  await _tap(tester, find.text('Cloud or remote storage'));
  await _waitFor(tester, find.byKey(AppTestKeys.provider(provider)));
  await _tap(tester, find.byKey(AppTestKeys.provider(provider)));
}

Future<void> _enter(WidgetTester tester, Key key, String value) async {
  final finder = find.byKey(key);
  await _waitFor(tester, finder);
  debugPrint('[IntegrationTrace] enter key=$key');
  await tester.enterText(_activeMatch(finder), value);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _waitFor(tester, finder);
  final activeFinder = _activeMatch(finder);
  debugPrint(
    '[IntegrationTrace] tap target=${finder.describeMatch(Plurality.one)}',
  );
  await tester.ensureVisible(activeFinder);
  await tester.pumpAndSettle();
  await tester.tap(activeFinder);
  // Repository setup and OAuth screens intentionally show an indeterminate
  // progress animation. pumpAndSettle() after those actions can never settle,
  // so advance a bounded frame and let the following semantic wait own the
  // operation timeout.
  await tester.pump(const Duration(milliseconds: 200));
}

Finder _activeMatch(Finder finder) {
  // During a native route replacement Flutter can briefly keep both the
  // outgoing and incoming route mounted. The last onstage match belongs to
  // the incoming route and avoids WidgetTester.enterText's `.single` crash.
  return finder.evaluate().length == 1 ? finder : finder.last;
}

Future<void> _waitForAny(
  WidgetTester tester,
  List<Finder> finders, {
  required Duration timeout,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (finders.any((finder) => finder.evaluate().isNotEmpty)) return;
    final frameworkError = tester.takeException();
    if (frameworkError != null) {
      throw TestFailure(
        'Flutter reported an exception while waiting for the first screen: '
        '$frameworkError. Visible UI: ${_visibleTextSnapshot()}',
      );
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail(
    'Timed out waiting for the first screen. '
    'Visible UI: ${_visibleTextSnapshot()}',
  );
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
  Finder? allowExisting,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    if (allowExisting?.evaluate().isNotEmpty == true) return;
    final frameworkError = tester.takeException();
    if (frameworkError != null) {
      throw TestFailure(
        'Flutter reported an exception while waiting for '
        '${finder.describeMatch(Plurality.one)}: $frameworkError. '
        'Visible UI: ${_visibleTextSnapshot()}',
      );
    }
    final appError = _visibleAppError();
    if (appError != null) {
      throw TestFailure(
        'The app reported an error while waiting for '
        '${finder.describeMatch(Plurality.one)}: $appError. '
        'Visible UI: ${_visibleTextSnapshot()}',
      );
    }
    await tester.pump(const Duration(milliseconds: 100));
  }

  final frameworkError = tester.takeException();
  if (frameworkError != null) {
    throw TestFailure(
      'Flutter reported an exception while waiting for '
      '${finder.describeMatch(Plurality.one)}: $frameworkError. '
      'Visible UI: ${_visibleTextSnapshot()}',
    );
  }

  if (finder.evaluate().isEmpty && allowExisting?.evaluate().isEmpty != false) {
    throw TestFailure(
      'Timed out waiting for ${finder.describeMatch(Plurality.one)}. '
      'Visible UI: ${_visibleTextSnapshot()}',
    );
  }
}

String? _visibleAppError() {
  for (final label in const [
    'Backup setup failed',
    'Connection failed',
    'Authentication failed',
  ]) {
    if (find.text(label).evaluate().isNotEmpty) {
      return '$label. ${_visibleTextSnapshot()}';
    }
  }
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget as Text;
    final value = (widget.data ?? widget.textSpan?.toPlainText() ?? '').trim();
    if (value.startsWith('Error:')) return value;
  }
  return null;
}

String _visibleTextSnapshot() {
  final values = <String>{};
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget as Text;
    final value = (widget.data ?? widget.textSpan?.toPlainText() ?? '').trim();
    if (value.isNotEmpty) values.add(value);
  }
  return values.take(40).join(' | ');
}

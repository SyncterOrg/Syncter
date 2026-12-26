import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/core/ignore/pending_ignore_ask.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_ignore_rules_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_ignore_sheets.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../../support/text_fit.dart';

ThemeData _dark() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

const _phones = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 900),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: _dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  testWidgets('Never back up card draws the design rows and heights', (
    tester,
  ) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneIgnoreRulesCard(
            entries: [
              ExcludeEntry.path('/Users/me/Videos/raw'),
              ExcludeEntry.pattern('*.tmp'),
              ExcludeEntry.pattern('node_modules'),
            ],
            showGitignore: true,
            showStignore: true,
            followGitignore: true,
          ),
        ),
      ),
    );
    final card = tester.getRect(find.byType(ToneIgnoreRulesCard));
    expect(card.width, 342);
    // 3 entries × 52 + Add path 64 + two switch rows 64.
    expect(card.height, 52 * 3 + 64 + 64 * 2);
    final first = tester.getRect(find.text('*.tmp'));
    expect(first.left - card.left, 16);
    final add = tester.getRect(find.text('Add path'));
    expect(add.left - card.left, 46);
    expect(
      tester.getRect(find.text('Choose a folder, or type a pattern.')).left -
          card.left,
      46,
    );
    final switches = find.text('Follow .gitignore rules');
    expect(switches, findsOneWidget);
    expect(find.text('Follow .stignore rules'), findsOneWidget);
    final switchRow = tester.getRect(switches);
    // Entry rows 52, add row 64: the first switch row starts at 220.
    expect(switchRow.top - card.top, closeTo(52 * 3 + 64 + 64 / 2 - 10, 1.5));
  });

  testWidgets('follow switches are hidden until their file is found', (
    tester,
  ) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneIgnoreRulesCard(entries: [ExcludeEntry.pattern('*.tmp')]),
        ),
      ),
    );
    expect(find.text('Follow .gitignore rules'), findsNothing);
    expect(find.text('Follow .stignore rules'), findsNothing);
  });

  testWidgets('card height uses 56 px entry rows on computers', (tester) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 860,
          child: ToneIgnoreRulesCard(
            entries: [ExcludeEntry.pattern('*.tmp')],
            entryHeight: 56,
          ),
        ),
      ),
      size: const Size(1440, 900),
    );
    final card = tester.getRect(find.byType(ToneIgnoreRulesCard));
    expect(card.height, 56 + 64);
  });

  testWidgets('rules line names entries and followed files, or says none', (
    tester,
  ) async {
    const rules = ExcludeRules(
      entries: [
        ExcludeEntry.path('/a'),
        ExcludeEntry.pattern('*.tmp'),
        ExcludeEntry.pattern('node_modules'),
      ],
      followGitignore: true,
    );
    expect(
      ToneIgnoreRulesCard.rulesLine(rules, sync: false),
      'Never backs up 3 paths · Follows .gitignore',
    );
    expect(
      ToneIgnoreRulesCard.rulesLine(rules, sync: true),
      'Never syncs 3 paths · Follows .gitignore',
    );
    expect(
      ToneIgnoreRulesCard.rulesLine(const ExcludeRules.empty(), sync: false),
      'No exclude rules',
    );
    expect(
      ToneIgnoreRulesCard.rulesLine(
        const ExcludeRules(
          entries: [ExcludeEntry.pattern('*.tmp')],
          followGitignore: true,
          followStignore: true,
        ),
        sync: true,
      ),
      'Never syncs 1 path · Follows .gitignore and .stignore',
    );
  });

  testWidgets('quiet note always shows the .syncterignore line', (
    tester,
  ) async {
    var tapped = 0;
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneIgnoreRulesNote(onHowItWorks: () => tapped++),
        ),
      ),
    );
    expect(
      find.text('.syncterignore files are always followed.'),
      findsOneWidget,
    );
    expect(find.text('How it works'), findsOneWidget);
    await tester.tap(find.text('How it works'));
    expect(tapped, 1);
  });

  testWidgets('How it works opens the ignore-rules docs page', (tester) async {
    final previous = UrlLauncherPlatform.instance;
    final launcher = _FakeLauncher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previous);
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneIgnoreRulesNote(
            onHowItWorks: () => ToneIgnoreRulesNote.openDocs(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('How it works'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(
      launcher.launched,
      'https://syncter.com/docs/consumer/ignore-rules/',
    );
  });

  testWidgets('Add path shows both rows, then Type a pattern names the sheet', (
    tester,
  ) async {
    ExcludeEntry? added;
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  added = await showAddPathFlow(
                    context,
                    allowPath: true,
                    canRead: (_) async => true,
                    pickPath: (_) async => '/picked ', // a real name
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Add path'), findsOneWidget);
    expect(find.text('Choose a file or folder'), findsOneWidget);
    expect(find.text('Type a pattern'), findsOneWidget);

    await tester.tap(find.text('Choose a file or folder'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a file'), findsOneWidget);
    expect(find.text('Choose a folder'), findsOneWidget);
    await tester.tap(find.text('Choose a folder'));
    await tester.pumpAndSettle();
    expect(added, const ExcludeEntry.path('/picked '));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('Add path offers a phone no file, only a folder', (tester) async {
    ExcludeEntry? added;
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            added = await showAddPathFlow(
              context,
              allowPath: true,
              canRead: (_) async => true,
              pickPath: (file) async => file ? '/cache/copy.txt' : '/DCIM/raw',
            );
          },
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('file'), findsNothing);
    expect(find.text('Type a pattern'), findsOneWidget);

    await tester.tap(find.text('Choose a folder'));
    await tester.pumpAndSettle();
    expect(added, const ExcludeEntry.path('/DCIM/raw'));
  }, variant: _phones);

  testWidgets('Type a pattern adds the trimmed value once not empty', (
    tester,
  ) async {
    ExcludeEntry? added;
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  added = await showAddPathFlow(
                    context,
                    allowPath: false,
                    canRead: (pattern) async => !pattern.contains('['),
                    pickPath: (_) async => null,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // The web build has no path row.
    expect(find.text('Choose a file or folder'), findsNothing);
    await tester.tap(find.text('Type a pattern'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Patterns match file and folder names, like *.tmp, node_modules or '
        'build/**.',
      ),
      findsOneWidget,
    );
    expect(find.text('ADD'), findsOneWidget);
    // A pattern that no backup can read stays in the sheet until it changes.
    const refused =
        "This pattern can't be read. Check its brackets and backslashes.";
    await tester.enterText(find.byType(TextField), 'photo[1');
    await tester.pump();
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(find.text(refused), findsOneWidget);
    expect(added, isNull);

    await tester.enterText(find.byType(TextField), '  build/**  ');
    await tester.pump();
    expect(find.text(refused), findsNothing);
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(added, const ExcludeEntry.pattern('build/**'));
  });

  testWidgets('ask-once cannot be dismissed and answers through its buttons', (
    tester,
  ) async {
    bool? answer;
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showIgnoreAskSheet(
                  context,
                  type: IgnoreFileType.gitignore,
                  sync: false,
                  onAnswer: (value) => answer = value,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Follow .gitignore rules?'), findsOneWidget);
    expect(
      find.text(
        'Skip files that .gitignore lists. You can change this later in '
        'settings.',
      ),
      findsOneWidget,
    );
    // Tapping the scrim leaves the question open.
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('Follow .gitignore rules?'), findsOneWidget);
    await tester.tap(find.text('BACK UP EVERYTHING'));
    await tester.pumpAndSettle();
    expect(answer, isFalse);
    expect(find.text('Follow .gitignore rules?'), findsNothing);
  });

  testWidgets('problems sheet lists skipped and ignore files then Edit rules', (
    tester,
  ) async {
    var edited = 0;
    final problems = [
      const IgnoreProblem(
        file: '/Users/me/Work/.gitignore',
        kind: IgnoreProblemKind.invalidLine,
        line: 3,
      ),
      const IgnoreProblem(
        file: '/Users/me/Work/.stignore',
        kind: IgnoreProblemKind.unreadable,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showIgnoreProblemsSheet(
                  context,
                  problems: problems,
                  sync: false,
                  finishedAt: DateTime.now(),
                  onEditRules: () => edited++,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Completed with warnings'), findsOneWidget);
    expect(find.textContaining('Your version was saved.'), findsOneWidget);
    expect(find.text('IGNORE FILES'), findsOneWidget);
    expect(find.text('Line 3 · This line can\'t be read'), findsOneWidget);
    expect(find.text("This file can't be read"), findsOneWidget);
    expect(find.text('Edit rules'), findsOneWidget);
    await tester.tap(find.text('Edit rules'));
    await tester.pumpAndSettle();
    expect(edited, 1);
    expect(find.text('Completed with warnings'), findsNothing);
  });

  testWidgets('problems line is amber and opens the sheet', (tester) async {
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneIgnoreProblemsLine(
            problems: const [
              IgnoreProblem(
                file: '/x/.gitignore',
                kind: IgnoreProblemKind.unreadable,
              ),
            ],
            finishedAt: DateTime.now(),
          ),
        ),
      ),
    );
    final text = tester.widget<Text>(find.text('1 ignore-file problem · View'));
    expect(text.style?.color, ToneRole.amber.accent(Brightness.dark));
    expect(text.style?.fontSize, 12.5);
    await tester.tap(find.text('1 ignore-file problem · View'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Completed with warnings'), findsOneWidget);
    expect(find.byKey(toneSheetKey), findsOneWidget);
  });

  testWidgets('presenter shows one ask at a time and follows the answer', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(pendingIgnoreAskControllerProvider, (_, _) {});
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: _dark(),
          home: IgnoreAskPresenter(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () {
                    container
                        .read(pendingIgnoreAskControllerProvider.notifier)
                        .askSyncPair(
                          pair: SyncPair(
                            id: 'pair-1',
                            repositoryId: 'repo-1',
                            name: 'Docs',
                            createdAt: DateTime(2026),
                            updatedAt: DateTime(2026),
                          ),
                          type: IgnoreFileType.stignore,
                        );
                  },
                  child: const Text('ask'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ask'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Follow .stignore rules?'), findsOneWidget);
    expect(find.text('SYNC EVERYTHING'), findsOneWidget);
    // The sheet slides in over 240 ms; press once it has landed.
    await tester.pump(const Duration(milliseconds: 240));
    await tester.tap(find.text('FOLLOW RULES'));
    await tester.pumpAndSettle();
    expect(find.text('Follow .stignore rules?'), findsNothing);
  });

  testWidgets('card and sheets hold at 320 px with 1.3x text', (tester) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 288,
          child: ToneIgnoreRulesCard(
            entries: [
              ExcludeEntry.path('/Users/me/Videos/raw'),
              ExcludeEntry.pattern('node_modules'),
            ],
            showGitignore: true,
            showStignore: true,
          ),
        ),
      ),
      size: const Size(320, 700),
      textScale: 1.3,
    );
    expectNoEllipsizedText(tester);
  });
}

class _FakeLauncher extends UrlLauncherPlatform {
  String? launched;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched = url;
    return true;
  }

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> supportsMode(PreferredLaunchMode mode) async => true;
}

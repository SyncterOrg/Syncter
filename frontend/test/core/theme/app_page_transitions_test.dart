import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_page_transitions.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/theme/app_tokens.dart';

Widget _app({bool reducedMotion = false}) {
  return MaterialApp(
    theme: AppThemeBuilder.build(
      preset: AppThemeCatalog.presets.first,
      brightness: Brightness.dark,
    ),
    builder: (context, child) {
      if (!reducedMotion) return child!;
      return MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      );
    },
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('second')),
              ),
            ),
            child: const Text('home'),
          ),
        ),
      ),
    ),
  );
}

Finder _slideAboveText(String text) {
  return find.ancestor(
    of: find.text(text),
    matching: find.byType(SlideTransition),
  );
}

void main() {
  testWidgets('every MaterialPageRoute uses the 280 ms builder', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('home'));
    await tester.pump();
    final route = MaterialPageRoute<void>(builder: (_) => const Text('third'));
    tester.state<NavigatorState>(find.byType(Navigator)).push(route);
    await tester.pump();

    expect(route.transitionDuration, AppMotion.page);
    expect(route.transitionDuration, const Duration(milliseconds: 280));
    expect(route.reverseTransitionDuration, const Duration(milliseconds: 210));
    expect(
      AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: Brightness.dark,
      ).pageTransitionsTheme.builders[TargetPlatform.android],
      isA<AppPageTransitionsBuilder>(),
    );
  });

  testWidgets('the new page slides in from the trailing edge and the old one '
      'drifts back about 30% and dims', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('home'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    // The outermost slide is the enter; the inner one drifts with the cover.
    final enterStart = tester.widget<SlideTransition>(
      _slideAboveText('second').last,
    );
    expect(enterStart.position.value.dx, closeTo(1, 0.05));

    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SlideTransition>(_slideAboveText('second').last)
          .position
          .value,
      Offset.zero,
    );
    // The page under the new one is the nearest slide above 'home'.
    // The covered page is offstage, so its finders must look past offstage.
    final drift = tester.widget<SlideTransition>(
      find
          .ancestor(
            of: find.text('home', skipOffstage: false),
            matching: find.byType(SlideTransition, skipOffstage: false),
          )
          .first,
    );
    expect(drift.position.value.dx, closeTo(-0.3, 0.01));
  });

  testWidgets('reduced motion leaves only a fade on pushed pages', (
    tester,
  ) async {
    await tester.pumpWidget(_app(reducedMotion: true));
    await tester.tap(find.text('home'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));

    expect(_slideAboveText('second'), findsNothing);
    expect(
      find.ancestor(
        of: find.text('second'),
        matching: find.byType(FadeTransition),
      ),
      findsWidgets,
    );

    await tester.pumpAndSettle();
    expect(find.text('second'), findsOneWidget);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('the back swipe pops on ${platform.name}', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(_app());
      await tester.tap(find.text('home'));
      await tester.pumpAndSettle();

      // Past half the width: the page pops rather than settling back.
      await tester.dragFrom(const Offset(4, 300), const Offset(560, 0));
      await tester.pumpAndSettle();

      expect(find.text('second'), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });
  }

  testWidgets('desktop keeps button back and has no edge swipe', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(_app());
    await tester.tap(find.text('home'));
    await tester.pumpAndSettle();

    await tester.dragFrom(const Offset(4, 300), const Offset(560, 0));
    await tester.pumpAndSettle();

    expect(find.text('second'), findsOneWidget);
  });
}

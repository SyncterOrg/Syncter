import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/accessible_modal.dart';
import 'package:syncter/src/core/widgets/app_shell.dart';

void main() {
  group('accessible theme', () {
    for (final brightness in Brightness.values) {
      test('$brightness secondary text and controls meet contrast floors', () {
        final theme = AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: brightness,
        );
        final tokens = theme.extension<AppThemeTokens>()!;
        final surface = theme.colorScheme.surface;
        final secondaryText = Color.alphaBlend(
          theme.colorScheme.onSurface.withValues(alpha: tokens.mutedLow),
          surface,
        );
        final enabledBorder =
            theme.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
        final controlEdge = Color.alphaBlend(
          enabledBorder.borderSide.color,
          surface,
        );

        expect(
          _contrastRatio(secondaryText, surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(_contrastRatio(controlEdge, surface), greaterThanOrEqualTo(3));

        final minimumSize = theme.iconButtonTheme.style?.minimumSize?.resolve(
          const <WidgetState>{},
        );
        expect(minimumSize?.width, greaterThanOrEqualTo(48));
        expect(minimumSize?.height, greaterThanOrEqualTo(48));
      });
    }
  });

  testWidgets('custom modal owns route semantics and announces status', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            ModalBackground(
              modalActive: true,
              child: Semantics(
                label: 'Background action',
                child: TextButton(onPressed: null, child: Text('Background')),
              ),
            ),
            const AccessibleModal(
              label: 'Backup progress',
              child: AccessibleStatus(
                message: 'Uploading file 2 of 4',
                child: Text('Uploading'),
              ),
            ),
          ],
        ),
      ),
    );

    expect(find.bySemanticsLabel('Background action'), findsNothing);
    expect(find.bySemanticsLabel('Backup progress'), findsOneWidget);
    expect(find.bySemanticsLabel('Uploading file 2 of 4'), findsOneWidget);

    final statusNode = tester.getSemantics(find.byType(AccessibleStatus));
    expect(statusNode.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
    semantics.dispose();
  });

  testWidgets('navigation adapts across iOS, Android, and wide windows', (
    tester,
  ) async {
    Future<void> pumpShell({
      required TargetPlatform platform,
      required Size size,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform),
          themeAnimationDuration: Duration.zero,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: AppShell(
            onDestinationSelected: (_) {},
            child: const ColoredBox(
              color: Colors.transparent,
              child: Text('Private storage'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await pumpShell(platform: TargetPlatform.iOS, size: const Size(390, 844));
    expect(find.byType(CupertinoTabBar), findsOneWidget);

    await pumpShell(
      platform: TargetPlatform.android,
      size: const Size(360, 640),
    );
    expect(find.byType(NavigationBar), findsOneWidget);

    await pumpShell(
      platform: TargetPlatform.android,
      size: const Size(1024, 720),
    );
    expect(find.byType(NavigationRail), findsOneWidget);

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

double _contrastRatio(Color a, Color b) {
  final lighter = a.computeLuminance() > b.computeLuminance() ? a : b;
  final darker = identical(lighter, a) ? b : a;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}

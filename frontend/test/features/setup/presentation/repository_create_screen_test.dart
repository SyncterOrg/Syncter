import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/setup/presentation/repository_create_screen.dart';

void main() {
  final connection = Connection(
    id: 'connection-1',
    provider: 's3',
    displayName: 'Test bucket',
    rcloneConfig: '{"type":"s3"}',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  testWidgets(
    'create mode hides the password field and connect mode asks for the existing key',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.dark,
            ),
            home: RepositoryCreateScreen(connection: connection),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Existing backup password'), findsNothing);
      expect(find.byKey(AppTestKeys.repositoryPassword), findsNothing);
      expect(find.textContaining('random encryption key'), findsOneWidget);
      expect(find.text('Create repository'), findsOneWidget);

      await tester.tap(find.text('Connect an existing backup'));
      await tester.pump();

      expect(find.text('Existing backup password'), findsOneWidget);
      expect(find.byKey(AppTestKeys.repositoryPassword), findsOneWidget);
      expect(find.text('Connect existing backup'), findsOneWidget);
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' show AppDatabase;
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/sharing/presentation/rclone_share_screen.dart';

class _FailingConnectionService extends ConnectionService {
  _FailingConnectionService() : super(AppDatabase());

  @override
  Future<List<Connection>> getAllConnections() async {
    throw Exception('offline');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('rclone link form shows fields and the connection load error', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionServiceProvider.overrideWithValue(
            _FailingConnectionService(),
          ),
        ],
        child: const MaterialApp(home: RcloneShareScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('rclone public link'), findsOneWidget);
    expect(
      find.text(
        'Anyone with the link can open this file. It is not encrypted.',
      ),
      findsOneWidget,
    );
    expect(find.text('Choose file'), findsOneWidget);
    expect(find.text('Destination connection'), findsOneWidget);
    expect(find.text('Destination path'), findsOneWidget);
    expect(find.text('Expires in days'), findsOneWidget);
    expect(find.text('CREATE LINK'), findsOneWidget);
    expect(
      find.text(
        'Your saved connections could not be loaded. Check the connection and try again.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Create link validates its required fields inline', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionServiceProvider.overrideWithValue(
            _FailingConnectionService(),
          ),
        ],
        child: const MaterialApp(home: RcloneShareScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('CREATE LINK'));
    await tester.pump();
    expect(find.text('Choose a file, connection and path.'), findsOneWidget);
  });
}

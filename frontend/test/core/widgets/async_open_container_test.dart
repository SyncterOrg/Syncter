import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/async_open_container.dart';

void main() {
  testWidgets('a card opens its page only after the lookup resolves', (
    tester,
  ) async {
    final lookup = Completer<Widget?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AsyncOpenContainer(
            closedBuilder: (context, onTap) =>
                TextButton(onPressed: onTap, child: const Text('pair card')),
            resolve: () => lookup.future,
          ),
        ),
      ),
    );

    await tester.tap(find.text('pair card'));
    await tester.pumpAndSettle();
    expect(find.text('pair page'), findsNothing);

    lookup.complete(const Scaffold(body: Text('pair page')));
    await tester.pumpAndSettle();
    expect(find.text('pair page'), findsOneWidget);
  });

  testWidgets('a card stays closed when the lookup finds nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AsyncOpenContainer(
            closedBuilder: (context, onTap) =>
                TextButton(onPressed: onTap, child: const Text('pair card')),
            resolve: () async => null,
          ),
        ),
      ),
    );

    await tester.tap(find.text('pair card'));
    await tester.pumpAndSettle();
    expect(find.text('pair card'), findsOneWidget);
    expect(find.byType(Navigator), findsOneWidget);
  });
}

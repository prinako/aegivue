import 'dart:async';

import 'package:aegivue/shared/widgets/app_header_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('disables refresh while the current refresh is pending', (
    tester,
  ) async {
    final pending = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppHeaderWidget(
            title: 'Recordings',
            onRefresh: () {
              calls++;
              return pending.future;
            },
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pump();
    await tester.tap(find.byTooltip('Refresh'), warnIfMissed: false);

    expect(calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    pending.complete();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'renders narrow layout without overflow under large text scaling',
    (tester) async {
      tester.view.physicalSize = const Size(500, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: AppHeaderWidget(
              title: 'Recordings',
              onRefresh: () async {},
              onAdd: () {},
              actions: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [Text('All cameras')],
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Recordings'), findsOneWidget);
      expect(find.text('All cameras'), findsOneWidget);
    },
  );
}

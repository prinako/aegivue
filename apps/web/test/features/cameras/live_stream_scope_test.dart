import 'package:aegivue/features/cameras/presentation/live_stream_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('defaults to active when no LiveStreamScope ancestor exists', (
    tester,
  ) async {
    late bool active;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            active = LiveStreamScope.isActiveOf(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(active, isTrue);
  });

  testWidgets('disables live streams when LiveStreamScope is inactive', (
    tester,
  ) async {
    final values = <bool>[];
    Widget buildTree(bool active) => MaterialApp(
      home: LiveStreamScope(
        active: active,
        child: Builder(
          builder: (context) {
            values.add(LiveStreamScope.isActiveOf(context));
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    await tester.pumpWidget(buildTree(true));
    await tester.pumpWidget(buildTree(false));
    await tester.pumpWidget(buildTree(true));

    expect(values, [true, false, true]);
  });

  testWidgets('disables live streams when TickerMode is disabled', (
    tester,
  ) async {
    late bool active;
    await tester.pumpWidget(
      MaterialApp(
        home: TickerMode(
          enabled: false,
          child: LiveStreamScope(
            active: true,
            child: Builder(
              builder: (context) {
                active = LiveStreamScope.isActiveOf(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    expect(active, isFalse);
  });
}

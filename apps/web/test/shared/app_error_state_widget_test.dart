import 'package:aegivue/core/api/api_exception.dart';
import 'package:aegivue/shared/widgets/app_error_state_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('identifies Aegivue when the initial load fails', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppErrorStateWidget(onRetry: () async {})),
      ),
    );

    expect(find.text('Unable to load Aegivue data'), findsOneWidget);
  });

  testWidgets('renders ApiException message detail when provided', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppErrorStateWidget(
            onRetry: () async {},
            error: const ApiException(502, 'Media backend unreachable'),
          ),
        ),
      ),
    );

    expect(find.text('Unable to load Aegivue data'), findsOneWidget);
    expect(find.text('Media backend unreachable'), findsOneWidget);
  });

  testWidgets(
    'falls back to HTTP status code when ApiException has no message',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppErrorStateWidget(
              onRetry: () async {},
              error: const ApiException(503),
            ),
          ),
        ),
      );

      expect(find.text('HTTP 503'), findsOneWidget);
    },
  );

  testWidgets('supports custom message and generic error details', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppErrorStateWidget(
            onRetry: () async {},
            message: 'Unable to load recordings',
            error: StateError('connection reset'),
          ),
        ),
      ),
    );

    expect(find.text('Unable to load recordings'), findsOneWidget);
    expect(find.text('Bad state: connection reset'), findsOneWidget);
  });
}

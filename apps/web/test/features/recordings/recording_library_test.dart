@TestOn('browser')
library;

import 'dart:async';

import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/domain/camera_connection.dart';
import 'package:aegivue/features/cameras/domain/camera_motion_config.dart';
import 'package:aegivue/features/cameras/domain/camera_recording_config.dart';
import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_card.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_date_filter_control.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_details_dialog.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_header_actions.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('builds only visible recording cards', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final recordings = List.generate(
      100,
      (index) => Recording(
        id: 'recording-$index',
        cameraId: 'camera-$index',
        startTime: DateTime.utc(2026, 10, 1),
        container: 'mp4',
        playbackUrl: '/recording-$index.mp4',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: recordings,
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
          ),
        ),
      ),
    );

    expect(find.byType(RecordingCard), findsWidgets);
    expect(find.byType(RecordingCard).evaluate().length, lessThan(20));
  });

  testWidgets('removes the redundant recording heading and toolbar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: const [],
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
            cameras: const [_frontDoor],
          ),
        ),
      ),
    );

    expect(find.text('Recording library'), findsNothing);
    expect(find.text('Filter by date'), findsNothing);
    expect(find.text('All cameras'), findsNothing);
  });

  testWidgets('requests one next page while a near-bottom load is pending', (
    tester,
  ) async {
    final pending = Completer<void>();
    var loadMoreCalls = 0;
    final recordings = List.generate(
      30,
      (index) => Recording(
        id: 'recording-$index',
        cameraId: 'camera-$index',
        startTime: DateTime.utc(2026, 10, 1),
        container: 'mp4',
        playbackUrl: '/recording-$index.mp4',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: recordings,
            onRefresh: () async {},
            onLoadMore: () {
              loadMoreCalls++;
              return pending.future;
            },
            onSetExpiry: (_, _) async => null,
            hasMore: true,
            loadingMore: false,
            updatingExpiry: false,
          ),
        ),
      ),
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -10000));
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
    await tester.pump();

    expect(loadMoreCalls, 1);
    pending.complete();
  });

  testWidgets('shows the empty state', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: const [],
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
          ),
        ),
      ),
    );

    expect(find.text('No finalized recordings yet.'), findsOneWidget);
    expect(find.text('Filter by date'), findsNothing);
  });

  testWidgets('applies the date range from the filter dialog', (tester) async {
    final from = DateTime(2026, 10, 17);
    final to = DateTime(2026, 10, 17, 23, 59, 59, 999, 999);
    DateTime? appliedFrom;
    DateTime? appliedTo;

    await tester.pumpWidget(
      _header(
        filterFrom: from,
        filterTo: to,
        onApplyDateFilter: ({from, to}) async {
          appliedFrom = from;
          appliedTo = to;
        },
      ),
    );

    expect(find.text('17 Oct 2026 – 17 Oct 2026'), findsOneWidget);
    await tester.tap(find.text('17 Oct 2026 – 17 Oct 2026'));
    await tester.pumpAndSettle();

    expect(find.text('Filter recordings'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('recording-filter-from-date')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('recording-filter-to-time')),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();

    expect(appliedFrom, from);
    expect(appliedTo, to);
  });

  testWidgets('clears an active date filter', (tester) async {
    var clearCalls = 0;
    await tester.pumpWidget(
      _header(
        filterFrom: DateTime(2026, 10, 17),
        onClearDateFilter: () async => clearCalls++,
      ),
    );

    await tester.tap(find.byTooltip('Clear date filter'));
    await tester.pump();

    expect(clearCalls, 1);
  });

  testWidgets('shows a filtered empty state', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: const [],
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
            selectedCameraIds: const {'front-door'},
            cameras: const [_frontDoor],
          ),
        ),
      ),
    );

    expect(
      find.text('No recordings match the active filters.'),
      findsOneWidget,
    );
  });

  testWidgets('shows the end-of-list message', (tester) async {
    final recording = Recording(
      id: 'recording-1',
      cameraId: 'front-door',
      startTime: DateTime.utc(2026, 10, 1),
      container: 'mp4',
      playbackUrl: '/recording.mp4',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: [recording],
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
          ),
        ),
      ),
    );

    expect(find.text('All recordings loaded'), findsOneWidget);
  });

  testWidgets('uses responsive recording grid columns', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final recordings = List.generate(
      20,
      (index) => Recording(
        id: 'recording-$index',
        cameraId: 'camera-$index',
        startTime: DateTime.utc(2026, 10, 1),
        container: 'mp4',
        playbackUrl: '/recording-$index.mp4',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: recordings,
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
          ),
        ),
      ),
    );

    SliverGridDelegateWithFixedCrossAxisCount delegate() =>
        tester.widget<SliverGrid>(find.byType(SliverGrid)).gridDelegate
            as SliverGridDelegateWithFixedCrossAxisCount;

    expect(delegate().crossAxisCount, 2);

    tester.view.physicalSize = const Size(1280, 600);
    await tester.pump();

    expect(delegate().crossAxisCount, 4);
  });

  testWidgets('opens a recording in a dialog', (tester) async {
    final recording = Recording(
      id: 'recording-1',
      cameraId: 'front-door',
      startTime: DateTime.now(),
      container: 'mp4',
      playbackUrl: '/recording.mp4',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: [recording],
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
          ),
        ),
      ),
    );

    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('front-door'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byTooltip('Close player'), findsOneWidget);
  });

  testWidgets('disables expiry changes for protected recordings', (
    tester,
  ) async {
    final recording = Recording(
      id: 'recording-1',
      cameraId: 'front-door',
      startTime: DateTime.now(),
      container: 'mp4',
      playbackUrl: '/recording.mp4',
      protected: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingLibrary(
            recordings: [recording],
            onRefresh: () async {},
            onLoadMore: () async {},
            onSetExpiry: (_, _) async => null,
            hasMore: false,
            loadingMore: false,
            updatingExpiry: false,
          ),
        ),
      ),
    );

    await tester.tap(find.text('front-door'));
    await tester.pump();

    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.event_available_outlined),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets(
    'opens the expiry picker when the current expiry is later today',
    (tester) async {
      final now = DateTime.now();
      final recording = Recording(
        id: 'recording-1',
        cameraId: 'front-door',
        startTime: now.subtract(const Duration(minutes: 5)),
        container: 'mp4',
        playbackUrl: '/recording.mp4',
        expiresAt: DateTime(now.year, now.month, now.day, 23, 59, 59),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecordingLibrary(
              recordings: [recording],
              onRefresh: () async {},
              onLoadMore: () async {},
              onSetExpiry: (_, _) async => null,
              hasMore: false,
              loadingMore: false,
              updatingExpiry: false,
            ),
          ),
        ),
      );

      await tester.tap(find.text('front-door'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Change expiry date'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Choose expiry date'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    },
  );

  testWidgets(
    'RecordingDetailsDialog displays cameraName and updates expiry in place',
    (tester) async {
      final original = Recording(
        id: 'recording-1',
        cameraId: 'front-door',
        startTime: DateTime(2026, 10, 18, 12),
        container: 'mp4',
        playbackUrl: '/recording.mp4',
      );
      final updated = Recording(
        id: 'recording-1',
        cameraId: 'front-door',
        startTime: DateTime(2026, 10, 18, 12),
        container: 'mp4',
        playbackUrl: '/recording.mp4',
        expiresAt: DateTime(2026, 10, 25, 23, 59, 59),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => RecordingDetailsDialog(
                    recording: original,
                    cameraName: 'Front Door',
                    onSetExpiry: () async => updated,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Front Door'), findsOneWidget);
      expect(
        find.text('Retention: Keep indefinitely', findRichText: true),
        findsOne,
      );

      await tester.tap(find.byTooltip('Set expiry date'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.text('Retention: Expires 25/10/2026', findRichText: true),
        findsOne,
      );
    },
  );

  testWidgets(
    'RecordingCard displays friendly camera name and removes redundant play icon',
    (tester) async {
      final recording = Recording(
        id: 'recording-1',
        cameraId: 'front-door',
        startTime: DateTime(2026, 10, 18, 12),
        container: 'mp4',
        playbackUrl: '/recording.mp4',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: RecordingCard(
                recording: recording,
                cameraName: 'Front Door',
                selected: false,
                onTap: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Front Door'), findsOneWidget);
      expect(find.text('front-door'), findsNothing);
      expect(find.byIcon(Icons.play_circle_outline_rounded), findsNothing);
      expect(find.byTooltip('Download recording'), findsOneWidget);
    },
  );

  testWidgets('RecordingDateFilterControl applies quick presets', (
    tester,
  ) async {
    final fixedNow = DateTime(2026, 10, 18, 14, 30);
    DateTime? appliedFrom;
    DateTime? appliedTo;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecordingDateFilterControl(
            from: null,
            to: null,
            now: () => fixedNow,
            onApply: ({from, to}) async {
              appliedFrom = from;
              appliedTo = to;
            },
            onClear: () async {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('Filter by date'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Today'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();

    expect(appliedFrom, DateTime(2026, 10, 18));
    expect(
      appliedTo,
      DateTime(2026, 10, 19).subtract(const Duration(microseconds: 1)),
    );

    await tester.tap(find.text('Filter by date'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Last 24h'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();

    final expectedStart = fixedNow.subtract(const Duration(hours: 24));
    expect(
      appliedFrom,
      DateTime(
        expectedStart.year,
        expectedStart.month,
        expectedStart.day,
        expectedStart.hour,
        expectedStart.minute,
      ),
    );
    expect(appliedTo, DateTime(2026, 10, 18, 14, 30));

    await tester.tap(find.text('Filter by date'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Last 7 days'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();

    expect(appliedFrom, DateTime(2026, 10, 12));
    expect(
      appliedTo,
      DateTime(2026, 10, 19).subtract(const Duration(microseconds: 1)),
    );
  });
}

Widget _header({
  DateTime? filterFrom,
  DateTime? filterTo,
  Future<void> Function({DateTime? from, DateTime? to})? onApplyDateFilter,
  Future<void> Function()? onClearDateFilter,
}) => MaterialApp(
  home: Scaffold(
    body: RecordingHeaderActions(
      view: RecordingLibraryView.grid,
      onSelectView: (_) {},
      filterFrom: filterFrom,
      filterTo: filterTo,
      onApplyDateFilter:
          onApplyDateFilter ?? ({DateTime? from, DateTime? to}) async {},
      onClearDateFilter: onClearDateFilter ?? () async {},
      cameras: const [_frontDoor],
      camerasLoading: false,
      cameraError: null,
      selectedCameraIds: const {},
      onApplyCameraFilter: (_) async {},
      onClearCameraFilter: () async {},
    ),
  ),
);

const _frontDoor = Camera(
  id: 'front-door',
  name: 'Front Door',
  enabled: false,
  connection: CameraConnection(
    host: 'camera.local',
    port: 554,
    mainStream: '/stream',
  ),
  recording: CameraRecordingConfig(
    enabled: true,
    mode: 'continuous',
    preEventSeconds: 5,
    postEventSeconds: 15,
  ),
  motion: CameraMotionConfig(
    enabled: false,
    stream: 'sub',
    fps: 5,
    sensitivity: 0.65,
  ),
);

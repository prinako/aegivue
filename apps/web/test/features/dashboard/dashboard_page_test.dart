@TestOn('browser')
library;

import 'package:aegivue/app/app.dart';
import 'package:aegivue/app/app_router.dart';
import 'package:aegivue/core/api/api_client.dart';
import 'package:aegivue/features/cameras/data/camera_repository.dart';
import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/domain/camera_configuration.dart';
import 'package:aegivue/features/cameras/domain/camera_connection.dart';
import 'package:aegivue/features/cameras/domain/camera_motion_config.dart';
import 'package:aegivue/features/cameras/domain/camera_recording_config.dart';
import 'package:aegivue/features/cameras/presentation/fullscreen_live_camera_page.dart';
import 'package:aegivue/features/cameras/presentation/view_models/camera_list_view_model.dart';
import 'package:aegivue/features/cameras/presentation/widgets/live_camera_tile.dart';
import 'package:aegivue/features/events/data/event_page.dart';
import 'package:aegivue/features/events/data/event_repository.dart';
import 'package:aegivue/features/events/domain/event.dart';
import 'package:aegivue/features/events/presentation/view_models/event_list_view_model.dart';
import 'package:aegivue/features/events/presentation/widgets/motion_event_card.dart';
import 'package:aegivue/features/recordings/data/recording_page.dart';
import 'package:aegivue/features/recordings/data/recording_repository.dart';
import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/domain/recording_timeline_interval.dart';
import 'package:aegivue/features/recordings/presentation/view_models/recording_list_view_model.dart';
import 'package:aegivue/features/recordings/presentation/view_models/recording_timeline_view_model.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_header_actions.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_timeline_widget.dart';
import 'package:aegivue/shared/widgets/app_header_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('header refresh only reloads the active section', (tester) async {
    final cameras = _CameraRepository();
    final recordings = _RecordingRepository();
    final events = _EventRepository();
    appRouter.go('/');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<CameraRepository>.value(value: cameras),
          Provider<RecordingRepository>.value(value: recordings),
          Provider<EventRepository>.value(value: events),
          ChangeNotifierProvider(create: (_) => CameraListViewModel(cameras)),
          ChangeNotifierProvider(
            create: (_) => RecordingListViewModel(recordings),
          ),
          ChangeNotifierProvider(
            create: (_) => RecordingTimelineViewModel(recordings),
          ),
          ChangeNotifierProvider(create: (_) => EventListViewModel(events)),
        ],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recordings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();

    expect(cameras.listCalls, 0);
    expect(recordings.listCalls, 1);
    expect(events.listCalls, 0);
  });

  testWidgets('recording controls compose into only the recordings header', (
    tester,
  ) async {
    final cameras = _CameraRepository();
    final recordings = _RecordingRepository();
    final events = _EventRepository();
    appRouter.go('/');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<CameraRepository>.value(value: cameras),
          Provider<RecordingRepository>.value(value: recordings),
          Provider<EventRepository>.value(value: events),
          ChangeNotifierProvider(create: (_) => CameraListViewModel(cameras)),
          ChangeNotifierProvider(
            create: (_) => RecordingListViewModel(recordings),
          ),
          ChangeNotifierProvider(
            create: (_) => RecordingTimelineViewModel(recordings),
          ),
          ChangeNotifierProvider(create: (_) => EventListViewModel(events)),
        ],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RecordingHeaderActions), findsNothing);
    await tester.tap(find.text('Recordings'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AppHeaderWidget),
        matching: find.byType(RecordingHeaderActions),
      ),
      findsOneWidget,
    );
    expect(find.text('Recording library'), findsNothing);

    await tester.tap(find.text('Overview'));
    await tester.pumpAndSettle();
    expect(find.byType(RecordingHeaderActions), findsNothing);
  });

  testWidgets('overview shows the server recording total', (tester) async {
    final cameras = _CameraRepository();
    final recordings = _RecordingRepository(
      items: [_recording('recording-1')],
      totalItems: 42,
    );
    final events = _EventRepository();
    appRouter.go('/');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<CameraRepository>.value(value: cameras),
          Provider<RecordingRepository>.value(value: recordings),
          Provider<EventRepository>.value(value: events),
          ChangeNotifierProvider(
            create: (_) => CameraListViewModel(cameras)..load(),
          ),
          ChangeNotifierProvider(
            create: (_) => RecordingListViewModel(recordings)..load(),
          ),
          ChangeNotifierProvider(
            create: (_) => RecordingTimelineViewModel(recordings),
          ),
          ChangeNotifierProvider(create: (_) => EventListViewModel(events)),
        ],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('42'), findsOneWidget);
  });

  testWidgets(
    'mounts live players only for the active tab and unmounts on Recordings and Motion events',
    (tester) async {
      final cameras = _CameraRepository(items: [_onlineCamera('front-door')]);
      final recordings = _RecordingRepository();
      final events = _EventRepository();
      appRouter.go('/');
      await tester.pumpWidget(
        _testApp(
          cameras: cameras,
          recordings: recordings,
          events: events,
          loadCameras: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HtmlElementView, skipOffstage: false), findsOneWidget);

      await tester.tap(find.text('Live'));
      await tester.pumpAndSettle();
      expect(find.byType(HtmlElementView, skipOffstage: false), findsOneWidget);

      await tester.tap(find.text('Recordings'));
      await tester.pumpAndSettle();
      expect(find.byType(HtmlElementView, skipOffstage: false), findsNothing);

      await tester.tap(find.text('Motion'));
      await tester.pumpAndSettle();
      expect(find.byType(HtmlElementView, skipOffstage: false), findsNothing);
    },
  );

  testWidgets(
    'opening fullscreen live view navigates to /live/:id and stops background grid streams',
    (tester) async {
      final cameras = _CameraRepository(items: [_onlineCamera('front-door')]);
      final recordings = _RecordingRepository();
      final events = _EventRepository();
      appRouter.go('/live');
      await tester.pumpWidget(
        _testApp(
          cameras: cameras,
          recordings: recordings,
          events: events,
          loadCameras: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HtmlElementView, skipOffstage: false), findsOneWidget);

      await tester.tap(find.byType(LiveCameraTile));
      await tester.pumpAndSettle();

      expect(find.byType(FullscreenLiveCameraPage), findsOneWidget);
      expect(appRouter.state.uri.path, '/live/front-door');
      expect(find.byType(HtmlElementView, skipOffstage: false), findsOneWidget);
    },
  );

  testWidgets(
    'deep-linking to /cameras/new navigates to overview on save without crashing',
    (tester) async {
      final cameras = _CameraRepository();
      final recordings = _RecordingRepository();
      final events = _EventRepository();
      appRouter.go('/cameras/new');
      await tester.pumpWidget(
        _testApp(
          cameras: cameras,
          recordings: recordings,
          events: events,
          loadCameras: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Back'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Camera ID'),
        'side-gate',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Name'),
        'Side Gate',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Host / IP address'),
        '192.168.1.20',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Main stream path'),
        '/stream1',
      );

      await tester.scrollUntilVisible(
        find.text('Save camera'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.text('Save camera'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save camera'));
      await tester.pumpAndSettle();

      expect(appRouter.state.uri.path, '/');
      expect(find.text('Side Gate'), findsOneWidget);
    },
  );

  testWidgets(
    'deep-linking to /live/:id shows fullscreen camera and navigates back to /live',
    (tester) async {
      final cameras = _CameraRepository(items: [_onlineCamera('front-door')]);
      final recordings = _RecordingRepository();
      final events = _EventRepository();
      appRouter.go('/live/front-door');
      await tester.pumpWidget(
        _testApp(
          cameras: cameras,
          recordings: recordings,
          events: events,
          loadCameras: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FullscreenLiveCameraPage), findsOneWidget);
      expect(find.byType(HtmlElementView, skipOffstage: false), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(appRouter.routerDelegate.currentConfiguration.uri.path, '/live');
      expect(find.byType(LiveCameraTile), findsOneWidget);
    },
  );

  testWidgets(
    'deep-linking to unknown camera routes offers working back navigation',
    (tester) async {
      final cameras = _CameraRepository();
      final recordings = _RecordingRepository();
      final events = _EventRepository();
      appRouter.go('/cameras/missing');
      await tester.pumpWidget(
        _testApp(
          cameras: cameras,
          recordings: recordings,
          events: events,
          loadCameras: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Camera not found'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(appRouter.routerDelegate.currentConfiguration.uri.path, '/');

      appRouter.go('/live/missing');
      await tester.pumpAndSettle();
      expect(find.text('Camera not found'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(appRouter.routerDelegate.currentConfiguration.uri.path, '/live');
    },
  );

  testWidgets(
    'tapping a motion event navigates to recordings timeline filtered to that camera and timestamp',
    (tester) async {
      final eventTime = DateTime.utc(2026, 10, 18, 12, 30);
      final cameras = _CameraRepository(items: [_onlineCamera('front-door')]);
      final recordings = _RecordingRepository();
      final events = _EventRepository(
        items: [
          AegivueEvent(
            id: 'event-1',
            cameraId: 'front-door',
            cameraName: 'Front Door',
            kind: 'motion',
            startedAt: eventTime,
            endedAt: eventTime.add(const Duration(seconds: 20)),
            score: 0.85,
            metadata: const {},
          ),
        ],
      );
      appRouter.go('/events');
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<CameraRepository>.value(value: cameras),
            Provider<RecordingRepository>.value(value: recordings),
            Provider<EventRepository>.value(value: events),
            ChangeNotifierProvider(
              create: (_) => CameraListViewModel(cameras)..load(),
            ),
            ChangeNotifierProvider(
              create: (_) => RecordingListViewModel(recordings)..load(),
            ),
            ChangeNotifierProvider(
              create: (_) => RecordingTimelineViewModel(recordings),
            ),
            ChangeNotifierProvider(
              create: (_) => EventListViewModel(events)..load(),
            ),
          ],
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(MotionEventCard));
      await tester.pumpAndSettle();

      expect(appRouter.state.uri.path, '/recordings');
      expect(appRouter.state.uri.queryParameters['view'], 'timeline');
      expect(appRouter.state.uri.queryParameters['cameraId'], 'front-door');
      expect(find.byType(RecordingTimelineWidget), findsOneWidget);
      expect(
        recordings.timelineCameraFilters,
        contains(equals({'front-door'})),
      );
    },
  );
}

Widget _testApp({
  required CameraRepository cameras,
  required RecordingRepository recordings,
  required EventRepository events,
  bool loadCameras = false,
}) {
  return MultiProvider(
    providers: [
      Provider<CameraRepository>.value(value: cameras),
      Provider<RecordingRepository>.value(value: recordings),
      Provider<EventRepository>.value(value: events),
      ChangeNotifierProvider(
        create: (_) {
          final viewModel = CameraListViewModel(cameras);
          if (loadCameras) viewModel.load();
          return viewModel;
        },
      ),
      ChangeNotifierProvider(create: (_) => RecordingListViewModel(recordings)),
      ChangeNotifierProvider(
        create: (_) => RecordingTimelineViewModel(recordings),
      ),
      ChangeNotifierProvider(create: (_) => EventListViewModel(events)),
    ],
    child: const App(),
  );
}

Camera _onlineCamera(String id) => Camera(
  id: id,
  name: 'Front Door',
  enabled: true,
  connection: const CameraConnection(
    host: '192.168.1.10',
    port: 554,
    mainStream: '/stream1',
  ),
  recording: const CameraRecordingConfig(
    enabled: true,
    mode: 'continuous',
    preEventSeconds: 5,
    postEventSeconds: 15,
  ),
  motion: const CameraMotionConfig(
    enabled: false,
    stream: 'sub',
    fps: 5,
    sensitivity: 0.65,
  ),
  runtimeState: 'online',
);

class _CameraRepository extends CameraRepository {
  _CameraRepository({List<Camera> items = const []})
    : _items = [...items],
      super(ApiClient());

  int listCalls = 0;
  final List<Camera> _items;

  @override
  Future<List<Camera>> list() async {
    listCalls++;
    return List<Camera>.unmodifiable(_items);
  }

  @override
  Stream<List<Camera>> runtimeStateUpdates(List<Camera> cameras) =>
      const Stream.empty();

  @override
  Future<Camera> create(CameraConfiguration configuration) async {
    final camera = Camera(
      id: configuration.id,
      name: configuration.name,
      enabled: configuration.enabled,
      connection: CameraConnection(
        host: configuration.host,
        port: configuration.port,
        username: configuration.username,
        mainStream: configuration.mainStream,
        subStream: configuration.subStream,
      ),
      recording: CameraRecordingConfig(
        enabled: configuration.recordingEnabled,
        mode: configuration.recordingMode,
        preEventSeconds: configuration.preEventSeconds,
        postEventSeconds: configuration.postEventSeconds,
        retentionDays: configuration.recordingRetentionDays,
      ),
      motion: CameraMotionConfig(
        enabled: configuration.motionEnabled,
        stream: configuration.motionStream,
        fps: configuration.motionFps,
        sensitivity: configuration.motionSensitivity,
      ),
      runtimeState: configuration.enabled ? 'offline' : 'disabled',
    );
    _items.add(camera);
    return camera;
  }
}

class _RecordingRepository extends RecordingRepository {
  _RecordingRepository({this.items = const [], this.totalItems = 0})
    : super(ApiClient());

  int listCalls = 0;
  final List<Recording> items;
  final int totalItems;
  final List<Set<String>> timelineCameraFilters = [];

  @override
  Future<RecordingPage> listPage({
    int page = 1,
    int pageSize = 25,
    DateTime? from,
    DateTime? to,
    Set<String> cameraIds = const {},
  }) async {
    listCalls++;
    return RecordingPage(
      items: items,
      page: page,
      pageSize: pageSize,
      totalItems: totalItems,
      totalPages: totalItems == 0 ? 0 : 1,
    );
  }

  @override
  Future<List<RecordingTimelineInterval>> timeline({
    required DateTime from,
    required DateTime to,
    Set<String> cameraIds = const {},
  }) async {
    timelineCameraFilters.add(Set<String>.of(cameraIds));
    return const [];
  }
}

Recording _recording(String id) => Recording(
  id: id,
  cameraId: 'front-door',
  startTime: DateTime.utc(2026, 9, 28),
  container: 'mp4',
  playbackUrl: '/api/v1/recordings/$id/media',
);

class _EventRepository extends EventRepository {
  _EventRepository({this.items = const []}) : super(ApiClient());

  int listCalls = 0;
  final List<AegivueEvent> items;

  @override
  Future<EventPage> listPage({
    int page = 1,
    int pageSize = 25,
    String? kind,
    String? cameraId,
  }) async {
    listCalls++;
    return EventPage(
      items: items,
      page: page,
      pageSize: pageSize,
      totalItems: items.length,
      totalPages: items.isEmpty ? 0 : 1,
    );
  }
}

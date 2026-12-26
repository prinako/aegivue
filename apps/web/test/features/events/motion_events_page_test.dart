import 'dart:async';

import 'package:aegivue/core/api/api_client.dart';
import 'package:aegivue/features/cameras/data/camera_repository.dart';
import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/domain/camera_connection.dart';
import 'package:aegivue/features/cameras/domain/camera_motion_config.dart';
import 'package:aegivue/features/cameras/domain/camera_recording_config.dart';
import 'package:aegivue/features/cameras/presentation/view_models/camera_list_view_model.dart';
import 'package:aegivue/features/dashboard/presentation/view_models/app_header_actions_view_model.dart';
import 'package:aegivue/features/events/data/event_page.dart';
import 'package:aegivue/features/events/data/event_repository.dart';
import 'package:aegivue/features/events/domain/event.dart';
import 'package:aegivue/features/events/presentation/events_section_page.dart';
import 'package:aegivue/features/events/presentation/motion_events_page.dart';
import 'package:aegivue/features/events/presentation/view_models/event_list_view_model.dart';
import 'package:aegivue/features/events/presentation/widgets/motion_event_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets(
    'uses AlwaysScrollableScrollPhysics so short lists can pull to refresh',
    (tester) async {
      var refreshCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MotionEventsPage(
              events: [_event('event-1')],
              onRefresh: () async => refreshCalls++,
              onLoadMore: () async {},
              hasMore: false,
              loadingMore: false,
            ),
          ),
        ),
      );

      final listView = tester.widget<ListView>(find.byType(ListView));
      expect(listView.physics, isA<AlwaysScrollableScrollPhysics>());

      await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
      await tester.pumpAndSettle();

      expect(refreshCalls, 1);
    },
  );

  testWidgets('shows filtered empty state message when hasFilter is true', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MotionEventsPage(
            events: const [],
            onRefresh: () async {},
            onLoadMore: () async {},
            hasMore: false,
            loadingMore: false,
            hasFilter: true,
          ),
        ),
      ),
    );

    expect(
      find.text('No motion events match the active camera filter'),
      findsOneWidget,
    );
    expect(find.text('No motion events yet'), findsNothing);
  });

  testWidgets('shows default empty state message when hasFilter is false', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MotionEventsPage(
            events: const [],
            onRefresh: () async {},
            onLoadMore: () async {},
            hasMore: false,
            loadingMore: false,
          ),
        ),
      ),
    );

    expect(find.text('No motion events yet'), findsOneWidget);
    expect(
      find.text('No motion events match the active camera filter'),
      findsNothing,
    );
  });

  testWidgets(
    'tapping a MotionEventCard invokes onOpenEvent and shows trailing hint',
    (tester) async {
      final first = _event('event-1', cameraName: 'Front Door');
      final second = _event(
        'event-2',
        cameraId: 'garage',
        cameraName: 'Garage',
      );
      AegivueEvent? opened;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MotionEventsPage(
              events: [first, second],
              onRefresh: () async {},
              onLoadMore: () async {},
              hasMore: false,
              loadingMore: false,
              onOpenEvent: (event) => opened = event,
            ),
          ),
        ),
      );

      expect(find.byTooltip('View footage'), findsNWidgets(2));
      expect(find.byIcon(Icons.chevron_right_rounded), findsNWidgets(2));

      await tester.tap(find.widgetWithText(MotionEventCard, 'Garage'));
      await tester.pumpAndSettle();

      expect(opened, same(second));
    },
  );

  testWidgets('hides trailing hint when MotionEventCard has no onTap', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MotionEventCard(event: _event('event-1'))),
      ),
    );

    expect(find.byTooltip('View footage'), findsNothing);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
  });

  testWidgets(
    'EventsSectionPage registers camera filter in header, applies/clears it, '
    'and unregisters on dispose',
    (tester) async {
      final headerActions = AppHeaderActionsViewModel();
      final cameraRepo = _FakeCameraRepository(
        items: [
          _camera(id: 'garage', name: 'Garage'),
          _camera(id: 'front-door', name: 'Front Door'),
        ],
      );
      final eventRepo = _FakeEventRepository(items: const []);
      final cameraVm = CameraListViewModel(cameraRepo);
      final eventVm = EventListViewModel(eventRepo);
      addTearDown(() {
        headerActions.dispose();
        cameraVm.dispose();
        eventVm.dispose();
      });

      await cameraVm.load();
      await eventVm.load();

      Widget buildApp({required bool showEvents}) => MultiProvider(
        providers: [
          ChangeNotifierProvider<AppHeaderActionsViewModel>.value(
            value: headerActions,
          ),
          ChangeNotifierProvider<CameraListViewModel>.value(value: cameraVm),
          ChangeNotifierProvider<EventListViewModel>.value(value: eventVm),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [
                Builder(
                  builder: (context) =>
                      context.watch<AppHeaderActionsViewModel>().buildActions(
                        context,
                        3,
                      ) ??
                      const SizedBox.shrink(),
                ),
              ],
            ),
            body: showEvents
                ? const EventsSectionPage()
                : const SizedBox.shrink(),
          ),
        ),
      );

      await tester.pumpWidget(buildApp(showEvents: true));
      await tester.pumpAndSettle();

      expect(find.text('All cameras'), findsOneWidget);
      expect(find.byTooltip('Clear camera filter'), findsNothing);

      await tester.tap(find.byTooltip('Filter by camera'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Front Door'),
      );
      await tester.pumpAndSettle();

      expect(eventVm.cameraId, 'front-door');
      expect(eventRepo.cameraRequests.last, 'front-door');
      expect(find.text('Front Door'), findsOneWidget);
      expect(find.byTooltip('Clear camera filter'), findsOneWidget);
      expect(
        find.text('No motion events match the active camera filter'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Clear camera filter'));
      await tester.pumpAndSettle();

      expect(eventVm.cameraId, isNull);
      expect(eventRepo.cameraRequests.last, isNull);
      expect(find.text('All cameras'), findsOneWidget);
      expect(find.byTooltip('Clear camera filter'), findsNothing);

      await tester.pumpWidget(buildApp(showEvents: false));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Filter by camera'), findsNothing);
    },
  );

  testWidgets(
    'EventsSectionPage navigates to recordings timeline when an event is tapped',
    (tester) async {
      final event = _event(
        'event-42',
        cameraId: 'front/door 1',
        cameraName: 'Front Door',
        startedAt: DateTime.utc(2026, 9, 28, 12, 30, 45),
      );
      final cameraVm = CameraListViewModel(_FakeCameraRepository());
      final eventVm = EventListViewModel(_FakeEventRepository(items: [event]));
      Uri? navigatedUri;
      final router = GoRouter(
        initialLocation: '/events',
        routes: [
          GoRoute(
            path: '/events',
            builder: (_, _) => const Scaffold(body: EventsSectionPage()),
          ),
          GoRoute(
            path: '/recordings',
            builder: (_, state) {
              navigatedUri = state.uri;
              return const Scaffold(body: Text('Recordings timeline'));
            },
          ),
        ],
      );
      addTearDown(() {
        router.dispose();
        cameraVm.dispose();
        eventVm.dispose();
      });

      await eventVm.load();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CameraListViewModel>.value(value: cameraVm),
            ChangeNotifierProvider<EventListViewModel>.value(value: eventVm),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(MotionEventCard));
      await tester.pumpAndSettle();

      expect(find.text('Recordings timeline'), findsOneWidget);
      expect(navigatedUri?.path, '/recordings');
      expect(navigatedUri?.queryParameters, {
        'view': 'timeline',
        'cameraId': 'front/door 1',
        'at': '2026-09-28T12:30:45.000Z',
      });
    },
  );

  testWidgets(
    'EventsSectionPage header filter handles loading, empty, and error camera states',
    (tester) async {
      Future<void> pumpCameraState({
        required Key key,
        required CameraRepository cameraRepo,
        required bool waitForLoad,
      }) async {
        final cameraVm = CameraListViewModel(cameraRepo);
        final eventVm = EventListViewModel(_FakeEventRepository());
        addTearDown(() {
          cameraVm.dispose();
          eventVm.dispose();
        });
        await eventVm.load();
        final loading = cameraVm.load();
        if (waitForLoad) await loading;

        await tester.pumpWidget(
          MultiProvider(
            key: key,
            providers: [
              ChangeNotifierProvider(
                create: (_) => AppHeaderActionsViewModel(),
              ),
              ChangeNotifierProvider<CameraListViewModel>.value(
                value: cameraVm,
              ),
              ChangeNotifierProvider<EventListViewModel>.value(value: eventVm),
            ],
            child: MaterialApp(
              home: Scaffold(
                appBar: AppBar(
                  actions: [
                    Builder(
                      builder: (context) =>
                          context
                              .watch<AppHeaderActionsViewModel>()
                              .buildActions(context, 3) ??
                          const SizedBox.shrink(),
                    ),
                  ],
                ),
                body: const EventsSectionPage(),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
      }

      final pending = Completer<List<Camera>>();
      await pumpCameraState(
        key: const ValueKey('loading'),
        cameraRepo: _FakeCameraRepository(onList: () => pending.future),
        waitForLoad: false,
      );
      expect(find.text('Loading cameras'), findsOneWidget);
      pending.complete(const []);
      await tester.pump();

      await pumpCameraState(
        key: const ValueKey('empty'),
        cameraRepo: _FakeCameraRepository(),
        waitForLoad: true,
      );
      expect(find.text('No cameras'), findsOneWidget);

      await pumpCameraState(
        key: const ValueKey('error'),
        cameraRepo: _FakeCameraRepository(
          onList: () => Future<List<Camera>>.error(StateError('offline')),
        ),
        waitForLoad: true,
      );
      expect(find.text('Camera filter unavailable'), findsOneWidget);
    },
  );
}

class _FakeCameraRepository extends CameraRepository {
  _FakeCameraRepository({
    List<Camera> items = const [],
    Future<List<Camera>> Function()? onList,
  }) : _items = items,
       _onList = onList,
       super(ApiClient());

  final List<Camera> _items;
  final Future<List<Camera>> Function()? _onList;

  @override
  Future<List<Camera>> list() => _onList?.call() ?? Future.value(_items);

  @override
  Stream<List<Camera>> runtimeStateUpdates(List<Camera> cameras) =>
      const Stream<List<Camera>>.empty();
}

class _FakeEventRepository extends EventRepository {
  _FakeEventRepository({this.items = const []}) : super(ApiClient());

  final List<AegivueEvent> items;
  final List<String?> cameraRequests = [];

  @override
  Future<EventPage> listPage({
    int page = 1,
    int pageSize = 25,
    String? kind,
    String? cameraId,
  }) async {
    cameraRequests.add(cameraId);
    return EventPage(
      items: items,
      page: page,
      pageSize: pageSize,
      totalItems: items.length,
      totalPages: items.isEmpty ? 0 : 1,
    );
  }
}

AegivueEvent _event(
  String id, {
  String cameraId = 'front-door',
  String cameraName = 'Front Door',
  DateTime? startedAt,
}) => AegivueEvent(
  id: id,
  cameraId: cameraId,
  cameraName: cameraName,
  kind: 'motion',
  startedAt: startedAt ?? DateTime.utc(2026, 9, 28),
  endedAt: null,
  score: 0.8,
  metadata: const {},
);

const _connection = CameraConnection(
  host: 'camera.local',
  port: 554,
  mainStream: '/stream',
);
const _recording = CameraRecordingConfig(
  enabled: true,
  mode: 'continuous',
  preEventSeconds: 5,
  postEventSeconds: 15,
);
const _motion = CameraMotionConfig(
  enabled: false,
  stream: 'sub',
  fps: 5,
  sensitivity: 0.65,
);

Camera _camera({required String id, required String name}) => Camera(
  id: id,
  name: name,
  enabled: true,
  connection: _connection,
  recording: _recording,
  motion: _motion,
);

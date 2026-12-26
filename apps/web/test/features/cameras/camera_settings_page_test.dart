import 'package:aegivue/core/api/api_client.dart';
import 'package:aegivue/features/cameras/data/camera_repository.dart';
import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/domain/camera_configuration.dart';
import 'package:aegivue/features/cameras/domain/camera_connection.dart';
import 'package:aegivue/features/cameras/domain/camera_motion_config.dart';
import 'package:aegivue/features/cameras/domain/camera_recording_config.dart';
import 'package:aegivue/features/cameras/presentation/camera_settings_page.dart';
import 'package:aegivue/features/cameras/presentation/view_models/camera_editor_view_model.dart';
import 'package:aegivue/features/cameras/presentation/widgets/camera_details_form_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets(
    'constrains form content to 760px on wide screens while keeping ListView',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<CameraEditorViewModel>(
            create: (_) => CameraEditorViewModel(_FakeCameraRepository()),
            child: const CameraSettingsPage(),
          ),
        ),
      );

      expect(find.byType(ListView), findsOneWidget);
      final sectionSize = tester.getSize(find.byType(CameraDetailsFormSection));
      expect(sectionSize.width, 760);
    },
  );

  testWidgets(
    'prompts before discarding unsaved changes and supports keep editing vs discard',
    (tester) async {
      await tester.pumpWidget(_pushedSettingsApp(_FakeCameraRepository()));

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(find.byType(CameraSettingsPage), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Name'),
        'Side Gate',
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.text('Discard changes?'), findsOneWidget);
      expect(find.text('Keep editing'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();

      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(CameraSettingsPage), findsOneWidget);
      expect(find.text('Side Gate'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(find.byType(CameraSettingsPage), findsNothing);
      expect(find.text('Open settings'), findsOneWidget);
    },
  );

  testWidgets('leaves immediately when there are no unsaved changes', (
    tester,
  ) async {
    await tester.pumpWidget(_pushedSettingsApp(_FakeCameraRepository()));

    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(find.byType(CameraSettingsPage), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(CameraSettingsPage), findsNothing);
    expect(find.text('Open settings'), findsOneWidget);
  });

  testWidgets('pops immediately after saving without discard confirmation', (
    tester,
  ) async {
    bool? popResult;
    await tester.pumpWidget(
      _pushedSettingsApp(
        _FakeCameraRepository(),
        onPopped: (value) => popResult = value,
      ),
    );

    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();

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

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(CameraSettingsPage), findsNothing);
    expect(popResult, isTrue);
  });

  testWidgets(
    'guards deep-link fallback back button when changes are unsaved',
    (tester) async {
      final router = GoRouter(
        initialLocation: '/cameras/new',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('Overview Home')),
          ),
          GoRoute(
            path: '/cameras/new',
            builder: (_, _) => ChangeNotifierProvider<CameraEditorViewModel>(
              create: (_) => CameraEditorViewModel(_FakeCameraRepository()),
              child: const CameraSettingsPage(),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Name'),
        'Driveway',
      );
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(CameraSettingsPage), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(find.text('Overview Home'), findsOneWidget);
    },
  );
}

Widget _pushedSettingsApp(
  CameraRepository repository, {
  ValueChanged<bool?>? onPopped,
}) => MaterialApp(
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: FilledButton(
          onPressed: () async {
            final result = await Navigator.of(context).push<bool>(
              MaterialPageRoute<bool>(
                builder: (_) => ChangeNotifierProvider<CameraEditorViewModel>(
                  create: (_) => CameraEditorViewModel(repository),
                  child: const CameraSettingsPage(),
                ),
              ),
            );
            onPopped?.call(result);
          },
          child: const Text('Open settings'),
        ),
      ),
    ),
  ),
);

class _FakeCameraRepository extends CameraRepository {
  _FakeCameraRepository() : super(ApiClient());

  @override
  Future<Camera> create(CameraConfiguration configuration) async => Camera(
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
    runtimeState: 'offline',
  );
}

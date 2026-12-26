@TestOn('browser')
library;

import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/domain/camera_connection.dart';
import 'package:aegivue/features/cameras/domain/camera_motion_config.dart';
import 'package:aegivue/features/cameras/domain/camera_recording_config.dart';
import 'package:aegivue/features/cameras/presentation/live_camera_view.dart';
import 'package:aegivue/features/cameras/presentation/widgets/live_camera_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'places fullscreen control in tile footer without overlaying LiveCameraView in a Stack',
    (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 240,
              child: LiveCameraTile(camera: _camera, onTap: () => tapped++),
            ),
          ),
        ),
      );

      expect(
        find.ancestor(
          of: find.byType(LiveCameraView),
          matching: find.byType(Stack),
        ),
        findsNothing,
      );

      final button = find.byTooltip('Open fullscreen');
      expect(button, findsOneWidget);
      await tester.tap(button);
      expect(tapped, 1);
    },
  );
}

const _camera = Camera(
  id: 'front-door',
  name: 'Front Door',
  enabled: true,
  connection: CameraConnection(
    host: '192.168.1.10',
    port: 554,
    mainStream: '/stream1',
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
  runtimeState: 'online',
);

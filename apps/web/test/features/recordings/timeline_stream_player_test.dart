@TestOn('browser')
library;

import 'package:aegivue/core/api/api_client.dart';
import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/domain/camera_connection.dart';
import 'package:aegivue/features/cameras/domain/camera_motion_config.dart';
import 'package:aegivue/features/cameras/domain/camera_recording_config.dart';
import 'package:aegivue/features/recordings/data/recording_repository.dart';
import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/domain/recording_timeline_interval.dart';
import 'package:aegivue/features/recordings/presentation/models/recording_playback.dart';
import 'package:aegivue/features/recordings/presentation/view_models/recording_timeline_view_model.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_player.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_timeline_widget.dart';
import 'package:aegivue/features/recordings/presentation/widgets/timeline_stream_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'keeps one persistent TimelineStreamPlayer mounted across contiguous recording boundaries',
    (tester) async {
      final repository = _FakeTimelineRepository([
        RecordingTimelineInterval(
          recordingId: 'front-first',
          cameraId: 'front-door',
          startTime: DateTime(2026, 10, 18, 12),
          endTime: DateTime(2026, 10, 18, 12, 5),
        ),
        RecordingTimelineInterval(
          recordingId: 'front-second',
          cameraId: 'front-door',
          startTime: DateTime(2026, 10, 18, 12, 5),
          endTime: DateTime(2026, 10, 18, 12, 10),
        ),
      ]);
      final viewModel = RecordingTimelineViewModel(
        repository,
        now: () => DateTime(2026, 10, 18, 12),
      );
      await viewModel.load(cameraIds: {'front-door'});
      await viewModel.seekTo(DateTime(2026, 10, 18, 12, 4));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecordingTimelineWidget(
              viewModel: viewModel,
              cameras: _cameras,
              onSetExpiry: (_) async => true,
              now: () => DateTime(2026, 10, 18, 12),
              enableContinuousStreaming: true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(TimelineStreamPlayer), findsOneWidget);
      expect(find.byType(RecordingPlayer), findsNothing);
      final beforeState = tester.state(find.byType(TimelineStreamPlayer));

      viewModel.play();
      await tester.pump();
      viewModel.handleCameraPlaybackEvent(
        'front-door',
        'front-first',
        const RecordingPlaybackEvent(
          phase: RecordingPlaybackPhase.ended,
          position: Duration(minutes: 5),
          duration: Duration(minutes: 5),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TimelineStreamPlayer), findsOneWidget);
      final afterState = tester.state(find.byType(TimelineStreamPlayer));
      expect(identical(beforeState, afterState), isTrue);
      expect(viewModel.sessions['front-door']?.recording?.id, 'front-second');
      viewModel.dispose();
    },
  );

  testWidgets(
    'falls back to single-file RecordingPlayer when TimelineStreamPlayer triggers fallback',
    (tester) async {
      final repository = _FakeTimelineRepository([
        RecordingTimelineInterval(
          recordingId: 'front-first',
          cameraId: 'front-door',
          startTime: DateTime(2026, 10, 18, 12),
          endTime: DateTime(2026, 10, 18, 12, 5),
        ),
      ]);
      final viewModel = RecordingTimelineViewModel(
        repository,
        now: () => DateTime(2026, 10, 18, 12),
      );
      await viewModel.load(cameraIds: {'front-door'});
      await viewModel.seekTo(DateTime(2026, 10, 18, 12, 1));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecordingTimelineWidget(
              viewModel: viewModel,
              cameras: _cameras,
              onSetExpiry: (_) async => true,
              now: () => DateTime(2026, 10, 18, 12),
              enableContinuousStreaming: true,
            ),
          ),
        ),
      );
      await tester.pump();

      final streamPlayer = tester.widget<TimelineStreamPlayer>(
        find.byType(TimelineStreamPlayer),
      );
      streamPlayer.onFallback?.call('codec-discontinuity');
      await tester.pump();

      expect(find.byType(TimelineStreamPlayer), findsNothing);
      expect(find.byType(RecordingPlayer), findsOneWidget);
      viewModel.dispose();
    },
  );
}

const _cameras = [
  Camera(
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
  ),
];

class _FakeTimelineRepository extends RecordingRepository {
  _FakeTimelineRepository(this._intervals) : super(ApiClient());

  final List<RecordingTimelineInterval> _intervals;

  @override
  Future<List<RecordingTimelineInterval>> timeline({
    required DateTime from,
    required DateTime to,
    Set<String> cameraIds = const {},
  }) async => _intervals;

  @override
  Future<Recording> find(String id) async {
    final interval = _intervals.firstWhere((item) => item.recordingId == id);
    return Recording(
      id: id,
      cameraId: interval.cameraId,
      startTime: interval.startTime,
      endTime: interval.endTime,
      container: 'mp4',
      playbackUrl: '/$id.mp4',
    );
  }
}

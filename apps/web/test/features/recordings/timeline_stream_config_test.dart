import 'dart:convert';

import 'package:aegivue/features/recordings/domain/recording_timeline_interval.dart';
import 'package:aegivue/features/recordings/presentation/models/timeline_stream_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'builds ordered timeline stream config with profile and fragment URLs',
    () {
      final first = RecordingTimelineInterval(
        recordingId: 'rec-1',
        cameraId: 'front-door',
        startTime: DateTime.utc(2026, 10, 18, 12, 0),
        endTime: DateTime.utc(2026, 10, 18, 12, 5),
      );
      final second = RecordingTimelineInterval(
        recordingId: 'rec-2',
        cameraId: 'front-door',
        startTime: DateTime.utc(2026, 10, 18, 12, 5),
        endTime: DateTime.utc(2026, 10, 18, 12, 10),
      );

      final config = TimelineStreamConfig.fromIntervals(
        intervals: [second, first],
        initialTimestampUtc: DateTime.utc(2026, 10, 18, 12, 2, 30),
        autoplay: true,
      );

      expect(config, isNotNull);
      final decoded =
          jsonDecode(config!.toJsonString()) as Map<String, Object?>;
      expect(decoded['originUtcMs'], first.startTime.millisecondsSinceEpoch);
      expect(decoded['initialSeconds'], 150.0);
      expect(decoded['autoplay'], isTrue);
      final items = decoded['intervals']! as List<Object?>;
      expect(items, hasLength(2));
      expect(items.first, {
        'recordingId': 'rec-1',
        'startTime': '2026-10-18T12:00:00.000Z',
        'endTime': '2026-10-18T12:05:00.000Z',
        'profileUrl': '/api/v1/recordings/rec-1/fragment/profile',
        'fragmentUrl': '/api/v1/recordings/rec-1/fragment/measured',
      });
    },
  );

  test('returns null when camera has no intervals', () {
    expect(
      TimelineStreamConfig.fromIntervals(
        intervals: const [],
        initialTimestampUtc: DateTime.utc(2026, 10, 18, 12),
        autoplay: false,
      ),
      isNull,
    );
  });

  test('clamps timeline position to zero before originUtc', () {
    final interval = RecordingTimelineInterval(
      recordingId: 'rec-1',
      cameraId: 'front-door',
      startTime: DateTime.utc(2026, 10, 18, 12, 0),
      endTime: DateTime.utc(2026, 10, 18, 12, 5),
    );
    final config = TimelineStreamConfig.fromIntervals(
      intervals: [interval],
      initialTimestampUtc: DateTime.utc(2026, 10, 18, 11, 59),
      autoplay: false,
    );
    expect(
      config!.timelinePositionFor(DateTime.utc(2026, 10, 18, 11, 59)),
      Duration.zero,
    );
    expect(
      config.timelinePositionFor(DateTime.utc(2026, 10, 18, 12, 3)),
      const Duration(minutes: 3),
    );
  });
}

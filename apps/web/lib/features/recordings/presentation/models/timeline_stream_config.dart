import 'dart:convert';

import 'package:aegivue/core/api/api_endpoints.dart';
import 'package:aegivue/features/recordings/domain/recording_timeline_interval.dart';

class TimelineStreamConfig {
  const TimelineStreamConfig({
    required this.originUtc,
    required this.intervals,
    required this.initialSeconds,
    required this.autoplay,
  });

  final DateTime originUtc;
  final List<RecordingTimelineInterval> intervals;
  final double initialSeconds;
  final bool autoplay;

  String get playlistSignature =>
      '${originUtc.millisecondsSinceEpoch}:'
      '${intervals.map((i) => '${i.recordingId}@${i.startTime.millisecondsSinceEpoch}-${i.endTime.millisecondsSinceEpoch}').join(',')}';

  static TimelineStreamConfig? fromIntervals({
    required Iterable<RecordingTimelineInterval> intervals,
    required DateTime initialTimestampUtc,
    required bool autoplay,
  }) {
    final sorted = intervals.toList()
      ..sort((a, b) {
        final start = a.startTime.compareTo(b.startTime);
        if (start != 0) return start;
        return a.recordingId.compareTo(b.recordingId);
      });
    if (sorted.isEmpty) return null;
    final originUtc = sorted.first.startTime.toUtc();
    final deltaSeconds =
        initialTimestampUtc.toUtc().difference(originUtc).inMicroseconds /
        Duration.microsecondsPerSecond;
    return TimelineStreamConfig(
      originUtc: originUtc,
      intervals: List.unmodifiable(sorted),
      initialSeconds: deltaSeconds < 0 ? 0 : deltaSeconds,
      autoplay: autoplay,
    );
  }

  Duration timelinePositionFor(DateTime timestampUtc) {
    final delta = timestampUtc.toUtc().difference(originUtc);
    return delta.isNegative ? Duration.zero : delta;
  }

  String toJsonString() => jsonEncode({
    'originUtcMs': originUtc.millisecondsSinceEpoch,
    'initialSeconds': initialSeconds,
    'autoplay': autoplay,
    'intervals': [
      for (final interval in intervals)
        {
          'recordingId': interval.recordingId,
          'startTime': interval.startTime.toUtc().toIso8601String(),
          'endTime': interval.endTime.toUtc().toIso8601String(),
          'profileUrl':
              '${ApiEndpoints.recordings}/${interval.recordingId}/fragment/profile',
          'fragmentUrl':
              '${ApiEndpoints.recordings}/${interval.recordingId}/fragment/measured',
        },
    ],
  });
}

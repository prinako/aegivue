import 'dart:async';
import 'dart:math' as math;

import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/domain/recording_timeline_interval.dart';
import 'package:aegivue/features/recordings/presentation/models/recording_camera_playback_session.dart';
import 'package:aegivue/features/recordings/presentation/models/recording_playback.dart';
import 'package:aegivue/features/recordings/presentation/models/recording_playback_command.dart';
import 'package:aegivue/features/recordings/presentation/models/timeline_stream_config.dart';
import 'package:aegivue/features/recordings/presentation/view_models/recording_timeline_view_model.dart';
import 'package:aegivue/features/recordings/presentation/widgets/selected_recording_card.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_player.dart';
import 'package:aegivue/features/recordings/presentation/widgets/timeline_stream_player.dart';
import 'package:flutter/material.dart';

part 'recording_timeline_layout.dart';
part 'recording_timeline_playback_workspace.dart';
part 'recording_timeline_table.dart';
part 'recording_timeline_track.dart';

class RecordingTimelineWidget extends StatefulWidget {
  const RecordingTimelineWidget({
    super.key,
    required this.viewModel,
    required this.cameras,
    required this.onSetExpiry,
    this.updatingExpiry = false,
    this.camerasLoading = false,
    this.cameraError,
    this.now = DateTime.now,
    this.enableContinuousStreaming,
  });

  final RecordingTimelineViewModel viewModel;
  final List<Camera> cameras;
  final Future<bool> Function(Recording recording) onSetExpiry;
  final bool updatingExpiry;
  final bool camerasLoading;
  final Object? cameraError;
  final DateTime Function() now;
  final bool? enableContinuousStreaming;

  @override
  State<RecordingTimelineWidget> createState() =>
      _RecordingTimelineWidgetState();
}

class _RecordingTimelineWidgetState extends State<RecordingTimelineWidget> {
  Timer? _clockTimer;
  final Map<String, RecordingPlayerController> _playerControllers = {};
  final Set<String> _mutedCameraIds = {};
  final Set<String> _fallbackCameraIds = {};

  @override
  void initState() {
    super.initState();
    _configureCameras();
    widget.viewModel.playbackCommand.addListener(_handlePlaybackCommand);
    widget.viewModel.playbackCorrection.addListener(_handlePlaybackCorrection);
    _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && _isToday(widget.viewModel.dayStart, widget.now())) {
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant RecordingTimelineWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      oldWidget.viewModel.playbackCommand.removeListener(
        _handlePlaybackCommand,
      );
      oldWidget.viewModel.playbackCorrection.removeListener(
        _handlePlaybackCorrection,
      );
      widget.viewModel.playbackCommand.addListener(_handlePlaybackCommand);
      widget.viewModel.playbackCorrection.addListener(
        _handlePlaybackCorrection,
      );
    }
    _configureCameras();
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    widget.viewModel.playbackCommand.removeListener(_handlePlaybackCommand);
    widget.viewModel.playbackCorrection.removeListener(
      _handlePlaybackCorrection,
    );
    super.dispose();
  }

  void _configureCameras() {
    widget.viewModel.setAvailableCameraIds(
      widget.cameras.map((camera) => camera.id),
    );
  }

  RecordingPlayerController _controller(String cameraId) =>
      _playerControllers.putIfAbsent(cameraId, RecordingPlayerController.new);

  bool _useContinuousStreamingFor(String cameraId) =>
      (widget.enableContinuousStreaming ??
          TimelineStreamPlayer.isSupportedInBrowser()) &&
      !_fallbackCameraIds.contains(cameraId);

  TimelineStreamConfig? _streamConfigFor(
    String cameraId,
    RecordingCameraPlaybackSession session,
  ) {
    if (!_useContinuousStreamingFor(cameraId)) return null;
    final intervals = widget.viewModel.items.where(
      (item) => item.cameraId == cameraId,
    );
    return TimelineStreamConfig.fromIntervals(
      intervals: intervals,
      initialTimestampUtc: session.timestamp,
      autoplay: widget.viewModel.playing,
    );
  }

  void _handleFallback(String cameraId) {
    if (_fallbackCameraIds.add(cameraId) && mounted) {
      setState(() {});
    }
  }

  void _handlePlaybackCommand() {
    final command = widget.viewModel.playbackCommand.value;
    if (command == null) return;
    final targets = command.cameraId == null
        ? _playerControllers.entries
        : _playerControllers.entries.where(
            (entry) => entry.key == command.cameraId,
          );
    for (final entry in targets) {
      switch (command.type) {
        case RecordingPlaybackCommandType.play:
          entry.value.play();
        case RecordingPlaybackCommandType.pause:
          entry.value.pause();
        case RecordingPlaybackCommandType.seek:
          final session = widget.viewModel.sessions[entry.key];
          if (session == null) continue;
          final streamConfig = _streamConfigFor(entry.key, session);
          entry.value.seek(
            streamConfig != null
                ? streamConfig.timelinePositionFor(session.timestamp)
                : session.offset,
          );
      }
    }
  }

  void _handlePlaybackCorrection() {
    final correction = widget.viewModel.playbackCorrection.value;
    if (correction == null) return;
    final session = widget.viewModel.sessions[correction.cameraId];
    final streamConfig = session == null
        ? null
        : _streamConfigFor(correction.cameraId, session);
    final interval = session?.interval;
    final position = streamConfig != null && interval != null
        ? streamConfig.timelinePositionFor(
            interval.startTime.toUtc().add(correction.position),
          )
        : correction.position;
    _playerControllers[correction.cameraId]?.seek(position);
  }

  void _toggleMuted(String cameraId) {
    setState(() {
      if (!_mutedCameraIds.add(cameraId)) {
        _mutedCameraIds.remove(cameraId);
      }
    });
    _controller(cameraId).setMuted(_mutedCameraIds.contains(cameraId));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.viewModel,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final viewModel = widget.viewModel;
    final rows = _cameraRows(
      widget.cameras,
      viewModel.items,
      viewModel.cameraIds,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 8),
          child: _TimelineControls(viewModel: viewModel),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: viewModel.refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 36),
              children: [
                if (viewModel.error != null)
                  _MessageCard(
                    icon: Icons.error_outline_rounded,
                    message: 'Unable to load recording timeline.',
                    actionLabel: 'Retry',
                    onAction: viewModel.refresh,
                  ),
                _TimelineContent(
                  viewModel: viewModel,
                  rows: rows,
                  camerasLoading: widget.camerasLoading,
                  camerasEmpty: widget.cameras.isEmpty,
                  cameraError: widget.cameraError,
                  now: widget.now,
                ),
                _PlaybackWorkspace(
                  viewModel: viewModel,
                  rows: rows,
                  controllerFor: _controller,
                  streamConfigFor: _streamConfigFor,
                  mutedCameraIds: _mutedCameraIds,
                  onToggleMuted: _toggleMuted,
                  onFallback: _handleFallback,
                  onSetExpiry: widget.onSetExpiry,
                  updatingExpiry: widget.updatingExpiry,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) => const SizedBox(
    height: 240,
    child: Center(child: CircularProgressIndicator()),
  );
}

class _TimelineContent extends StatelessWidget {
  const _TimelineContent({
    required this.viewModel,
    required this.rows,
    required this.camerasLoading,
    required this.camerasEmpty,
    required this.cameraError,
    required this.now,
  });

  final RecordingTimelineViewModel viewModel;
  final List<_CameraRow> rows;
  final bool camerasLoading;
  final bool camerasEmpty;
  final Object? cameraError;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    if (camerasLoading && camerasEmpty) return const _LoadingState();
    if (cameraError != null && camerasEmpty) {
      return const _MessageCard(
        icon: Icons.videocam_off_outlined,
        message: 'Camera data is unavailable.',
      );
    }
    if (viewModel.loading && !viewModel.loaded) return const _LoadingState();
    if (rows.isEmpty) {
      return const _MessageCard(
        icon: Icons.videocam_off_outlined,
        message: 'No cameras available.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (viewModel.items.isEmpty && viewModel.error == null)
          const _MessageCard(
            icon: Icons.timeline_rounded,
            message: 'No recordings in this time window.',
          ),
        _TimelineTable(
          viewModel: viewModel,
          rows: rows,
          now: now,
          onSelect: viewModel.selectAt,
          onScrub: viewModel.seekTo,
          onNoFootage: viewModel.markNoFootage,
        ),
      ],
    );
  }
}

class _TimelineControls extends StatelessWidget {
  const _TimelineControls({required this.viewModel});
  final RecordingTimelineViewModel viewModel;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    runSpacing: 6,
    children: [
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        children: [
          IconButton(
            tooltip: viewModel.zoom == RecordingTimelineZoom.day
                ? 'Previous day'
                : 'Previous window',
            visualDensity: VisualDensity.compact,
            onPressed: viewModel.zoom == RecordingTimelineZoom.day
                ? viewModel.previousDay
                : viewModel.previousWindow,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          OutlinedButton(
            onPressed: viewModel.today,
            child: const Text('Today'),
          ),
          IconButton(
            tooltip: viewModel.zoom == RecordingTimelineZoom.day
                ? 'Next day'
                : 'Next window',
            visualDensity: VisualDensity.compact,
            onPressed: viewModel.zoom == RecordingTimelineZoom.day
                ? viewModel.nextDay
                : viewModel.nextWindow,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
          const SizedBox(width: 6),
          Text(
            viewModel.zoom == RecordingTimelineZoom.day
                ? _formatDay(viewModel.dayStart)
                : '${_formatDay(viewModel.dayStart)}  '
                      '${_formatTime(viewModel.windowStart)}–'
                      '${_formatTime(viewModel.windowEnd)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
      SegmentedButton<RecordingTimelineZoom>(
        showSelectedIcon: false,
        segments: [
          for (final zoom in RecordingTimelineZoom.values)
            ButtonSegment(value: zoom, label: Text(zoom.label)),
        ],
        selected: {viewModel.zoom},
        onSelectionChanged: (selection) => viewModel.setZoom(selection.single),
      ),
    ],
  );
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, color: Colors.white38),
        const SizedBox(width: 8),
        Flexible(child: Text(message)),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(width: 8),
          TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ],
    ),
  );
}

import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/presentation/view_models/recording_timeline_view_model.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_details_dialog.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_list_widget.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_timeline_widget.dart';
import 'package:flutter/material.dart';

class RecordingLibrary extends StatefulWidget {
  const RecordingLibrary({
    super.key,
    required this.recordings,
    required this.onRefresh,
    required this.onLoadMore,
    required this.onSetExpiry,
    required this.hasMore,
    required this.loadingMore,
    required this.updatingExpiry,
    this.view = RecordingLibraryView.grid,
    this.filterFrom,
    this.filterTo,
    this.cameras = const [],
    this.camerasLoading = false,
    this.cameraError,
    this.selectedCameraIds = const {},
    this.timeline,
  });

  final List<Recording> recordings;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onLoadMore;
  final Future<Recording?> Function(Recording recording, DateTime? expiresAt)
  onSetExpiry;
  final bool hasMore;
  final bool loadingMore;
  final bool updatingExpiry;
  final RecordingLibraryView view;
  final DateTime? filterFrom;
  final DateTime? filterTo;
  final List<Camera> cameras;
  final bool camerasLoading;
  final Object? cameraError;
  final Set<String> selectedCameraIds;
  final RecordingTimelineViewModel? timeline;

  bool get hasDateFilter => filterFrom != null || filterTo != null;
  bool get hasRecordingFilter => hasDateFilter || selectedCameraIds.isNotEmpty;

  @override
  State<RecordingLibrary> createState() => _RecordingLibraryState();
}

class _RecordingLibraryState extends State<RecordingLibrary> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_handleScroll)
      ..dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients ||
        widget.loadingMore ||
        !widget.hasMore) {
      return;
    }

    final position = _scrollController.position;
    if (position.extentAfter <= 600) {
      widget.onLoadMore();
    }
  }

  Map<String, String> _cameraNames() => {
    for (final camera in widget.cameras) camera.id: camera.name,
  };

  Future<Recording?> _setExpiry(Recording recording) {
    if (widget.updatingExpiry) return Future<Recording?>.value(null);
    return promptAndUpdateRecordingExpiry(
      context: context,
      recording: recording,
      onSetExpiry: widget.onSetExpiry,
    );
  }

  Future<void> _openRecording(Recording recording) {
    var current = recording;
    final cameraName = _cameraNames()[recording.cameraId];
    return showDialog<void>(
      context: context,
      builder: (_) => RecordingDetailsDialog(
        recording: current,
        cameraName: cameraName,
        onSetExpiry: () async {
          final updated = await _setExpiry(current);
          if (updated != null) current = updated;
          return updated;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cameraNames = _cameraNames();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.view == RecordingLibraryView.grid)
          Expanded(
            child: RefreshIndicator(
              onRefresh: widget.onRefresh,
              child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  RecordingSliverGrid(
                    recordings: widget.recordings,
                    onOpen: _openRecording,
                    cameraNames: cameraNames,
                    emptyMessage: widget.hasRecordingFilter
                        ? 'No recordings match the active filters.'
                        : 'No finalized recordings yet.',
                  ),
                  if (widget.loadingMore)
                    const SliverPadding(
                      padding: EdgeInsets.only(top: 24),
                      sliver: SliverToBoxAdapter(
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    )
                  else if (!widget.hasMore && widget.recordings.isNotEmpty)
                    const SliverPadding(
                      padding: EdgeInsets.only(top: 24),
                      sliver: SliverToBoxAdapter(
                        child: Center(
                          child: Text(
                            'All recordings loaded',
                            style: TextStyle(
                              color: Colors.white38,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 44)),
                ],
              ),
            ),
          )
        else
          Expanded(
            child: RecordingTimelineWidget(
              viewModel: widget.timeline!,
              cameras: widget.cameras,
              camerasLoading: widget.camerasLoading,
              cameraError: widget.cameraError,
              updatingExpiry: widget.updatingExpiry,
              onSetExpiry: (recording) async =>
                  (await _setExpiry(recording)) != null,
            ),
          ),
      ],
    );
  }
}

enum RecordingLibraryView { grid, timeline }

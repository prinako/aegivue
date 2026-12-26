import 'dart:async';

import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/presentation/view_models/camera_list_view_model.dart';
import 'package:aegivue/features/dashboard/presentation/view_models/app_header_actions_view_model.dart';
import 'package:aegivue/features/events/domain/event.dart';
import 'package:aegivue/features/events/presentation/motion_events_page.dart';
import 'package:aegivue/features/events/presentation/view_models/event_list_view_model.dart';
import 'package:aegivue/shared/widgets/app_error_state_widget.dart';
import 'package:aegivue/shared/widgets/app_inline_error_widget.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

class EventsSectionPage extends StatefulWidget {
  const EventsSectionPage({super.key});

  @override
  State<EventsSectionPage> createState() => _EventsSectionPageState();
}

class _EventsSectionPageState extends State<EventsSectionPage> {
  static const int _section = 3;
  final Object _headerOwner = Object();
  AppHeaderActionsViewModel? _headerActions;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final headerActions = _maybeHeaderActions(context);
    if (identical(headerActions, _headerActions)) return;
    final previous = _headerActions;
    _headerActions = headerActions;
    if (previous != null) {
      _scheduleUnregister(previous);
    }
    if (headerActions == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_headerActions, headerActions)) return;
      headerActions.register(
        section: _section,
        owner: _headerOwner,
        builder: _buildHeaderActions,
      );
    });
  }

  @override
  void dispose() {
    final headerActions = _headerActions;
    _headerActions = null;
    if (headerActions != null) {
      _scheduleUnregister(headerActions);
    }
    super.dispose();
  }

  AppHeaderActionsViewModel? _maybeHeaderActions(BuildContext context) {
    try {
      return context.read<AppHeaderActionsViewModel>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  void _scheduleUnregister(AppHeaderActionsViewModel headerActions) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        headerActions.unregister(section: _section, owner: _headerOwner);
      } on FlutterError {
        // The header actions provider may be disposed in the same teardown.
      }
    });
  }

  Widget _buildHeaderActions(BuildContext context) =>
      const _EventsHeaderActions();

  void _openEvent(AegivueEvent event) {
    final cameraId = Uri.encodeQueryComponent(event.cameraId);
    final at = Uri.encodeQueryComponent(
      event.startedAt.toUtc().toIso8601String(),
    );
    GoRouter.maybeOf(
      context,
    )?.go('/recordings?view=timeline&cameraId=$cameraId&at=$at');
  }

  @override
  Widget build(BuildContext context) {
    final events = context.watch<EventListViewModel>();
    if (events.loading && !events.loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (events.error != null && !events.loaded) {
      return AppErrorStateWidget(onRetry: events.load, error: events.error);
    }
    return Column(
      children: [
        if (events.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: AppInlineErrorWidget(
              message: 'Unable to refresh motion events',
              onRetry: events.refresh,
            ),
          ),
        Expanded(
          child: MotionEventsPage(
            events: events.items,
            onRefresh: events.refresh,
            onLoadMore: events.loadMore,
            hasMore: events.hasMore,
            loadingMore: events.loadingMore,
            hasFilter: events.cameraId != null,
            onOpenEvent: _openEvent,
          ),
        ),
      ],
    );
  }
}

class _EventsHeaderActions extends StatelessWidget {
  const _EventsHeaderActions();

  @override
  Widget build(BuildContext context) {
    final events = context.watch<EventListViewModel>();
    final cameras = context.watch<CameraListViewModel>();
    return _EventCameraFilterControl(
      cameras: cameras.items,
      selectedCameraId: events.cameraId,
      loading: cameras.loading && !cameras.loaded,
      error: cameras.error,
      onSelect: events.applyCameraFilter,
      onClear: events.clearCameraFilter,
    );
  }
}

class _EventCameraFilterControl extends StatelessWidget {
  const _EventCameraFilterControl({
    required this.cameras,
    required this.selectedCameraId,
    required this.loading,
    required this.error,
    required this.onSelect,
    required this.onClear,
  });

  static const String _allCamerasValue = '';

  final List<Camera> cameras;
  final String? selectedCameraId;
  final bool loading;
  final Object? error;
  final Future<void> Function(String? cameraId) onSelect;
  final Future<void> Function() onClear;

  @override
  Widget build(BuildContext context) {
    final selectedId = selectedCameraId;
    final sortedCameras = [...cameras]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final canOpen = sortedCameras.isNotEmpty || selectedId != null;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopupMenuButton<String>(
            tooltip: 'Filter by camera',
            enabled: canOpen,
            initialValue: selectedId ?? _allCamerasValue,
            onSelected: (value) => _handleSelection(value, selectedId),
            itemBuilder: (_) => _buildMenuItems(sortedCameras, selectedId),
            child: _buildTriggerButton(canOpen, selectedId),
          ),
          if (selectedId != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Clear camera filter',
              onPressed: () => unawaited(onClear()),
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ],
      ),
    );
  }

  void _handleSelection(String value, String? selectedId) {
    if (value == _allCamerasValue) {
      if (selectedId != null) unawaited(onClear());
      return;
    }
    if (value != selectedId) unawaited(onSelect(value));
  }

  List<PopupMenuEntry<String>> _buildMenuItems(
    List<Camera> sortedCameras,
    String? selectedId,
  ) {
    final hasSelectedCamera =
        selectedId != null &&
        sortedCameras.any((camera) => camera.id == selectedId);
    return <PopupMenuEntry<String>>[
      CheckedPopupMenuItem<String>(
        value: _allCamerasValue,
        checked: selectedId == null,
        child: const Text('All cameras'),
      ),
      if (selectedId != null && !hasSelectedCamera)
        CheckedPopupMenuItem<String>(
          value: selectedId,
          checked: true,
          child: Text('$selectedId (unavailable)'),
        ),
      for (final camera in sortedCameras)
        CheckedPopupMenuItem<String>(
          value: camera.id,
          checked: selectedId == camera.id,
          child: Text(camera.name),
        ),
    ];
  }

  Widget _buildTriggerButton(bool canOpen, String? selectedId) {
    return IgnorePointer(
      child: OutlinedButton.icon(
        onPressed: canOpen ? () {} : null,
        icon: const Icon(Icons.videocam_outlined),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_label(selectedId)),
            if (canOpen) ...[
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ],
        ),
      ),
    );
  }

  String _label(String? selectedId) {
    if (selectedId != null) {
      for (final camera in cameras) {
        if (camera.id == selectedId) return camera.name;
      }
      return selectedId;
    }
    if (loading) return 'Loading cameras';
    if (error != null) return 'Camera filter unavailable';
    if (cameras.isEmpty) return 'No cameras';
    return 'All cameras';
  }
}

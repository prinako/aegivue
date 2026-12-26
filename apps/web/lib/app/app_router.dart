import 'dart:async';

import 'package:aegivue/features/cameras/data/camera_repository.dart';
import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/presentation/camera_settings_page.dart';
import 'package:aegivue/features/cameras/presentation/fullscreen_live_camera_page.dart';
import 'package:aegivue/features/cameras/presentation/live_section_page.dart';
import 'package:aegivue/features/cameras/presentation/view_models/camera_editor_view_model.dart';
import 'package:aegivue/features/cameras/presentation/view_models/camera_list_view_model.dart';
import 'package:aegivue/features/dashboard/presentation/dashboard_page.dart';
import 'package:aegivue/features/dashboard/presentation/overview_section_page.dart';
import 'package:aegivue/features/events/presentation/events_section_page.dart';
import 'package:aegivue/features/recordings/presentation/recordings_section_page.dart';
import 'package:aegivue/shared/widgets/app_error_state_widget.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

GoRouter createAppRouter({String initialLocation = '/'}) {
  GoRouter.optionURLReflectsImperativeAPIs = true;
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, navigationShell) =>
            DashboardPage(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const OverviewSectionPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/live',
                builder: (_, _) => const LiveSectionPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/recordings',
                builder: (_, _) => const RecordingsSectionPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/events',
                builder: (_, _) => const EventsSectionPage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/live/:id',
        builder: (_, state) =>
            _FullscreenLiveCameraRoute(cameraId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/cameras/new',
        builder: (_, _) => const _CameraEditorRoute(),
      ),
      GoRoute(
        path: '/cameras/:id',
        builder: (_, state) =>
            _CameraEditorRoute(cameraId: state.pathParameters['id']!),
      ),
    ],
  );
}

final GoRouter appRouter = createAppRouter();

class _FullscreenLiveCameraRoute extends StatelessWidget {
  const _FullscreenLiveCameraRoute({required this.cameraId});

  final String cameraId;

  @override
  Widget build(BuildContext context) {
    final cameras = context.watch<CameraListViewModel>();
    if (!cameras.loaded) {
      if (cameras.error != null) {
        return _FallbackScaffold(
          fallbackLocation: '/live',
          backgroundColor: Colors.black,
          body: AppErrorStateWidget(
            onRetry: cameras.load,
            error: cameras.error,
          ),
        );
      }
      return const _FallbackScaffold(
        fallbackLocation: '/live',
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final camera = cameras.findById(cameraId);
    if (camera == null) {
      return const _CameraNotFoundScaffold(
        fallbackLocation: '/live',
        fallbackLabel: 'Back to live view',
        backgroundColor: Colors.black,
      );
    }

    return FullscreenLiveCameraPage(camera: camera);
  }
}

class _CameraEditorRoute extends StatelessWidget {
  const _CameraEditorRoute({this.cameraId});

  final String? cameraId;

  @override
  Widget build(BuildContext context) {
    final id = cameraId;
    if (id != null) {
      final cameras = context.watch<CameraListViewModel>();
      if (!cameras.loaded) {
        if (cameras.error != null) {
          return _FallbackScaffold(
            fallbackLocation: '/',
            body: AppErrorStateWidget(
              onRetry: cameras.load,
              error: cameras.error,
            ),
          );
        }
        return const _FallbackScaffold(
          fallbackLocation: '/',
          body: Center(child: CircularProgressIndicator()),
        );
      }

      final camera = cameras.findById(id);
      if (camera == null) {
        return const _CameraNotFoundScaffold(
          fallbackLocation: '/',
          fallbackLabel: 'Back to overview',
        );
      }
      return _provideEditor(context, camera: camera);
    }

    return _provideEditor(context);
  }

  Widget _provideEditor(BuildContext context, {Camera? camera}) {
    return ChangeNotifierProvider(
      create: (context) => CameraEditorViewModel(
        context.read<CameraRepository>(),
        editing: camera != null,
      ),
      child: CameraSettingsPage(
        camera: camera,
        onDeepLinkSaved: (savedCamera) {
          final cameras = context.read<CameraListViewModel>();
          cameras.upsert(savedCamera);
          unawaited(cameras.refresh());
        },
      ),
    );
  }
}

class _FallbackScaffold extends StatelessWidget {
  const _FallbackScaffold({
    required this.fallbackLocation,
    required this.body,
    this.backgroundColor,
  });

  final String fallbackLocation;
  final Widget body;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        backgroundColor: backgroundColor,
        leading: IconButton(
          tooltip: 'Back',
          onPressed: () {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop();
            } else {
              context.go(fallbackLocation);
            }
          },
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: body,
    );
  }
}

class _CameraNotFoundScaffold extends StatelessWidget {
  const _CameraNotFoundScaffold({
    required this.fallbackLocation,
    required this.fallbackLabel,
    this.backgroundColor,
  });

  final String fallbackLocation;
  final String fallbackLabel;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    return _FallbackScaffold(
      fallbackLocation: fallbackLocation,
      backgroundColor: backgroundColor,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.videocam_off_outlined,
              size: 40,
              color: Colors.white38,
            ),
            const SizedBox(height: 12),
            const Text(
              'Camera not found',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: () {
                final navigator = Navigator.of(context);
                if (navigator.canPop()) {
                  navigator.pop();
                } else {
                  context.go(fallbackLocation);
                }
              },
              child: Text(fallbackLabel),
            ),
          ],
        ),
      ),
    );
  }
}

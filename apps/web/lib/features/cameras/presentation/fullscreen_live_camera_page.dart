import 'package:aegivue/core/utils/formatters.dart';
import 'package:aegivue/features/cameras/domain/camera.dart';
import 'package:aegivue/features/cameras/presentation/live_camera_view.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class FullscreenLiveCameraPage extends StatelessWidget {
  const FullscreenLiveCameraPage({super.key, required this.camera});

  final Camera camera;

  @override
  Widget build(BuildContext context) {
    final online = camera.runtimeState == 'online';
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        leading: canPop
            ? null
            : IconButton(
                tooltip: 'Back',
                onPressed: () => GoRouter.maybeOf(context)?.go('/live'),
                icon: const Icon(Icons.arrow_back),
              ),
        title: Text(camera.name),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                Formatters.cameraState(camera.runtimeState),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          ),
        ],
      ),
      body: Center(
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: LiveCameraView(cameraId: camera.id, online: online),
        ),
      ),
    );
  }
}

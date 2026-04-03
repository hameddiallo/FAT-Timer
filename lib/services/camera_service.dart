import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

class CameraService {
  CameraController? controller;
  String? errorMessage;

  bool get isInitialized => controller?.value.isInitialized ?? false;

  Future<void> initialize(List<CameraDescription> cameras) async {
    if (cameras.isEmpty) {
      errorMessage = 'No cameras found on this device.';
      return;
    }

    final camera = cameras.firstWhere(
      (cam) => cam.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );

    try {
      if (controller != null) {
        await controller!.dispose();
        controller = null;
      }
      controller = CameraController(
        camera,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup:
            kIsWeb ? ImageFormatGroup.bgra8888 : ImageFormatGroup.yuv420,
      );

      await controller!.initialize();
      errorMessage = null;
    } catch (e) {
      errorMessage = e.toString();
    }
  }

  void dispose() {
    controller?.dispose();
    controller = null;
  }
}

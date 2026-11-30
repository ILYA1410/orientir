import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:image/image.dart' as image;

class FrameData {
  const FrameData(
    this.width,
    this.height,
    this.planes,
    this.strides,
    this.steps,
    this.rotation, {
    this.maxEdge = 480,
  });

  FrameData.fromCamera(CameraImage frame, this.rotation, {this.maxEdge = 480})
    : width = frame.width,
      height = frame.height,
      planes = frame.planes.map((plane) => plane.bytes).toList(),
      strides = frame.planes.map((plane) => plane.bytesPerRow).toList(),
      steps = frame.planes.map((plane) => plane.bytesPerPixel ?? 1).toList();

  final int width;
  final int height;
  final List<Uint8List> planes;
  final List<int> strides;
  final List<int> steps;
  final int rotation;
  final int maxEdge;
}

Uint8List encodeCameraJpeg(FrameData frame) {
  if (frame.planes.length != 3) {
    throw const FormatException('Expected Android YUV420 with three planes');
  }
  final maxEdge = frame.maxEdge;
  final edge = frame.width > frame.height ? frame.width : frame.height;
  final scale = edge > maxEdge ? maxEdge / edge : 1.0;
  final width = (frame.width * scale).round();
  final height = (frame.height * scale).round();
  final rotated = frame.rotation == 90 || frame.rotation == 270;
  final rgb = Uint8List(width * height * 3);
  final step = switch (frame.rotation) {
    90 => height,
    180 => -1,
    270 => -height,
    _ => 1,
  };
  final [luma, blue, red] = frame.planes;
  final [yStride, uStride, vStride] = frame.strides;
  final [yStep, uStep, vStep] = frame.steps;
  for (var y = 0; y < height; y++) {
    final sourceY = y * frame.height ~/ height;
    var pixel = switch (frame.rotation) {
      90 => height - 1 - y,
      180 => (height - y) * width - 1,
      270 => (width - 1) * height + y,
      _ => y * width,
    };
    for (var x = 0; x < width; x++, pixel += step) {
      final sourceX = x * frame.width ~/ width;
      final yy = luma[sourceY * yStride + sourceX * yStep];
      final u = blue[(sourceY ~/ 2) * uStride + (sourceX ~/ 2) * uStep] - 128;
      final v = red[(sourceY ~/ 2) * vStride + (sourceX ~/ 2) * vStep] - 128;
      final index = pixel * 3;
      rgb[index] = (yy + ((359 * v) >> 8)).clamp(0, 255);
      rgb[index + 1] = (yy - ((88 * u + 183 * v) >> 8)).clamp(0, 255);
      rgb[index + 2] = (yy + ((454 * u) >> 8)).clamp(0, 255);
    }
  }
  final picture = image.Image.fromBytes(
    width: rotated ? height : width,
    height: rotated ? width : height,
    bytes: rgb.buffer,
    numChannels: 3,
    order: image.ChannelOrder.rgb,
  );
  return image.encodeJpg(picture, quality: 70);
}

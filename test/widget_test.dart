import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:orientir/camera_frame.dart';
import 'package:orientir/lan.dart';
import 'package:orientir/main.dart';

void main() {
  test(
    'Padded Android YUV rows rotate upright without reversing the scene',
    () {
      final frame = FrameData(
        4,
        2,
        [
          Uint8List.fromList([255, 255, 0, 0, 64, 64, 255, 255, 0, 0]),
          Uint8List.fromList([128, 128]),
          Uint8List.fromList([128, 128]),
        ],
        [6, 2, 2],
        [1, 1, 1],
        90,
      );
      final jpeg = image.decodeJpg(encodeCameraJpeg(frame))!;
      expect((jpeg.width, jpeg.height), (2, 4));
      expect(jpeg.getPixel(0, 0).r, greaterThan(200));
      expect(jpeg.getPixel(0, 3).r, lessThan(55));
    },
  );

  testWidgets('Media controls are hidden before connecting', (tester) async {
    await tester.pumpWidget(const Orientir());
    expect(find.text('Подключить'), findsOneWidget);
    expect(find.text('Спросить голосом'), findsNothing);
    expect(find.text('Описать, что передо мной'), findsNothing);
  });

  test('Only private IPv4 addresses can receive media', () {
    expect(serverAddress('192.168.1.5')?.port, 8765);
    expect(serverAddress('10.0.2.2:9000')?.port, 9000);
    expect(serverAddress('http://8.8.8.8:9000'), isNull);
    expect(serverAddress('http://192.168.1.5@8.8.8.8'), isNull);
    expect(serverAddress('http://192.168.1.5?proxy=example.org'), isNull);
  });
}

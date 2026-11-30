import 'dart:typed_data';

import 'package:flutter/widgets.dart';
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

  testWidgets('Camera screen comes before connection setup', (tester) async {
    await tester.pumpWidget(const Orientir());
    await tester.pump();
    expect(find.text('ПРЯМОЙ ОБЗОР'), findsOneWidget);
    expect(find.text('Подключить рабочую станцию'), findsOneWidget);
    expect(find.text('Ключ доступа'), findsNothing);
    expect(find.text('Спросить голосом'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Only HTTPS origins without credentials or paths can receive media', () {
    expect(serverAddress('orientir.example.com:8447')?.port, 8447);
    expect(serverAddress('https://orientir.example.com/')?.scheme, 'https');
    expect(serverAddress('http://192.168.1.5:8765'), isNull);
    expect(serverAddress('https://user@orientir.example.com'), isNull);
    expect(serverAddress('https://orientir.example.com/files'), isNull);
  });
}

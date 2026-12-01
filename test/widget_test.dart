import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:orientir/camera_frame.dart';
import 'package:orientir/lan.dart';
import 'package:orientir/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestRelay extends LanClient {
  _TestRelay(this.readHealth) : super(Uri.https('orientir.example.com'), '');

  final Map<String, dynamic> Function() readHealth;

  @override
  Future<Map<String, dynamic>> health() async => readHealth();
}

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
    expect(find.text('Камера'), findsOneWidget);
    expect(find.text('Подключить рабочую станцию'), findsNothing);
    expect(find.text('Ключ доступа'), findsNothing);
    expect(find.text('Спросить голосом'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('The app follows relay availability without manual pairing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var ready = false;
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: InspectScreen(
          createClient: (address, code) {
            expect(address, serverAddress(publicRelay));
            expect(code, isEmpty);
            attempts++;
            return _TestRelay(() {
              if (!ready) throw const LanError('Unavailable', statusCode: 503);
              return {'ok': true, 'speech': true};
            });
          },
        ),
      ),
    );
    await tester.pump();
    expect(attempts, 1);
    expect(find.text('Нет доступных станций'), findsOneWidget);
    ready = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Подключено'), findsOneWidget);
    ready = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Нет доступных станций'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Only HTTPS origins without credentials or paths can receive media', () {
    expect(serverAddress('orientir.example.com:8447')?.port, 8447);
    expect(serverAddress('https://orientir.example.com/')?.scheme, 'https');
    expect(serverAddress('http://192.168.1.5:8765'), isNull);
    expect(serverAddress('https://user@orientir.example.com'), isNull);
    expect(serverAddress('https://orientir.example.com/files'), isNull);
  });

  testWidgets('A valid private key is saved while all stations are stopped', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const key = 'example_private_phone_access';
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: InspectScreen(
          createClient: (_, code) {
            return _TestRelay(() {
              final status = code == key ? 503 : 401;
              throw LanError('No connection', statusCode: status);
            });
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Нужен ключ доступа'), findsOneWidget);
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Адрес и ключ доступа'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Ключ доступа'), key);
    await tester.ensureVisible(find.text('Подключить'));
    await tester.tap(find.text('Подключить'));
    await tester.pumpAndSettle();
    expect(find.text('Нет доступных станций'), findsOneWidget);
    expect(find.text('Ключ доступа'), findsNothing);
    expect(
      (await SharedPreferences.getInstance()).getString('relay_code'),
      key,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

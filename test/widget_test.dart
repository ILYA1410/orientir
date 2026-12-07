import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  test('iOS BGRA frames respect row padding and RGB channel order', () {
    const stride = 72;
    final bytes = Uint8List(stride * 16);
    for (var y = 0; y < 16; y++) {
      for (var x = 0; x < 16; x++) {
        bytes[y * stride + x * 4 + (y < 8 ? 2 : 0)] = 255;
      }
    }
    final encoded = encodeCameraJpeg(
      FrameData(16, 16, [bytes], [stride], [4], 0, isBgra: true),
    );
    final decoded = image.decodeJpg(encoded)!;
    expect(decoded.getPixel(8, 3).r, greaterThan(230));
    expect(decoded.getPixel(8, 12).b, greaterThan(230));
  });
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
    SharedPreferences.setMockInitialValues({
      'relay_origin': 'https://previous.example.com',
      'relay_code': 'discarded_private_phone_access',
    });
    const channel = MethodChannel('orientir/wake');
    final feedback = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'feedback') feedback.add(call.arguments as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(feedback, ['failconnect']);
    ready = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Подключено'), findsOneWidget);
    ready = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Нет доступных станций'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(feedback, ['failconnect', 'loaded', 'failconnect']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Only HTTPS origins without credentials or paths can receive media', () {
    expect(serverAddress('orientir.example.com:8447')?.port, 8447);
    expect(serverAddress('https://orientir.example.com/')?.scheme, 'https');
    expect(serverAddress('http://192.168.1.5:8765'), isNull);
    expect(serverAddress('https://user@orientir.example.com'), isNull);
    expect(serverAddress('https://orientir.example.com/files'), isNull);
  });

  testWidgets(
    'Developer mode unlocks overrides and can restore the project relay',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const key = 'example_private_phone_access';
      final custom = serverAddress('https://private.example.com:8447');
      final connections = <(Uri, String)>[];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: InspectScreen(
            createClient: (address, code) {
              connections.add((address, code));
              return _TestRelay(() {
                if (address == custom && code == key) {
                  throw const LanError('Unavailable', statusCode: 503);
                }
                return {'ok': true, 'speech': true};
              });
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> openConnection() async {
        await tester.tap(find.byTooltip('Настройки'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Адрес и ключ доступа'));
        await tester.pumpAndSettle();
      }

      final toggle = find.widgetWithText(
        CheckboxListTile,
        'Режим разработчика',
      );
      final address = find.widgetWithText(TextField, 'Адрес сервера');
      final accessKey = find.widgetWithText(TextField, 'Ключ доступа');
      expect(connections.single, (serverAddress(publicRelay), ''));
      await openConnection();
      expect(tester.widget<CheckboxListTile>(toggle).value, isFalse);
      expect(tester.widget<TextField>(address).enabled, isFalse);
      expect(tester.widget<TextField>(address).controller!.text, publicRelay);
      expect(tester.widget<TextField>(accessKey).enabled, isFalse);
      expect(tester.widget<TextField>(accessKey).controller!.text, isEmpty);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.enterText(address, custom.toString());
      await tester.enterText(accessKey, key);
      await tester.ensureVisible(find.text('Подключить'));
      await tester.tap(find.text('Подключить'));
      await tester.pumpAndSettle();
      expect(find.text('Нет доступных станций'), findsOneWidget);
      expect(find.text('Ключ доступа'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('relay_developer_mode'), isTrue);
      expect(prefs.getString('relay_code'), key);
      expect(connections.last, (custom, key));

      await openConnection();
      expect(tester.widget<CheckboxListTile>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(address).enabled, isFalse);
      expect(tester.widget<TextField>(address).controller!.text, publicRelay);
      await tester.ensureVisible(find.text('Вернуть стандартное подключение'));
      await tester.tap(find.text('Вернуть стандартное подключение'));
      await tester.pumpAndSettle();
      expect(find.text('Подключено'), findsOneWidget);
      expect(connections.last, (serverAddress(publicRelay), ''));
      expect(prefs.getBool('relay_developer_mode'), isFalse);
      expect(prefs.getString('relay_code'), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orientir/lan.dart';
import 'package:orientir/ui/inspect_view.dart';
import 'package:orientir/ui/orientir_theme.dart';

const _description =
    'Перед вами длинный стол у окна. На столе стоит белая кружка '
    'рядом с закрытой синей книгой. Слева виден стул, справа — окно с мягким '
    'дневным светом. Между предметами достаточно свободного места.';

void main() {
  setUpAll(() async {
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot == null) {
      throw StateError('FLUTTER_ROOT is required for preview fonts');
    }
    final loader = FontLoader('Roboto');
    for (final weight in ['regular', 'medium', 'bold']) {
      final path =
          '$flutterRoot/bin/cache/artifacts/material_fonts/roboto-$weight.ttf';
      loader.addFont(
        File(path).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
    }
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        File(
          '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
        ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
    await icons.load();
  });

  for (final state in ['connection', 'live', 'loading', 'expanded', 'menu']) {
    testWidgets('MD3 $state reference render at 390x844', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final address = TextEditingController(text: publicRelay);
      final code = TextEditingController();
      addTearDown(address.dispose);
      addTearDown(code.dispose);
      final ready = state != 'connection';
      var wakeEnabled = false;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-render'),
          child: MaterialApp(
            theme: orientirTheme(),
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: const TextScaler.linear(1.16),
              ),
              child: child!,
            ),
            home: InspectView(
              address: address,
              code: code,
              preview: ready ? const _CameraStandIn() : null,
              configuring: !ready,
              serverReady: ready,
              status: ready
                  ? 'Осмотр включён. Сервер на связи.'
                  : 'Сессия остановлена.',
              summary: 'Перед вами стол. На нём кружка и книга.',
              answer: state == 'expanded' ? _description : '',
              asking: state == 'loading',
              voiceAvailable: ready,
              largeText: true,
              onConnect: () {},
              onConfigure: () {},
              onToggleDeveloperMode: (_) {},
              onToggleLargeText: () {},
              onToggleWake: () => wakeEnabled = true,
              onRead: () {},
              onStop: () {},
              onDescribe: () {},
              onRecord: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (state == 'menu') {
        await tester.tap(find.byTooltip('Настройки'));
        await tester.pumpAndSettle();
        expect(find.text('Голосовая активация'), findsOneWidget);
        expect(find.text('Крупный шрифт'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('preview-render')),
        matchesGoldenFile('goldens/md3_$state.png'),
      );
      if (state == 'menu') {
        await tester.tap(
          find.widgetWithText(
            CheckedPopupMenuItem<String>,
            'Голосовая активация',
          ),
        );
        await tester.pumpAndSettle();
        expect(wakeEnabled, isTrue);
      }
    });
  }
}

/// Deterministic test double for the real camera texture; never used in the app.
class _CameraStandIn extends StatelessWidget {
  const _CameraStandIn();
  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Color(0xFFDDE5DC),
    child: Center(
      child: Icon(Icons.videocam_outlined, size: 42, color: Color(0xFF6A8477)),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orientir/ui/inspect_view.dart';
import 'package:orientir/ui/orientir_theme.dart';

const fiveLines = 'Первое\nВторое\nТретье\nЧетвёртое\nПятое';
const sixLines = '$fiveLines\nШестое';

void main() {
  test(
    'Line measurement follows available width and accessibility text scale',
    () {
      const text =
          'Стол и кружка. Книга и стул. Окно и растение. Диван и подушка.';
      const style = TextStyle(fontSize: 15, height: 1.4);
      final wide = sceneAnswerLineCount(
        text,
        width: 300,
        style: style,
        textScaler: TextScaler.noScaling,
      );
      final narrow = sceneAnswerLineCount(
        text,
        width: 150,
        style: style,
        textScaler: TextScaler.noScaling,
      );
      final enlarged = sceneAnswerLineCount(
        text,
        width: 300,
        style: style,
        textScaler: const TextScaler.linear(2),
      );
      expect(narrow, greaterThan(wide));
      expect(enlarged, greaterThan(wide));
    },
  );
  Future<void> showWorkspace(
    WidgetTester tester, {
    String answer = '',
    bool busy = false,
    bool reducedMotion = false,
    Widget preview = const ColoredBox(color: Colors.blueGrey),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: orientirTheme(),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reducedMotion),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: InspectionWorkspace(
                  preview: preview,
                  answer: answer,
                  busy: busy,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void phoneSize(WidgetTester tester, {double width = 390}) {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('Stop reply replaces repeat while speech is playing', (
    tester,
  ) async {
    phoneSize(tester);
    final address = TextEditingController();
    final code = TextEditingController();
    addTearDown(address.dispose);
    addTearDown(code.dispose);
    var stops = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: orientirTheme(),
        home: InspectView(
          address: address,
          code: code,
          status: 'Осмотр включён. Сервер на связи.',
          preview: const ColoredBox(color: Colors.blueGrey),
          serverReady: true,
          answer: 'Стол перед вами.',
          onConnect: () {},
          onStop: () {},
          onDescribe: () {},
          onRecord: () {},
          onRepeat: () {},
          onInterrupt: () => stops++,
        ),
      ),
    );
    final stop = find.text('Прервать ответ');
    expect(find.text('Повторить подсказку'), findsNothing);
    await tester.ensureVisible(stop);
    await tester.tap(stop);
    expect(stops, 1);
  });

  testWidgets(
    'Five rendered lines keep the live camera; six expand the answer',
    (tester) async {
      phoneSize(tester);
      await showWorkspace(tester, answer: fiveLines);
      expect(find.byKey(const ValueKey('answer-card')), findsNothing);
      expect(
        tester.getSize(find.byKey(const ValueKey('camera-motion'))).height,
        greaterThan(100),
      );
      await showWorkspace(tester, answer: sixLines);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(const ValueKey('answer-card')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('camera-motion'))).height,
        0,
      );
      expect(find.text(sixLines).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Camera subtree survives collapse and an interrupted reverse transition',
    (tester) async {
      phoneSize(tester);
      final previewKey = GlobalKey();
      Widget preview() => SizedBox(
        key: previewKey,
        height: 200,
        child: const ColoredBox(color: Colors.blueGrey),
      );
      await showWorkspace(tester, answer: 'Стол.', preview: preview());
      final originalElement = previewKey.currentContext;
      final initialHeight = tester
          .getSize(find.byKey(const ValueKey('camera-motion')))
          .height;
      await showWorkspace(tester, answer: sixLines, preview: preview());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      final middleHeight = tester
          .getSize(find.byKey(const ValueKey('camera-motion')))
          .height;
      expect(middleHeight, greaterThan(0));
      expect(middleHeight, lessThan(initialHeight));
      expect(previewKey.currentContext, same(originalElement));
      await showWorkspace(tester, answer: 'Стол.', preview: preview());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(
        tester.getSize(find.byKey(const ValueKey('camera-motion'))).height,
        greaterThan(100),
      );
      expect(previewKey.currentContext, same(originalElement));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('User can return to the camera and reopen the complete answer', (
    tester,
  ) async {
    phoneSize(tester);
    await showWorkspace(tester, answer: sixLines);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вернуть камеру'));
    await tester.tap(find.text('Вернуть камеру'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('camera-motion'))).height,
      greaterThan(100),
    );
    await tester.ensureVisible(find.text('Вернуть ответ'));
    await tester.tap(find.text('Вернуть ответ'));
    await tester.pumpAndSettle();
    expect(find.text(sixLines).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Expressive loading is present only during a request', (
    tester,
  ) async {
    phoneSize(tester);
    await showWorkspace(tester, busy: true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Формирую ответ…'), findsOneWidget);
    await showWorkspace(tester, answer: 'В кадре стол.');
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'Reduced motion keeps feedback without a looping shape animation',
    (tester) async {
      phoneSize(tester);
      await showWorkspace(
        tester,
        answer: sixLines,
        busy: true,
        reducedMotion: true,
      );
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Формирую ответ…'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('camera-motion'))).height,
        0,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Expanded layout retains the same header and actions without explanatory copy',
    (tester) async {
      phoneSize(tester);
      final address = TextEditingController();
      final code = TextEditingController();
      addTearDown(address.dispose);
      addTearDown(code.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: orientirTheme(),
          home: InspectView(
            address: address,
            code: code,
            status: 'Осмотр включён. Сервер на связи.',
            serverReady: true,
            preview: const ColoredBox(color: Colors.blueGrey),
            answer: sixLines,
            voiceAvailable: true,
            onConnect: () {},
            onStop: () {},
            onDescribe: () {},
            onRecord: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ОРИЕНТИР'), findsOneWidget);
      expect(find.text('Подключено'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Остановить осмотр'), 150);
      expect(find.text('Описать, что передо мной'), findsOneWidget);
      expect(find.text('Спросить голосом'), findsOneWidget);
      expect(find.textContaining('При коротком ответе'), findsNothing);
      expect(find.textContaining('Карточка выросла'), findsNothing);
      expect(find.textContaining('Больше текста'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Connection form stays usable on narrow screens with enlarged text',
    (tester) async {
      phoneSize(tester, width: 320);
      final address = TextEditingController();
      final code = TextEditingController();
      addTearDown(address.dispose);
      addTearDown(code.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: orientirTheme(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: InspectView(
              address: address,
              code: code,
              status: 'Сессия остановлена.',
              configuring: true,
              onConnect: () {},
              onStop: () {},
              onDescribe: () {},
              onRecord: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Подключить'));
      await tester.pumpAndSettle();
      expect(find.text('Подключить').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('An ongoing connection can be cancelled', (tester) async {
    phoneSize(tester);
    final address = TextEditingController();
    final code = TextEditingController();
    addTearDown(address.dispose);
    addTearDown(code.dispose);
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: orientirTheme(),
        home: InspectView(
          address: address,
          code: code,
          connecting: true,
          configuring: true,
          status: 'Подключение к компьютеру…',
          onConnect: () {},
          onStop: () => cancelled = true,
          onDescribe: () {},
          onRecord: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await tester.ensureVisible(find.text('Отменить подключение'));
    await tester.tap(find.text('Отменить подключение'));
    expect(cancelled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A thirty-line answer remains complete in the page scroll', (
    tester,
  ) async {
    phoneSize(tester);
    final answer = List.generate(
      30,
      (index) => 'Строка ${index + 1}',
    ).join('\n');
    await showWorkspace(tester, answer: answer);
    await tester.pumpAndSettle();
    final body = find.descendant(
      of: find.byKey(const ValueKey('answer-card')),
      matching: find.text(answer),
    );
    expect(tester.getSize(body).height, greaterThanOrEqualTo(600));
    await tester.ensureVisible(find.text('Вернуть камеру'));
    await tester.pumpAndSettle();
    expect(find.text('Вернуть камеру').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Active expanded state remains usable with enlarged text at 320dp',
    (tester) async {
      phoneSize(tester, width: 320);
      final address = TextEditingController();
      final code = TextEditingController();
      addTearDown(address.dispose);
      addTearDown(code.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: orientirTheme(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: InspectView(
              address: address,
              code: code,
              status: 'Осмотр включён. Сервер на связи.',
              serverReady: true,
              answer: sixLines,
              preview: const ColoredBox(color: Colors.blueGrey),
              voiceAvailable: true,
              onConnect: () {},
              onStop: () {},
              onDescribe: () {},
              onRecord: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Остановить осмотр'));
      await tester.pumpAndSettle();
      expect(find.text('Остановить осмотр').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'orientir_theme.dart';

int sceneAnswerLineCount(
  String text, {
  required double width,
  required TextStyle style,
  required TextScaler textScaler,
  TextDirection textDirection = TextDirection.ltr,
}) {
  if (text.isEmpty) return 0;
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: textDirection,
    textScaler: textScaler,
  )..layout(maxWidth: width.clamp(1, double.infinity));
  final count = painter.computeLineMetrics().length;
  painter.dispose();
  return count;
}

class InspectView extends StatelessWidget {
  const InspectView({
    super.key,
    required this.address,
    required this.code,
    required this.status,
    this.connectionStatus = 'Нет связи с сервисом',
    required this.onConnect,
    required this.onStop,
    required this.onDescribe,
    required this.onRecord,
    this.preview,
    this.configuring = false,
    this.serverReady = false,
    this.cameraOpening = false,
    this.onConfigure,
    this.onCancelSetup,
    this.developerMode = false,
    this.onToggleDeveloperMode,
    this.canResetConnection = false,
    this.onOpenCamera,
    this.answer = '',
    this.summary = '',
    this.transcript = '',
    this.connecting = false,
    this.stopping = false,
    this.asking = false,
    this.recording = false,
    this.micBusy = false,
    this.voiceAvailable = false,
    this.ttsFailed = false,
    this.onRepeat,
    this.onInterrupt,
    this.onRead,
    this.onToggleWake,
    this.onToggleLive,
    this.liveActive = false,
    this.onToggleLargeText,
    this.wakeState = 'off',
    this.largeText = false,
  });

  final TextEditingController address;
  final TextEditingController code;
  final String status;
  final String connectionStatus;
  final String answer;
  final String summary;
  final String transcript;
  final Widget? preview;
  final bool configuring;
  final bool serverReady;
  final bool cameraOpening;
  final VoidCallback? onConfigure;
  final VoidCallback? onCancelSetup;
  final bool developerMode;
  final ValueChanged<bool>? onToggleDeveloperMode;
  final bool canResetConnection;
  final VoidCallback? onOpenCamera;
  final bool connecting;
  final bool stopping;
  final bool asking;
  final bool recording;
  final bool micBusy;
  final bool voiceAvailable;
  final bool ttsFailed;
  final VoidCallback onConnect;
  final VoidCallback onStop;
  final VoidCallback onDescribe;
  final VoidCallback onRecord;
  final VoidCallback? onRepeat;
  final VoidCallback? onInterrupt;
  final VoidCallback? onRead;
  final VoidCallback? onToggleWake;
  final VoidCallback? onToggleLive;
  final bool liveActive;
  final VoidCallback? onToggleLargeText;
  final String wakeState;
  final bool largeText;

  @override
  Widget build(BuildContext context) {
    final ready = preview != null;
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: _Header(
                        connected: serverReady,
                        status: connectionStatus,
                      ),
                    ),
                    if (onToggleLargeText != null)
                      PopupMenuButton<String>(
                        tooltip: 'Настройки',
                        constraints: const BoxConstraints(maxWidth: 330),
                        position: PopupMenuPosition.under,
                        icon: const Icon(Icons.menu_rounded, size: 27),
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(52),
                          backgroundColor: OrientirColors.deep,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onSelected: (value) {
                          switch (value) {
                            case 'type':
                              onToggleLargeText?.call();
                            case 'wake':
                              onToggleWake?.call();
                            case 'live':
                              onToggleLive?.call();
                            case 'stop':
                              onStop();
                            case 'connect':
                              onConfigure?.call();
                          }
                        },
                        itemBuilder: (context) => [
                          CheckedPopupMenuItem(
                            value: 'type',
                            checked: largeText,
                            child: const Text('Крупный шрифт'),
                          ),
                          CheckedPopupMenuItem(
                            value: 'wake',
                            checked: wakeState != 'off',
                            enabled: onToggleWake != null && !recording,
                            child: const Text('Голосовая активация'),
                          ),
                          if (onToggleLive != null)
                            CheckedPopupMenuItem(
                              value: 'live',
                              checked: liveActive,
                              enabled:
                                  !recording &&
                                  !micBusy &&
                                  !asking &&
                                  !connecting,
                              child: Text(
                                liveActive
                                    ? 'Остановить Live'
                                    : 'Запустить Live (эксперимент)',
                              ),
                            ),
                          if (onConfigure != null && !configuring)
                            PopupMenuItem(
                              value: 'connect',
                              enabled:
                                  !connecting &&
                                  !asking &&
                                  !micBusy &&
                                  !recording,
                              child: const Text('Адрес и ключ доступа'),
                            ),
                          if (ready && !configuring)
                            const PopupMenuItem(
                              value: 'stop',
                              child: Text('Остановить осмотр'),
                            ),
                        ],
                      ),
                  ],
                ),
                if (wakeState != 'off') ...[
                  const SizedBox(height: 8),
                  _Notice(
                    icon: Icons.hearing,
                    text: wakeState == 'listening'
                        ? 'Скажите «Ориентир, слушай»'
                        : 'Загружаю голосовую модель…',
                    semanticLabel: wakeState == 'listening'
                        ? 'Голосовая активация готова. Произнесите название приложения, затем слово «слушай».'
                        : null,
                  ),
                ],
                const SizedBox(height: 16),
                AnimatedSwitcher(
                  duration: OrientirMotion.duration(
                    context,
                    OrientirMotion.medium,
                  ),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topCenter,
                    children: [...previous, ?current],
                  ),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0, 0.025),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: configuring
                      ? _ConnectionPanel(
                          key: const ValueKey('connection'),
                          address: address,
                          code: code,
                          status: status,
                          connecting: connecting,
                          developerMode: developerMode,
                          onToggleDeveloperMode: onToggleDeveloperMode,
                          canResetConnection: canResetConnection,
                          onConnect: onConnect,
                          onCancel: onCancelSetup ?? onStop,
                        )
                      : _activeBody(context),
                ),
                if (ttsFailed) ...[
                  const SizedBox(height: 16),
                  const _Notice(
                    icon: Icons.volume_off_outlined,
                    text:
                        'Русская озвучка недоступна. Выберите установленный '
                        'офлайн-голос в настройках Android и перезапустите приложение.',
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _activeBody(BuildContext context) {
    final disabled = asking || micBusy || preview == null || !serverReady;
    final normalStatus =
        status == 'Осмотр включён. Сервер на связи.' ||
        status == 'Ожидание кадра…';
    return Column(
      key: const ValueKey('inspection'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InspectionWorkspace(
          preview:
              preview ??
              ColoredBox(
                color: OrientirColors.camera,
                child: Center(
                  child: cameraOpening
                      ? const _ExpressiveLoader(
                          size: 32,
                          label: 'Включаю камеру',
                        )
                      : const Icon(
                          Icons.videocam_off_outlined,
                          color: Colors.white,
                          size: 42,
                        ),
                ),
              ),
          answer: answer,
          summary: preview == null
              ? (cameraOpening ? 'Включаю камеру…' : 'Камера выключена.')
              : (serverReady ? summary : 'Камера включена.'),
          busy: asking,
          announceAnswer: onRepeat == null,
        ),
        const SizedBox(height: 12),
        if (preview == null && !cameraOpening && onOpenCamera != null) ...[
          FilledButton.tonalIcon(
            onPressed: stopping ? null : onOpenCamera,
            icon: const Icon(Icons.videocam_outlined),
            label: const Text('Включить камеру'),
          ),
          const SizedBox(height: 10),
        ],
        FilledButton.icon(
          onPressed: disabled || recording ? null : onDescribe,
          style: FilledButton.styleFrom(
            backgroundColor: OrientirColors.yellow,
            foregroundColor: OrientirColors.ink,
          ),
          icon: const Icon(Icons.center_focus_weak_rounded),
          label: const Text(
            'Описать, что передо мной',
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 10),
        if (voiceAvailable)
          FilledButton.tonalIcon(
            onPressed: disabled ? null : onRecord,
            style: FilledButton.styleFrom(
              backgroundColor: recording
                  ? OrientirColors.deep
                  : OrientirColors.mint,
              foregroundColor: recording ? Colors.white : OrientirColors.deep,
            ),
            icon: Icon(recording ? Icons.stop_rounded : Icons.mic_none_rounded),
            label: Text(
              recording ? 'Закончить запись' : 'Спросить голосом',
              textAlign: TextAlign.center,
            ),
          ),
        OrientirMotion.resize(
          OrientirMotion.duration(context, OrientirMotion.medium),
          child: recording || micBusy
              ? Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _Notice(
                    icon: Icons.graphic_eq_rounded,
                    text: micBusy
                        ? 'Подготовка записи…'
                        : 'Говорите. Запись идёт.',
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (transcript.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Распознано: $transcript',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (onRead != null) ...[
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            onPressed: disabled || recording ? null : onRead,
            icon: const Icon(Icons.document_scanner_outlined),
            label: const Text('Читать текст', textAlign: TextAlign.center),
          ),
        ],
        if (onToggleLargeText == null)
          TextButton(
            onPressed: stopping ? null : onStop,
            child: const Text('Остановить осмотр'),
          ),
        if (onInterrupt != null)
          TextButton.icon(
            onPressed: onInterrupt,
            icon: const Icon(Icons.stop_rounded, size: 20),
            label: const Text('Прервать ответ'),
          )
        else if (onRepeat != null)
          TextButton.icon(
            onPressed: recording || micBusy || asking ? null : onRepeat,
            icon: const Icon(Icons.volume_up_outlined, size: 20),
            label: const Text('Повторить подсказку'),
          ),
        if (!normalStatus) ...[
          const SizedBox(height: 12),
          _Notice(icon: Icons.info_outline_rounded, text: status),
        ],
        const SizedBox(height: 12),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.connected, required this.status});
  final bool connected;
  final String status;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 16,
    runSpacing: 12,
    children: [
      const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OrientirMark(size: 34),
          SizedBox(width: 10),
          Flexible(
            child: Text(
              'ОРИЕНТИР',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                color: OrientirColors.deep,
              ),
            ),
          ),
        ],
      ),
      AnimatedContainer(
        duration: OrientirMotion.duration(context, OrientirMotion.quick),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: const ShapeDecoration(
          color: OrientirColors.mint,
          shape: StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (connected) ...[
              const SizedBox(
                width: 7,
                height: 7,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: OrientirColors.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 7),
            ],
            Flexible(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  connected ? 'Подключено' : status,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: OrientirColors.deep,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class OrientirMark extends StatelessWidget {
  const OrientirMark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: const CustomPaint(painter: _OrientirMarkPainter()),
    ),
  );
}

class _OrientirMarkPainter extends CustomPainter {
  const _OrientirMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 100, 100),
        const Radius.circular(22),
      ),
      Paint()..color = OrientirColors.deep,
    );
    const ring = Rect.fromLTWH(12, 12, 76, 76);
    final stroke = Paint()
      ..color = OrientirColors.cyan
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7;
    const gap = 0.10;
    canvas.drawArc(ring, -math.pi / 2 + gap, math.pi - 2 * gap, false, stroke);
    canvas.drawArc(ring, math.pi / 2 + gap, math.pi - 2 * gap, false, stroke);
    final arrow = Path()
      ..moveTo(50, 22)
      ..lineTo(69, 71)
      ..lineTo(50, 59)
      ..lineTo(31, 71)
      ..close();
    canvas.drawPath(arrow, Paint()..color = Colors.white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OrientirMarkPainter oldDelegate) => false;
}

class _ConnectionPanel extends StatelessWidget {
  const _ConnectionPanel({
    super.key,
    required this.address,
    required this.code,
    required this.status,
    required this.connecting,
    required this.developerMode,
    required this.onToggleDeveloperMode,
    required this.canResetConnection,
    required this.onConnect,
    required this.onCancel,
  });
  final TextEditingController address;
  final TextEditingController code;
  final String status;
  final bool connecting;
  final bool developerMode;
  final ValueChanged<bool>? onToggleDeveloperMode;
  final bool canResetConnection;
  final VoidCallback onConnect;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 12),
      Text(
        'Настройки сервиса',
        style: Theme.of(context).textTheme.headlineLarge,
      ),
      const SizedBox(height: 16),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('Режим разработчика'),
        value: developerMode,
        onChanged: connecting || onToggleDeveloperMode == null
            ? null
            : (value) => onToggleDeveloperMode!(value == true),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: address,
        enabled: developerMode && !connecting,
        minLines: 1,
        maxLines: developerMode ? 1 : 2,
        autocorrect: false,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
        style: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(fontWeight: FontWeight.w500),
        decoration: const InputDecoration(
          labelText: 'Адрес сервера',
          hintText: 'https://…',
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: code,
        enabled: developerMode && !connecting,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        keyboardType: TextInputType.visiblePassword,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) {
          if (developerMode && !connecting) onConnect();
        },
        style: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(fontWeight: FontWeight.w500),
        decoration: InputDecoration(
          labelText: 'Ключ доступа',
          helperText: developerMode ? null : 'Ключ не нужен.',
        ),
        inputFormatters: [LengthLimitingTextInputFormatter(128)],
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: connecting || (!developerMode && !canResetConnection)
            ? null
            : onConnect,
        child: AnimatedSwitcher(
          duration: OrientirMotion.duration(context, OrientirMotion.quick),
          child: connecting
              ? const _ExpressiveLoader(
                  size: 28,
                  label: 'Подключаюсь к компьютеру',
                )
              : Text(
                  !developerMode && canResetConnection
                      ? 'Вернуть стандартное подключение'
                      : 'Подключить',
                  key: const ValueKey('connect-label'),
                ),
        ),
      ),
      TextButton(
        onPressed: onCancel,
        child: Text(connecting ? 'Отменить подключение' : 'Вернуться к камере'),
      ),
      if (status.isNotEmpty && status != 'Сессия остановлена.') ...[
        const SizedBox(height: 12),
        _Notice(icon: Icons.info_outline_rounded, text: status),
      ],
    ],
  );
}

class InspectionWorkspace extends StatefulWidget {
  const InspectionWorkspace({
    super.key,
    required this.preview,
    this.answer = '',
    this.summary = '',
    this.busy = false,
    this.announceAnswer = false,
  });
  final Widget preview;
  final String answer;
  final String summary;
  final bool busy;
  final bool announceAnswer;

  @override
  State<InspectionWorkspace> createState() => _InspectionWorkspaceState();
}

class _InspectionWorkspaceState extends State<InspectionWorkspace> {
  bool _cameraRequested = false;

  @override
  void didUpdateWidget(InspectionWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.answer != oldWidget.answer) _cameraRequested = false;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = Theme.of(context).textTheme.bodyMedium!;
      final previewLines = sceneAnswerLineCount(
        widget.answer,
        width: constraints.maxWidth - 88,
        style: style,
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
      );
      final expanded = previewLines > 5 && !_cameraRequested;
      final lines = sceneAnswerLineCount(
        widget.answer,
        width: constraints.maxWidth - 42,
        style: style,
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
      );
      final duration = OrientirMotion.duration(context, OrientirMotion.spatial);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TweenAnimationBuilder<double>(
            key: const ValueKey('camera-motion'),
            duration: duration,
            curve: OrientirMotion.curve,
            tween: Tween<double>(
              begin: expanded ? 0 : 1,
              end: expanded ? 0 : 1,
            ),
            child: ExcludeSemantics(
              excluding: expanded,
              child: _CameraCard(
                preview: widget.preview,
                caption: !_cameraRequested && widget.answer.isNotEmpty
                    ? widget.answer
                    : widget.summary,
                busy: widget.busy,
                announceAnswer: widget.announceAnswer,
              ),
            ),
            builder: (context, value, child) => ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: value,
                child: Opacity(opacity: value.clamp(0, 1), child: child),
              ),
            ),
          ),
          if (_cameraRequested && previewLines > 5)
            TextButton(
              onPressed: () => setState(() => _cameraRequested = false),
              child: const Text('Вернуть ответ'),
            ),
          OrientirMotion.resize(
            duration,
            child: widget.busy || expanded
                ? Padding(
                    padding: EdgeInsets.only(top: expanded ? 0 : 16),
                    child: _ProcessingCard(busy: widget.busy),
                  )
                : const SizedBox.shrink(),
          ),
          OrientirMotion.resize(
            duration,
            child: expanded
                ? Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: _AnswerCard(
                      text: widget.answer,
                      lines: lines,
                      announce: widget.announceAnswer,
                      onShowCamera: () =>
                          setState(() => _cameraRequested = true),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      );
    },
  );
}

class _CameraCard extends StatelessWidget {
  const _CameraCard({
    required this.preview,
    required this.caption,
    required this.busy,
    required this.announceAnswer,
  });
  final Widget preview;
  final String caption;
  final bool busy;
  final bool announceAnswer;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('camera-card'),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: OrientirColors.camera,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 2, 4, 9),
          child: Text(
            'Камера',
            style: TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: AspectRatio(
            aspectRatio: 1.12,
            child: ExcludeSemantics(child: RepaintBoundary(child: preview)),
          ),
        ),
        const SizedBox(height: 12),
        OrientirMotion.resize(
          OrientirMotion.duration(context, OrientirMotion.medium),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: OrientirColors.deep,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const OrientirMark(size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    liveRegion: announceAnswer && !busy,
                    child: Text(
                      caption.isEmpty
                          ? 'Камера готова. Можно задать вопрос.'
                          : caption,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _ProcessingCard extends StatelessWidget {
  const _ProcessingCard({required this.busy});
  final bool busy;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('processing-card'),
    constraints: const BoxConstraints(minHeight: 112),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: OrientirColors.deep,
      borderRadius: BorderRadius.circular(28),
    ),
    child: Row(
      children: [
        SizedBox.square(
          dimension: 56,
          child: AnimatedSwitcher(
            duration: OrientirMotion.duration(context, OrientirMotion.medium),
            child: busy
                ? const _ExpressiveLoader(size: 52)
                : const OrientirMark(key: ValueKey('answer-ready'), size: 48),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSwitcher(
                duration: OrientirMotion.duration(
                  context,
                  OrientirMotion.quick,
                ),
                child: Text(
                  busy ? 'Формирую ответ…' : 'Описание готово',
                  key: ValueKey(busy),
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(color: Colors.white),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                busy ? 'Рассматриваю снимок.' : 'Вот что видно на снимке.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: OrientirColors.mint),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ExpressiveLoader extends StatelessWidget {
  const _ExpressiveLoader({
    this.size = 48,
    this.label = 'Формирую ответ. Подождите.',
  });
  final double size;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          OrientirMark(size: size * 0.8),
          if (!MediaQuery.disableAnimationsOf(context))
            const Positioned.fill(
              child: ExcludeSemantics(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: OrientirColors.cyan,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _AnswerCard extends StatelessWidget {
  const _AnswerCard({
    required this.text,
    required this.lines,
    required this.announce,
    required this.onShowCamera,
  });
  final String text;
  final int lines;
  final bool announce;
  final VoidCallback onShowCamera;

  String get _lineLabel {
    final last = lines % 10;
    final teen = lines % 100;
    final word = last == 1 && teen != 11
        ? 'строка'
        : last >= 2 && last <= 4 && (teen < 12 || teen > 14)
        ? 'строки'
        : 'строк';
    return '$lines $word'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('answer-card'),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: OrientirColors.outline),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            const Text(
              'ОПИСАНИЕ СЦЕНЫ',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: OrientirColors.muted,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: const ShapeDecoration(
                color: OrientirColors.mint,
                shape: StadiumBorder(),
              ),
              child: Text(
                _lineLabel,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: OrientirColors.deep,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Semantics(
          liveRegion: announce,
          child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onShowCamera,
            icon: const Icon(Icons.videocam_outlined, size: 20),
            label: const Text('Вернуть камеру'),
          ),
        ),
      ],
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.semanticLabel});
  final IconData icon;
  final String text;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: OrientirColors.mint,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: OrientirColors.deep),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              semanticsLabel: semanticLabel,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: OrientirColors.deep),
            ),
          ),
        ],
      ),
    ),
  );
}

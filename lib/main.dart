import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'camera_frame.dart';
import 'lan.dart';
import 'ui/inspect_view.dart';
import 'ui/orientir_theme.dart';

void main() => runApp(const Orientir());

class Orientir extends StatelessWidget {
  const Orientir({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Ориентир',
    debugShowCheckedModeBanner: false,
    theme: orientirTheme(),
    home: const InspectScreen(),
  );
}

class InspectScreen extends StatefulWidget {
  const InspectScreen({super.key});

  @override
  State<InspectScreen> createState() => _InspectScreenState();
}

class _InspectScreenState extends State<InspectScreen>
    with WidgetsBindingObserver {
  final _address = TextEditingController(text: publicRelay);
  static const _wakeChannel = MethodChannel('orientir/wake');
  String _wakeState = 'off';
  bool _wakeOptInBusy = false;
  bool _largeText = true;
  String? _pairedRelayCode;
  final _code = TextEditingController();
  final _tts = FlutterTts();
  final _recorder = AudioRecorder();
  final _clock = Stopwatch()..start();

  LanClient? _server;
  CameraController? _camera;
  CameraImage? _latest;
  Timer? _frameTimer;
  Timer? _micTimer;
  StreamSubscription<Uint8List>? _micStream;
  Completer<void>? _micDone;
  BytesBuilder? _audio;
  int _generation = 0;
  int _capturedAt = 0;
  int _lastSentAt = -1;
  int _lastSpokenAt = -10000;
  String _lastObject = '';
  int _objectCount = 0;

  bool _starting = false;
  bool _stopping = false;
  bool _sending = false;
  bool _micBusy = false;
  bool _asking = false;
  bool _speechReady = false;
  bool _ttsReady = false;
  bool _ttsFailed = false;
  String _status = 'Сессия остановлена.';
  String _result = '';
  String _sceneSummary = '';
  String _transcript = '';
  String _lastPhrase = '';

  bool _current(int generation) => mounted && _generation == generation;
  bool get _recording => _audio != null;
  int get _now => _clock.elapsedMilliseconds;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform == TargetPlatform.android) {
      _wakeChannel.setMethodCallHandler(_onWakeEvent);
      unawaited(
        _wakeCommand('ready').then((state) {
          if (mounted && state is String) setState(() => _wakeState = state);
        }),
      );
    }
    unawaited(_restoreAddress());
    unawaited(_initTts());
  }

  Future<void> _restoreAddress() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted) return;
      if (_address.text == publicRelay && _code.text.isEmpty) {
        _pairedRelayCode = preferences.getString('relay_code');
        _code.text = _pairedRelayCode ?? '';
      }
      setState(() => _largeText = preferences.getBool('large_text') ?? true);
    } catch (_) {
      // Address entry remains available without storage.
    }
  }

  Future<Object?> _wakeCommand(String name, [bool? value]) async {
    try {
      return await _wakeChannel.invokeMethod<Object?>(name, value);
    } on PlatformException catch (error) {
      if (name == 'enable') {
        _report(error.message ?? 'Не удалось включить голосовую активацию.');
      }
    } on MissingPluginException {
      // Android provides this optional feature.
    }
    return null;
  }

  Future<void> _onWakeEvent(MethodCall event) async {
    if (!mounted) return;
    if (event.method == 'state' && event.arguments is String) {
      setState(() => _wakeState = event.arguments as String);
    } else if (event.method == 'wake') {
      unawaited(HapticFeedback.mediumImpact());
      if (_camera != null && _speechReady) {
        await _startRecording();
      } else if (!_starting && !_stopping && _camera == null) {
        _report('Ключевая фраза распознана.', speak: true);
        await _restoreAddress();
        if (mounted &&
            _pairedRelayCode != null &&
            _address.text.trim() == publicRelay &&
            _code.text.trim() == _pairedRelayCode) {
          await _start(voice: true);
        }
      }
    }
  }

  Future<void> _toggleWake() async {
    if (_wakeOptInBusy || _recording || _micBusy) return;
    setState(() => _wakeOptInBusy = true);
    await _wakeCommand(_wakeState == 'off' ? 'enable' : 'disable');
    if (mounted) setState(() => _wakeOptInBusy = false);
  }

  Future<void> _toggleLargeText() async {
    setState(() => _largeText = !_largeText);
    final saved = await SharedPreferences.getInstance();
    await saved.setBool('large_text', _largeText);
  }

  Future<void> _initTts() async {
    var ready = false;
    try {
      final voices = await _tts.getVoices;
      if (voices is List) {
        for (final voice in voices.whereType<Map<dynamic, dynamic>>()) {
          final locale = voice['locale'];
          final name = voice['name'];
          if (locale is String &&
              locale.toLowerCase().startsWith('ru') &&
              name is String &&
              voice['network_required'] == '0' &&
              !voice['features'].toString().contains('notInstalled')) {
            await _tts.setLanguage(locale);
            ready = await _tts.setVoice({'name': name, 'locale': locale}) == 1;
            if (ready) break;
          }
        }
      }
    } catch (_) {
      // Text and screen-reader status remain available.
    }
    if (!mounted) return;
    _tts.setErrorHandler((_) => _markTtsUnavailable());
    setState(() {
      _ttsReady = ready;
      _ttsFailed = !ready;
    });
  }

  void _markTtsUnavailable() {
    if (!mounted) return;
    setState(() {
      _ttsReady = false;
      _ttsFailed = true;
    });
  }

  Future<void> _speak(String text) async {
    if (!_ttsReady || _recording || _micBusy) return;
    _lastPhrase = text;
    try {
      if (await _tts.speak(text) == 1) return;
    } catch (_) {
      // The status remains visible if the system engine fails.
    }
    _markTtsUnavailable();
  }

  void _report(String text, {bool speak = false}) {
    if (!mounted || text == _status) return;
    setState(() => _status = text);
    if (speak) unawaited(_speak(text));
  }

  Future<void> _start({bool voice = false}) async {
    if (!mounted || _starting || _stopping || _camera != null) return;
    final address = serverAddress(_address.text);
    if (address == null) {
      _report('Введите адрес HTTPS или локальный IPv4 компьютера.');
      return;
    }
    final code = _code.text.trim();
    final online = address.scheme == 'https';
    if (!(online ? RegExp(r'^[A-Za-z0-9_-]{24,128}$') : RegExp(r'^\d{8}$'))
        .hasMatch(code)) {
      _report(
        online
            ? 'Введите ключ доступа к интернет-серверу.'
            : 'Введите восемь цифр из окна компьютера.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    final generation = ++_generation;
    LanClient? server;
    CameraController? camera;
    setState(() {
      _starting = true;
      _status = 'Проверяю соединение…';
      _result = '';
      _sceneSummary = '';
      _transcript = '';
      _lastPhrase = '';
      _lastObject = '';
      _objectCount = 0;
      _lastSentAt = -1;
      _lastSpokenAt = -10000;
    });
    try {
      final certificate =
          address.host == Uri.parse(publicRelay).host &&
              address.port == Uri.parse(publicRelay).port
          ? await rootBundle.load('infra/relay-cert.pem')
          : null;
      if (!_current(generation)) return;
      server = LanClient(
        address,
        code,
        trustedCertificate: certificate == null
            ? null
            : Uint8List.sublistView(certificate),
      );
      _server = server;
      final health = await server.health();
      if (!_current(generation)) return;
      _speechReady = health['speech'] == true;
      _report('Включение камеры…');
      final cameras = await availableCameras();
      if (!_current(generation)) return;
      final rear = cameras.where(
        (item) => item.lensDirection == CameraLensDirection.back,
      );
      if (rear.isEmpty) throw const LanError('Задняя камера недоступна.');
      final description = rear.first;
      camera = CameraController(
        description,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await camera.initialize();
      if (!_current(generation)) return;
      await camera.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!_current(generation)) return;
      await camera.startImageStream((frame) {
        if (!_current(generation)) return;
        _latest = frame;
        _capturedAt = _now;
      });
      if (!_current(generation)) return;
      setState(() {
        _camera = camera;
        _status = 'Ожидание кадра…';
      });
      camera = null; // Ownership transferred to the active session.
      _capturedAt = _now;
      _frameTimer = Timer.periodic(
        Duration(milliseconds: online ? 850 : 500),
        (_) => unawaited(_sendFrame(generation, description.sensorOrientation)),
      );
      try {
        final preferences = await SharedPreferences.getInstance();
        await preferences.setString('lan_address', address.toString());
        if (address == Uri.parse(publicRelay)) {
          _pairedRelayCode = code;
          await preferences.setString('relay_code', code);
        }
      } catch (_) {
        // Persistence is optional.
      }
      if (voice && _current(generation) && _speechReady) {
        await _startRecording();
      }
    } catch (error) {
      if (_current(generation)) {
        _server = null;
        server?.close();
        _report(
          error is LanError
              ? error.message
              : 'Не удалось включить камеру. Проверьте разрешение.',
          speak: voice,
        );
      }
    } finally {
      try {
        await camera?.dispose();
      } finally {
        if (mounted) setState(() => _starting = false);
      }
    }
  }

  Future<void> _sendFrame(int generation, int rotation) async {
    final server = _server;
    if (!_current(generation) || server == null || _sending) return;
    final captureTime = _capturedAt;
    if (_now - captureTime > 2000) {
      _lastObject = '';
      _objectCount = 0;
      _report('Камера не присылает свежие кадры.', speak: true);
      return;
    }
    final frame = _latest;
    if (frame == null || captureTime == _lastSentAt) return;
    _lastSentAt = captureTime;
    _sending = true;
    try {
      final jpeg = await compute(
        encodeCameraJpeg,
        FrameData.fromCamera(frame, rotation),
      );
      if (!_current(generation) || _now - captureTime > 2000) return;
      final response = await server.detect(jpeg);
      if (!_current(generation)) return;
      if (_now - captureTime > 2500) {
        _lastObject = '';
        _objectCount = 0;
        _report('Ответ детектора устарел.', speak: true);
        return;
      }
      _report('Осмотр включён. Сервер на связи.');
      final objects = response['detections'] as List<dynamic>;
      final first = objects.isEmpty
          ? null
          : objects.first as Map<String, dynamic>;
      final phrase = first == null
          ? ''
          : 'В кадре ${first['position']} — ${first['label']}.';
      if (_sceneSummary != phrase) setState(() => _sceneSummary = phrase);
      _objectCount = phrase == _lastObject ? _objectCount + 1 : 1;
      _lastObject = phrase;
      if (phrase.isNotEmpty &&
          _objectCount >= 2 &&
          !_recording &&
          !_micBusy &&
          !_asking &&
          _result.isEmpty &&
          _now - _lastSpokenAt >= (_lastPhrase == phrase ? 10000 : 4000)) {
        _lastSpokenAt = _now;
        unawaited(HapticFeedback.selectionClick());
        unawaited(_speak(phrase));
      }
    } catch (error) {
      if (_current(generation)) {
        _lastObject = '';
        _objectCount = 0;
        _report(
          error is LanError
              ? error.message
              : 'Не удалось обработать кадр камеры.',
          speak: true,
        );
      }
    } finally {
      if (_current(generation)) _sending = false;
    }
  }

  Future<void> _ask(Uint8List pcm, {bool readText = false}) async {
    final server = _server;
    final camera = _camera;
    if (server == null || camera == null || _asking) return;
    final frame = _latest;
    final captureTime = _capturedAt;
    if (frame == null || _now - captureTime > 2000) {
      const text = 'Сейчас нет свежего кадра. Подождите.';
      setState(() {
        _result = text;
        _transcript = '';
      });
      unawaited(_speak(text));
      return;
    }
    final generation = _generation;
    setState(() {
      _asking = true;
      _transcript = '';
    });
    try {
      final jpeg = await compute(
        encodeCameraJpeg,
        FrameData.fromCamera(
          frame,
          camera.description.sensorOrientation,
          maxEdge: readText ? 960 : 480,
        ),
      );
      if (!_current(generation)) return;
      final response = await server.ask(jpeg, pcm, readText: readText);
      if (!_current(generation)) return;
      final text = response['text'] as String;
      setState(() {
        _result = text;
        _transcript = response['transcript'] as String;
      });
      _lastSpokenAt = _now;
      unawaited(
        _speak(
          response['source'] == 'vlm'
              ? 'На снимке в момент запроса. $text'
              : text,
        ),
      );
    } catch (error) {
      if (!_current(generation)) return;
      final text = error is LanError
          ? error.message
          : 'Не удалось получить описание.';
      setState(() => _result = text);
      unawaited(_speak(text));
    } finally {
      if (_current(generation)) setState(() => _asking = false);
    }
  }

  Future<void> _startRecording() async {
    if (_micBusy || _recording || _asking || _server == null) return;
    final generation = _generation;
    setState(() => _micBusy = true);
    try {
      if (!await _recorder.hasPermission()) {
        if (_current(generation)) _report('Разрешите доступ к микрофону.');
        return;
      }
      if (!_current(generation)) return;
      if (_ttsReady) await _tts.stop();
      await _wakeCommand('pause', true);
      if (!_current(generation)) return;
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );
      if (!_current(generation)) {
        await _recorder.cancel();
        return;
      }
      final buffer = BytesBuilder();
      final done = Completer<void>();
      setState(() => _audio = buffer);
      _micDone = done;
      _micStream = stream.listen(
        (chunk) {
          if (!_current(generation) ||
              _audio != buffer ||
              chunk.isEmpty ||
              buffer.length + chunk.length > 256000) {
            return;
          }
          final firstChunk = buffer.length == 0;
          buffer.add(chunk);
          if (firstChunk && !_micBusy) {
            setState(() {});
            unawaited(HapticFeedback.selectionClick());
          }
        },
        onError: (Object _) {
          if (!done.isCompleted) done.complete();
          if (_current(generation) && !_micBusy) {
            unawaited(_finishRecording(send: false));
            _report('Запись микрофона прервана.');
          }
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );
      _micTimer = Timer(const Duration(seconds: 7), _finishRecording);
    } catch (_) {
      if (_current(generation)) _report('Не удалось включить микрофон.');
    } finally {
      if (!_recording) unawaited(_wakeCommand('pause', false));
      if (mounted) setState(() => _micBusy = false);
    }
  }

  Future<void> _finishRecording({bool send = true}) async {
    final audio = _audio;
    if (audio == null || _micBusy) return;
    final generation = _generation;
    _micTimer?.cancel();
    setState(() => _micBusy = true);
    var recorded = false;
    try {
      if (send) {
        await _recorder.stop();
        await _micDone?.future.timeout(
          const Duration(milliseconds: 400),
          onTimeout: () {},
        );
        recorded = true;
      } else {
        await _recorder.cancel();
      }
    } catch (_) {
      if (_current(generation)) _report('Не удалось завершить запись.');
    } finally {
      await _micStream?.cancel();
      _micStream = null;
      _micDone = null;
      _audio = null;
      _micBusy = false;
      unawaited(_wakeCommand('pause', false));
      if (mounted) setState(() {});
    }
    if (!_current(generation) || !recorded) return;
    if (audio.length < 4800) {
      _report('Запись слишком короткая. Попробуйте ещё раз.', speak: true);
      return;
    }
    await _ask(audio.takeBytes());
  }

  Future<void> _stop() async {
    if (_stopping || (_server == null && !_starting)) return;
    ++_generation;
    _frameTimer?.cancel();
    _micTimer?.cancel();
    final server = _server;
    final camera = _camera;
    setState(() {
      _stopping = true;
      _server = null;
      _camera = null;
      _latest = null;
      _sending = false;
      _asking = false;
      _status = 'Сессия остановлена.';
      _result = '';
      _sceneSummary = '';
      _transcript = '';
      _lastPhrase = '';
    });
    server?.close();
    try {
      await Future.wait([
        if (_recording && !_micBusy) _finishRecording(send: false),
        if (camera != null) camera.dispose(),
        if (_ttsReady) _tts.stop(),
      ]);
    } catch (_) {
      // Disconnect is already in effect.
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android's permission dialog briefly makes the Activity inactive.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _wakeChannel.setMethodCallHandler(null);
    unawaited(_wakeCommand('pause', false));
    ++_generation;
    _frameTimer?.cancel();
    _micTimer?.cancel();
    _server?.close();
    unawaited(_micStream?.cancel());
    unawaited(_recorder.dispose());
    unawaited(_camera?.dispose());
    if (_ttsReady) unawaited(_tts.stop());
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    final previewSize = camera?.value.previewSize;
    final preview = camera != null && previewSize != null
        ? ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: previewSize.height,
                height: previewSize.width,
                child: CameraPreview(camera),
              ),
            ),
          )
        : null;
    return MediaQuery.withClampedTextScaling(
      minScaleFactor: _largeText ? 1.12 : 1,
      child: InspectView(
        address: _address,
        code: _code,
        status: _status,
        preview: preview,
        answer: _result,
        summary: _sceneSummary,
        transcript: _transcript,
        connecting: _starting || _stopping,
        stopping: _stopping,
        asking: _asking,
        recording: _recording,
        micBusy: _micBusy,
        voiceAvailable: _speechReady,
        ttsFailed: _ttsFailed,
        onConnect: () => _start(),
        onRead: () => _ask(Uint8List(0), readText: true),
        onToggleWake: _wakeOptInBusy ? null : _toggleWake,
        wakeState: _wakeState,
        largeText: _largeText,
        onToggleLargeText: _toggleLargeText,
        onStop: _stop,
        onDescribe: () => _ask(Uint8List(0)),
        onRecord: _recording ? _finishRecording : _startRecording,
        onRepeat: _ttsReady && _lastPhrase.isNotEmpty
            ? () => _speak(_lastPhrase)
            : null,
      ),
    );
  }
}

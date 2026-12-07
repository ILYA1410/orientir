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
  const InspectScreen({super.key, this.createClient = LanClient.new});

  final LanClient Function(Uri, String) createClient;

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
  bool _developerMode = false;
  bool _editDeveloperMode = false;
  Uri? _savedRelay = serverAddress(publicRelay);
  String? _savedCode;
  Timer? _reconnectTimer;
  int _cameraGeneration = 0;
  bool _cameraOpening = false;
  bool _cameraWanted = true;
  bool _visible = true;
  bool _configuring = false;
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
  bool _checkingHealth = false;
  bool _stopping = false;
  bool _sending = false;
  bool _micBusy = false;
  bool _asking = false;
  bool _speechReady = false;
  bool _ttsReady = false;
  bool _ttsFailed = false;
  String _status = 'Ожидание кадра…';
  String _connectionStatus = 'Проверяю доступность…';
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openCamera());
    });
    unawaited(
      _restoreAddress().then((_) async {
        if (!mounted) return;
        _scheduleReconnect();
        await _maybeConnect();
      }),
    );
    unawaited(_initTts());
  }

  Future<void> _restoreAddress() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted) return;
      if (!_configuring &&
          preferences.getBool('relay_developer_mode') == true) {
        final restored = serverAddress(
          preferences.getString('relay_origin') ?? '',
        );
        _developerMode = restored != null;
        _savedRelay = restored ?? serverAddress(publicRelay);
        _savedCode = _developerMode
            ? preferences.getString('relay_code')
            : null;
        _address.text = _savedRelay?.toString() ?? '';
        _code.text = _savedCode ?? '';
      }
      setState(() => _largeText = preferences.getBool('large_text') ?? true);
    } catch (_) {
      // The standard relay is available without storage.
    }
  }

  void _scheduleReconnect() {
    _reconnectTimer ??= Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_maybeConnect()),
    );
  }

  Future<void> _maybeConnect() async {
    if (!mounted ||
        !_visible ||
        !_cameraWanted ||
        _configuring ||
        _starting ||
        _stopping ||
        _savedRelay == null ||
        _savedRelay != serverAddress(_address.text) ||
        (_savedCode ?? '') != _code.text.trim()) {
      return;
    }
    if (_server == null) {
      await _start();
    } else {
      await _checkAvailability();
    }
  }

  String _availabilityError(
    Object error, {
    required bool hasCode,
    required bool developerMode,
  }) {
    if (error is LanError) {
      if (error.statusCode == 503) return 'Нет доступных станций';
      if (error.statusCode == 401 && developerMode) {
        return hasCode ? 'Ключ доступа отклонён' : 'Нужен ключ доступа';
      }
    }
    return 'Нет связи с сервисом';
  }

  Future<void> _checkAvailability() async {
    final candidate = _server;
    if (candidate == null ||
        _checkingHealth ||
        _asking ||
        _recording ||
        _micBusy) {
      return;
    }
    _checkingHealth = true;
    final generation = _generation;
    try {
      final health = await candidate.health();
      if (!_current(generation)) return;
      if (health['ok'] != true) {
        throw const LanError('Нет доступных станций', statusCode: 503);
      }
      final speech = health['speech'] == true;
      if (speech != _speechReady) setState(() => _speechReady = speech);
    } catch (error) {
      if (!_current(generation)) return;
      ++_generation;
      _frameTimer?.cancel();
      candidate.close();
      setState(() {
        _server = null;
        _speechReady = false;
        _sending = false;
        _connectionStatus = _availabilityError(
          error,
          hasCode: _code.text.trim().isNotEmpty,
          developerMode: _developerMode,
        );
        _status = 'Ожидание кадра…';
        _result = _sceneSummary = _transcript = _lastPhrase = '';
      });
    } finally {
      _checkingHealth = false;
    }
  }

  Future<void> _openCamera() async {
    if (!mounted ||
        !_visible ||
        !_cameraWanted ||
        _cameraOpening ||
        _camera != null ||
        _stopping) {
      return;
    }
    final generation = _cameraGeneration;
    bool active() => mounted && _visible && generation == _cameraGeneration;
    CameraController? pending;
    setState(() => _cameraOpening = true);
    try {
      final cameras = await availableCameras();
      if (!active()) return;
      final rear = cameras.where(
        (camera) => camera.lensDirection == CameraLensDirection.back,
      );
      if (rear.isEmpty) throw const LanError('Задняя камера недоступна.');
      final camera = CameraController(
        rear.first,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      pending = camera;
      await camera.initialize();
      if (!active()) return;
      await camera.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!active()) return;
      await camera.startImageStream((frame) {
        if (!active() || !identical(_camera, camera)) return;
        _latest = frame;
        _capturedAt = _now;
      });
      if (!active()) return;
      setState(() {
        _camera = camera;
        if (_status == 'Сессия остановлена.' ||
            _status.startsWith('Не удалось включить камеру')) {
          _status = 'Ожидание кадра…';
        }
      });
      pending = null;
    } catch (error) {
      if (active()) {
        _report(
          error is LanError
              ? error.message
              : 'Не удалось включить камеру. Проверьте разрешение Android.',
        );
      }
    } finally {
      try {
        await pending?.dispose();
      } finally {
        if (mounted) {
          setState(() => _cameraOpening = false);
          if (generation != _cameraGeneration && _visible) {
            unawaited(_openCamera());
          }
        }
      }
    }
  }

  void _configure() {
    if (_starting || _stopping || _asking || _micBusy || _recording) return;
    ++_generation;
    _frameTimer?.cancel();
    _server?.close();
    setState(() {
      _configuring = true;
      _editDeveloperMode = _developerMode;
      _server = null;
      _sending = false;
      _speechReady = false;
      _status = '';
    });
  }

  void _toggleDeveloperMode(bool enabled) {
    if (!enabled) FocusScope.of(context).unfocus();
    setState(() {
      _editDeveloperMode = enabled;
      _address.text = enabled
          ? _savedRelay?.toString() ?? publicRelay
          : publicRelay;
      _code.text = enabled ? _savedCode ?? '' : '';
      _status = '';
    });
  }

  Future<void> _applyConnection() async {
    if (_editDeveloperMode) {
      await _start();
    } else if (_developerMode) {
      _developerMode = false;
      _savedRelay = serverAddress(publicRelay);
      _savedCode = null;
      _closeSetup();
      await _saveConnection();
    }
  }

  void _closeSetup() {
    ++_generation;
    setState(() {
      _configuring = false;
      _starting = false;
      _address.text = _savedRelay?.toString() ?? publicRelay;
      _code.text = _savedCode ?? '';
      _status = 'Ожидание кадра…';
    });
    unawaited(_maybeConnect());
  }

  void _enableCamera() {
    _cameraWanted = true;
    unawaited(_openCamera());
    unawaited(_maybeConnect());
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
      } else {
        _report('Ключевая фраза распознана.', speak: true);
        _enableCamera();
        await _maybeConnect();
        if (mounted && _camera != null && _speechReady) await _startRecording();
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

  Future<void> _saveConnection({Uri? address, String code = ''}) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (address == null) {
        await preferences.setBool('relay_developer_mode', false);
        await preferences.remove('relay_origin');
        await preferences.remove('relay_code');
      } else {
        await preferences.setString('relay_origin', address.toString());
        await preferences.setString('relay_code', code);
        await preferences.setBool('relay_developer_mode', true);
      }
    } catch (_) {
      // The current connection remains usable without persistence.
    }
  }

  Future<void> _start() async {
    if (!mounted || !_visible || _starting || _stopping || _server != null) {
      return;
    }
    final address = serverAddress(_address.text);
    if (address == null) {
      _report('Введите адрес HTTPS.');
      return;
    }
    final code = _code.text.trim();
    if (code.isNotEmpty && !RegExp(r'^[A-Za-z0-9_-]{24,128}$').hasMatch(code)) {
      _report('Проверьте формат ключа доступа.');
      return;
    }
    final configuring = _configuring;
    if (configuring) FocusScope.of(context).unfocus();
    final generation = ++_generation;
    final candidate = widget.createClient(address, code);
    setState(() {
      _starting = true;
      if (configuring) _status = 'Проверяю соединение…';
    });
    try {
      final health = await candidate.health();
      if (!_current(generation)) return;
      if (health['ok'] != true) {
        throw const LanError('Нет доступных станций', statusCode: 503);
      }
      setState(() {
        _server = candidate;
        _configuring = false;
        if (configuring) _developerMode = true;
        _speechReady = health['speech'] == true;
        _connectionStatus = 'Подключено';
        _status = 'Осмотр включён. Сервер на связи.';
        _savedRelay = address;
        _savedCode = code;
        _result = '';
        _sceneSummary = '';
        _transcript = '';
        _lastPhrase = '';
        _lastObject = '';
        _objectCount = 0;
        _lastSentAt = -1;
      });
      _scheduleReconnect();
      _frameTimer?.cancel();
      _frameTimer = Timer.periodic(const Duration(milliseconds: 850), (_) {
        final camera = _camera;
        if (camera != null) {
          unawaited(
            _sendFrame(generation, camera.description.sensorOrientation),
          );
        }
      });
      if (configuring) await _saveConnection(address: address, code: code);
    } catch (error) {
      if (_current(generation)) {
        final status = _availabilityError(
          error,
          hasCode: code.isNotEmpty,
          developerMode: configuring || _developerMode,
        );
        final accepted =
            configuring && error is LanError && error.statusCode == 503;
        setState(() {
          _connectionStatus = status;
          if (accepted) {
            _configuring = false;
            _developerMode = true;
            _savedRelay = address;
            _savedCode = code;
            _status = 'Ожидание кадра…';
          }
        });
        if (accepted) {
          await _saveConnection(address: address, code: code);
        } else if (configuring) {
          _report(status);
        }
      }
    } finally {
      if (!identical(_server, candidate)) candidate.close();
      if (_current(generation)) setState(() => _starting = false);
    }
  }

  Future<void> _sendFrame(int generation, int rotation) async {
    final server = _server;
    if (!_current(generation) ||
        server == null ||
        _sending ||
        _asking ||
        _recording ||
        _micBusy ||
        _latest == null) {
      return;
    }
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

  Future<void> _stop({bool manual = false}) async {
    if (manual) _cameraWanted = false;
    ++_cameraGeneration;
    if (_stopping) return;
    ++_generation;
    _frameTimer?.cancel();
    _micTimer?.cancel();
    final server = _server;
    final camera = _camera;
    setState(() {
      _stopping = true;
      _starting = false;
      _speechReady = false;
      _server = null;
      _camera = null;
      _latest = null;
      _sending = false;
      _asking = false;
      _status = 'Сессия остановлена.';
      _connectionStatus = manual
          ? 'Осмотр остановлен'
          : 'Проверяю доступность…';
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
      if (mounted) {
        setState(() => _stopping = false);
        if (!manual && _visible && _cameraWanted) _enableCamera();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android's permission dialog briefly makes the Activity inactive.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _visible = false;
      unawaited(_stop());
    } else if (state == AppLifecycleState.resumed) {
      _visible = true;
      if (_cameraWanted) _enableCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _wakeChannel.setMethodCallHandler(null);
    unawaited(_wakeCommand('pause', false));
    ++_generation;
    ++_cameraGeneration;
    _reconnectTimer?.cancel();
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
      minScaleFactor: _largeText ? 1.16 : 1,
      child: InspectView(
        address: _address,
        code: _code,
        status: _status,
        connectionStatus: _connectionStatus,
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
        onConnect: _applyConnection,
        onConfigure: _configure,
        onCancelSetup: _closeSetup,
        developerMode: _editDeveloperMode,
        onToggleDeveloperMode: _toggleDeveloperMode,
        canResetConnection: _developerMode,
        onOpenCamera: _enableCamera,
        configuring: _configuring,
        cameraOpening: _cameraOpening,
        serverReady: _server != null,
        onRead: () => _ask(Uint8List(0), readText: true),
        onToggleWake: _wakeOptInBusy ? null : _toggleWake,
        wakeState: _wakeState,
        largeText: _largeText,
        onToggleLargeText: _toggleLargeText,
        onStop: () => _stop(manual: true),
        onDescribe: () => _ask(Uint8List(0)),
        onRecord: _recording ? _finishRecording : _startRecording,
        onRepeat: _ttsReady && _lastPhrase.isNotEmpty
            ? () => _speak(_lastPhrase)
            : null,
      ),
    );
  }
}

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
import 'question_audio.dart';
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
  static const _liveExperiment = bool.fromEnvironment(
    'ORIENTIR_EXPERIMENTAL_LIVE',
  );
  bool _liveActive = false;
  bool _liveCapturing = false;
  Future<void>? _closingPreview;
  String _wakeState = 'off';
  bool _wakeOptInBusy = false;
  bool _speaking = false;
  int _speechEpoch = 0;
  Future<void>? _speechStopping;
  bool _warmingLiveCamera = false;
  bool? _connectionReady;
  int _audioLimit = legacyAudioLimit;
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
  QuestionAudio? _question;
  final _pendingPcm = BytesBuilder(copy: false);
  bool _classifying = false;
  bool _firstPcm = false;
  bool _voiceTriggered = false;
  bool _voiceCancelled = false;
  int _cueBytes = 0;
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
  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  int get _now => _clock.elapsedMilliseconds;
  bool get _sessionVisible => _visible || _liveActive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform == TargetPlatform.android) {
      _wakeChannel.setMethodCallHandler(_onWakeEvent);
      unawaited(
        _wakeCommand('ready').then((state) {
          if (mounted && state is String) _setWakeState(state);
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
        !_sessionVisible ||
        !_cameraWanted ||
        _configuring ||
        _starting ||
        _speaking ||
        _asking ||
        _recording ||
        _micBusy ||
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
      _audioLimit = advertisedAudioLimit(health);
      if (speech != _speechReady) setState(() => _speechReady = speech);
    } catch (error) {
      if (!_current(generation) ||
          _asking ||
          _recording ||
          _micBusy ||
          _speaking) {
        return;
      }
      ++_generation;
      _frameTimer?.cancel();
      candidate.close();
      _connectionFeedback(false);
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
        _closingPreview != null ||
        _liveCapturing ||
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
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.iOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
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
          error is LanError ? error.message : 'Не удалось включить камеру. Проверьте разрешение на доступ к камере.',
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

  Future<Object?> _wakeCommand(String name, [Object? value]) async {
    if (!_android) return null;
    try {
      return await _wakeChannel.invokeMethod<Object?>(name, value);
    } on PlatformException catch (error) {
      if (name == 'enable' || name == 'enableLive') {
        _report(
          error.message ?? 'Не удалось включить голосовую активацию.',
          speak: true,
        );
      }
    } on MissingPluginException {
      // Android provides this optional feature.
    }
    return null;
  }

  Future<void> _onWakeEvent(MethodCall event) async {
    if (!mounted) return;
    if (event.method == 'liveState' &&
        _liveExperiment &&
        event.arguments is bool) {
      final live = event.arguments as bool;
      if (_liveActive == live) return;
      setState(() => _liveActive = live);
      if (!live && !_visible) await _stop();
    } else if (event.method == 'state' && event.arguments is String) {
      _setWakeState(event.arguments as String);
    } else if (event.method == 'error' && event.arguments is String) {
      _report(event.arguments as String, speak: true);
    } else if (event.method == 'wake') {
      await _startRecording(voice: true);
    } else if (event.method == 'interruptSpeech') {
      await _interruptSpeech();
    }
  }

  void _setWakeState(String state) {
    final previous = _wakeState;
    if (previous == state) return;
    setState(() => _wakeState = state);
    unawaited(_syncWake());
    if (state == 'listening') unawaited(_wakeCommand('feedback', 'ready'));
    if (state == 'off' && _voiceTriggered) {
      _voiceCancelled = true;
      if (_recording && !_micBusy) {
        unawaited(
          _finishRecording(
            send: false,
            message: 'Голосовая активация остановлена.',
          ),
        );
      }
    }
  }

  Future<void> _syncWake() async {
    await _wakeCommand('pause', _speaking || _recording || _micBusy || _asking);
  }

  void _connectionFeedback(bool ready) {
    if (_connectionReady == ready) return;
    _connectionReady = ready;
    unawaited(_wakeCommand('feedback', ready ? 'loaded' : 'failconnect'));
  }

  Future<void> _toggleWake() async {
    if (_wakeOptInBusy || _recording || _micBusy) return;
    setState(() => _wakeOptInBusy = true);
    await _wakeCommand(_wakeState == 'off' ? 'enable' : 'disable');
    if (mounted) setState(() => _wakeOptInBusy = false);
  }

  Future<void> _toggleLive() async {
    if (!_liveExperiment ||
        !_android ||
        !_visible ||
        _configuring ||
        _wakeOptInBusy ||
        _recording ||
        _asking ||
        _micBusy) {
      return;
    }
    if (!_liveActive) {
      final unavailable = _questionUnavailable(requireSpeech: true);
      if (unavailable != null) {
        _report(unavailable, speak: true, repeat: true);
        return;
      }
    }
    setState(() => _wakeOptInBusy = true);
    await _wakeCommand(_liveActive ? 'disable' : 'enableLive');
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
      if (_android && ready) {
        await _tts.setVolume(0.35);
        await _tts.awaitSpeakCompletion(true);
      }
    } catch (_) {
      ready = false;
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
    if (!_ttsReady || _recording || _micBusy || _speaking) return;
    _lastPhrase = text;
    final epoch = ++_speechEpoch;
    setState(() => _speaking = true);
    final generation = _generation;
    try {
      await _syncWake();
      if (!_current(generation) || epoch != _speechEpoch) return;
      unawaited(_wakeCommand('speaking', true));
      await _wakeCommand('feedbackIdle');
      if (!_current(generation) || epoch != _speechEpoch) return;
      if (await _tts.speak(text) == 1) return;
    } catch (_) {
      // The status remains visible if the system engine fails.
    } finally {
      if (epoch == _speechEpoch) _speechFinished();
    }
    if (_current(generation) && epoch == _speechEpoch) _markTtsUnavailable();
  }

  void _speechFinished() {
    _speaking = false;
    if (mounted) setState(() {});
    unawaited(_wakeCommand('speaking', false));
    unawaited(_syncWake());
  }

  Future<void> _interruptSpeech() async {
    if (!_speaking) return;
    final pending = _speechStopping;
    if (pending != null) return pending;
    ++_speechEpoch;
    final stop = Future.wait<void>([
      _tts.stop().then<void>((_) {}),
      _wakeCommand('feedbackInterrupt').then<void>((_) {}),
    ]).then<void>((_) {}, onError: (Object _) {});
    _speechStopping = stop;
    try {
      await stop;
    } finally {
      _speechStopping = null;
      _speechFinished();
    }
  }

  void _report(String text, {bool speak = false, bool repeat = false}) {
    if (!mounted) return;
    if (text == _status && !repeat) return;
    if (text != _status) setState(() => _status = text);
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
    if (!mounted ||
        !_sessionVisible ||
        _starting ||
        _stopping ||
        _server != null) {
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
      _audioLimit = advertisedAudioLimit(health);
      _connectionFeedback(true);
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
        _connectionFeedback(false);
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
      if (!_current(generation) || _recording || _micBusy || _asking) return;
      if (_now - captureTime > 2500) {
        _lastObject = '';
        _objectCount = 0;
        _report('Ответ детектора устарел.', speak: true);
        return;
      }
      if (_status == 'Ожидание кадра…' ||
          _status == 'Камера не присылает свежие кадры.' ||
          _status == 'Ответ детектора устарел.') {
        _report('Осмотр включён. Сервер на связи.');
      }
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
    final locked = _liveActive && !_visible;
    if (_asking || _recording || _micBusy) return;
    if (server == null || (camera == null && !locked)) {
      _report(_questionUnavailable() ?? 'Камера недоступна.', speak: true);
      return;
    }
    final frame = _latest;
    final captureTime = _capturedAt;
    if (!locked && (frame == null || _now - captureTime > 2000)) {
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
      if (_speaking) await _interruptSpeech();
      await _syncWake();
      if (!_current(generation)) return;
      final cameraStarted = _now;
      final jpeg = locked
          ? await _livePhoto(generation)
          : await compute(
              encodeCameraJpeg,
              FrameData.fromCamera(
                frame!,
                camera!.description.sensorOrientation,
                maxEdge: readText ? 960 : 480,
              ),
            );
      if (!_current(generation)) return;
      final requestStarted = _now;
      final response = await server.ask(jpeg, pcm, readText: readText);
      if (!_current(generation)) return;
      if (locked) {
        debugPrint(
          'Orientir Live: camera ${requestStarted - cameraStarted} ms, '
          '/ask ${_now - requestStarted} ms',
        );
      }
      final text = response['text'] as String;
      final transcript = response['transcript'] as String;
      setState(() {
        _result = text;
        _transcript = transcript;
        _status = 'Осмотр включён. Сервер на связи.';
      });
      unawaited(_wakeCommand('feedback', 'success'));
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
      setState(() {
        _result = text;
        _status = text;
      });
      unawaited(_speak(text));
    } finally {
      if (_current(generation)) setState(() => _asking = false);
      unawaited(_syncWake());
    }
  }

  Future<Uint8List> _livePhoto(int generation) async {
    _liveCapturing = true;
    try {
      await _closingPreview;
      if (!_current(generation) || !_liveActive) {
        throw const LanError('Live остановлен.');
      }
      final photo = await _wakeChannel.invokeMethod<Uint8List>('livePhoto');
      if (photo == null) throw StateError('No JPEG');
      return await compute(orientLiveJpeg, photo);
    } catch (_) {
      const fallback =
          'Камера под блокировкой недоступна. Откройте Ориентир из уведомления.';
      if (_current(generation) && _liveActive && !_visible) {
        unawaited(_wakeCommand('liveFallback', fallback));
      }
      throw const LanError(fallback);
    } finally {
      _liveCapturing = false;
      if (mounted && _visible) unawaited(_openCamera());
    }
  }

  Future<void> _closePreviewForLive() async {
    ++_cameraGeneration;
    final camera = _camera;
    setState(() {
      _camera = null;
      _latest = null;
    });
    final closing = camera?.dispose();
    _closingPreview = closing;
    try {
      await closing;
    } catch (_) {
      // The one-shot capture reports camera availability separately.
    } finally {
      if (identical(_closingPreview, closing)) _closingPreview = null;
      if (mounted && _visible) unawaited(_openCamera());
    }
  }

  String? _questionUnavailable({bool requireSpeech = false}) {
    if (_server == null) {
      return _starting
          ? 'Проверяю связь со станцией. Попробуйте ещё раз.'
          : _connectionStatus;
    }
    if (_camera == null && !(_liveActive && !_visible)) {
      return _cameraOpening
          ? 'Камера ещё включается. Попробуйте ещё раз.'
          : 'Камера недоступна. Проверьте разрешение на доступ к камере.';
    }
    if (requireSpeech && !_speechReady) {
      return 'На станции недоступно распознавание речи.';
    }
    return null;
  }

  Future<void> _startRecording({bool voice = false}) async {
    if (_micBusy ||
        _recording ||
        _asking ||
        (voice && _speaking) ||
        _stopping ||
        !_sessionVisible) {
      return;
    }
    if (voice && _wakeState == 'off') return;
    final unavailable = _questionUnavailable(requireSpeech: true);
    if (unavailable != null) {
      _report(unavailable, speak: true, repeat: voice);
      return;
    }
    final generation = _generation;
    String? failure;
    _voiceTriggered = voice;
    _voiceCancelled = false;
    bool active() => _current(generation) && !_voiceCancelled;
    setState(() => _micBusy = true);
    try {
      if (_speaking) await _interruptSpeech();
      await _syncWake();
      await _wakeCommand('feedbackIdle');
      if (!active()) return;
      if (!await _recorder.hasPermission()) {
        failure =
            'Разрешите Ориентиру доступ к микрофону в настройках Android.';
        return;
      }
      if (!active()) return;
      if (_android) await _wakeChannel.invokeMethod<void>('vadStart');
      if (!active()) return;
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          noiseSuppress: true,
        ),
      );
      if (!active()) {
        await _recorder.cancel();
        return;
      }
      final buffer = BytesBuilder();
      final done = Completer<void>();
      _question = _android ? QuestionAudio(_audioLimit) : null;
      _pendingPcm.clear();
      _firstPcm = false;
      _cueBytes = voice ? pcmBytesPerSecond * 120 ~/ 1000 : 0;
      setState(() {
        _audio = buffer;
        _status = 'Запускаю микрофон…';
      });
      _micDone = done;
      void interrupted() {
        if (!done.isCompleted) done.complete();
        if (_current(generation) && !_micBusy) {
          unawaited(
            _finishRecording(
              send: false,
              message: 'Запись микрофона прервана.',
            ),
          );
        }
      }

      _micStream = stream.listen(
        (chunk) {
          if (!_current(generation) ||
              _audio != buffer ||
              _micBusy ||
              chunk.isEmpty) {
            return;
          }
          if (!_firstPcm) {
            _firstPcm = true;
            _report('Микрофон записывает вопрос.');
            if (voice) unawaited(_wakeCommand('feedback', 'recording'));
          }
          final question = _question;
          if (question == null) {
            if (buffer.length + chunk.length <= legacyAudioLimit) {
              buffer.add(chunk);
            }
            return;
          }
          _watchMic();
          _receivePcm(chunk, question);
        },
        onError: (Object _) => interrupted(),
        onDone: interrupted,
      );
      if (_android) {
        _watchMic();
      } else {
        _micTimer = Timer(const Duration(seconds: 7), _finishRecording);
      }
    } catch (error) {
      failure = error is PlatformException
          ? error.message ?? 'Не удалось включить микрофон.'
          : 'Не удалось включить микрофон.';
    } finally {
      if (!_recording) {
        _voiceTriggered = false;
        await _wakeCommand('vadStop');
      }
      _micBusy = false;
      if (mounted) setState(() {});
      if (_current(generation) && failure != null) {
        if (_liveActive && !_visible) {
          unawaited(_wakeCommand('liveFallback', failure));
        }
        _report(failure, speak: true, repeat: voice);
      }
      unawaited(_syncWake());
    }
  }

  void _watchMic() {
    _micTimer?.cancel();
    _micTimer = Timer(const Duration(seconds: 4), () {
      const error = 'Микрофон недоступен. Откройте Ориентир из уведомления.';
      if (_liveActive && !_visible) {
        unawaited(_wakeCommand('liveFallback', error));
      }
      unawaited(
        _finishRecording(
          send: false,
          message: 'Микрофон перестал передавать звук.',
        ),
      );
    });
  }

  void _receivePcm(Uint8List chunk, QuestionAudio question) {
    final skip = _cueBytes < chunk.length ? _cueBytes : chunk.length;
    _cueBytes -= skip;
    if (skip == chunk.length) return;
    if (_pendingPcm.length + chunk.length - skip > 2 * pcmBytesPerSecond) {
      unawaited(
        _finishRecording(
          send: false,
          message: 'Не успеваю обработать звук микрофона.',
        ),
      );
      return;
    }
    _pendingPcm.add(Uint8List.sublistView(chunk, skip));
    if (!_classifying) unawaited(_classifyPcm(question));
  }

  Future<void> _classifyPcm(QuestionAudio question) async {
    _classifying = true;
    try {
      const size = QuestionAudio.frameBytes;
      while (identical(_question, question) &&
          !_micBusy &&
          _pendingPcm.length >= size) {
        final bytes = _pendingPcm.takeBytes();
        final length = bytes.length - bytes.length % size;
        _pendingPcm.add(Uint8List.sublistView(bytes, length));
        final decisions = await _wakeChannel.invokeMethod<Uint8List>(
          'vadFrames',
          Uint8List.sublistView(bytes, 0, length),
        );
        if (!identical(_question, question) || _micBusy) return;
        if (decisions == null || decisions.length != length ~/ size) {
          throw StateError('Invalid VAD response');
        }
        for (var index = 0; index < decisions.length; index++) {
          question.add(
            Uint8List.sublistView(bytes, index * size, (index + 1) * size),
            speech: decisions[index] != 0,
          );
          final end = question.end;
          if (end == null) continue;
          unawaited(
            _finishRecording(
              send: end == QuestionEnd.speech,
              message: switch (end) {
                QuestionEnd.empty =>
                  'Речь не обнаружена. Можно задать вопрос снова.',
                QuestionEnd.limit =>
                  'Вопрос слишком длинный. Задайте его короче.',
                QuestionEnd.speech => null,
              },
            ),
          );
          return;
        }
        _prepareLiveCamera(question.canPrepareCamera);
      }
    } catch (_) {
      if (identical(_question, question) && !_micBusy) {
        unawaited(
          _finishRecording(send: false, message: 'Не удалось определить речь.'),
        );
      }
    } finally {
      _classifying = false;
    }
  }

  void _prepareLiveCamera(bool requested) {
    final prepare = requested && _liveActive && !_visible;
    if (_warmingLiveCamera == prepare) return;
    _warmingLiveCamera = prepare;
    unawaited(
      _wakeCommand(prepare ? 'livePreparePhoto' : 'liveCancelPreparation'),
    );
  }

  Future<void> _finishRecording({bool send = true, String? message}) async {
    final audio = _audio;
    if (audio == null || _micBusy) return;
    final generation = _generation;
    final question = _question;
    _micTimer?.cancel();
    setState(() => _micBusy = true);
    Uint8List? pcm;
    try {
      if (send) {
        await _recorder.stop();
        if (question == null) {
          await _micDone?.future.timeout(
            const Duration(milliseconds: 400),
            onTimeout: () {},
          );
        }
        pcm = question?.finish() ?? audio.takeBytes();
      } else {
        question?.cancel();
        await _recorder.cancel();
      }
    } catch (_) {
      message ??= 'Не удалось завершить запись.';
    } finally {
      await _micStream?.cancel();
      await _wakeCommand('vadStop');
      _pendingPcm.clear();
      _micStream = null;
      _micDone = null;
      _question = null;
      _audio = null;
      _micBusy = false;
      _voiceTriggered = false;
      if (mounted) setState(() {});
    }
    if (!_current(generation) ||
        _voiceCancelled ||
        message != null ||
        pcm == null ||
        pcm.length < 4800) {
      _prepareLiveCamera(false);
    } else {
      _warmingLiveCamera = false;
    }
    if (_current(generation)) {
      if (_voiceCancelled) {
        message ??= 'Голосовая активация остановлена.';
        pcm = null;
      }
      if (message != null) {
        _report(message, speak: true, repeat: true);
      } else if (pcm != null) {
        if (pcm.length < 4800) {
          _report(
            'Речь не обнаружена. Можно задать вопрос снова.',
            speak: true,
            repeat: true,
          );
        } else {
          _report('Отправляю вопрос…');
          await _ask(pcm);
        }
      }
    }
    unawaited(_syncWake());
  }

  Future<void> _stop({bool manual = false}) async {
    _prepareLiveCamera(false);
    if (manual) {
      _cameraWanted = false;
      unawaited(_wakeCommand('disable'));
    }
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
        if (_speaking) _interruptSpeech(),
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
      if (_liveActive && state == AppLifecycleState.paused) {
        unawaited(_closePreviewForLive());
      } else {
        unawaited(_stop());
      }
    } else if (state == AppLifecycleState.resumed) {
      _visible = true;
      _prepareLiveCamera(false);
      if (_cameraWanted) _enableCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _wakeChannel.setMethodCallHandler(null);
    unawaited(_wakeCommand('disable'));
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
        onToggleWake:
            defaultTargetPlatform == TargetPlatform.android && !_wakeOptInBusy
            ? _toggleWake
            : null,
        wakeState: _wakeState,
        liveActive: _liveActive,
        onToggleLive: _liveExperiment && _android ? _toggleLive : null,
        largeText: _largeText,
        onToggleLargeText: _toggleLargeText,
        onStop: () => _stop(manual: true),
        onDescribe: () => _ask(Uint8List(0)),
        onRecord: _recording ? _finishRecording : _startRecording,
        onRepeat: _ttsReady && _lastPhrase.isNotEmpty
            ? () => _speak(_lastPhrase)
            : null,
        onInterrupt: _speaking ? _interruptSpeech : null,
      ),
    );
  }
}

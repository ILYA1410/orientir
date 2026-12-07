import 'dart:typed_data';

enum QuestionEnd { speech, empty, limit }

/// Endpointing over consecutive 20 ms frames classified by Android WebRTC VAD.
class QuestionAudio {
  QuestionAudio(this.maxBytes);

  static const frameBytes = 640;
  static const _silenceFrames = 150;
  static const _initialWaitFrames = 300;
  static const _preRollFrames = 10;

  final int maxBytes;
  final _preRoll = <Uint8List>[];
  final _audio = BytesBuilder(copy: false);
  int _frames = 0;
  int _lastSpeechBytes = 0;
  int _speechRun = 0;
  int _silence = 0;
  QuestionEnd? end;

  bool get canPrepareCamera =>
      end == null && _silence >= _silenceFrames * 2 ~/ 3;

  void add(Uint8List frame, {required bool speech}) {
    assert(frame.length == frameBytes);
    if (end != null) return;
    _frames++;
    _speechRun = speech ? _speechRun + 1 : 0;
    if (_lastSpeechBytes == 0) {
      _preRoll.add(frame);
      if (_preRoll.length > _preRollFrames) _preRoll.removeAt(0);
      if (_speechRun >= 3) {
        _preRoll.forEach(_audio.add);
        _preRoll.clear();
        _lastSpeechBytes = _audio.length;
      } else if (_frames >= _initialWaitFrames) {
        end = QuestionEnd.empty;
      }
      return;
    }

    final fits = _audio.length + frame.length <= maxBytes;
    if (fits) _audio.add(frame);
    if (speech && _speechRun >= 3) {
      if (!fits) {
        end = QuestionEnd.limit;
        return;
      }
      _lastSpeechBytes = _audio.length;
      _silence = 0;
    } else if (++_silence >= _silenceFrames && !speech) {
      end = QuestionEnd.speech;
    }
  }

  Uint8List finish() {
    if (_lastSpeechBytes == 0 || end == QuestionEnd.limit) return Uint8List(0);
    return Uint8List.sublistView(_audio.takeBytes(), 0, _lastSpeechBytes);
  }

  void cancel() {
    end = QuestionEnd.empty;
    _preRoll.clear();
    _audio.clear();
    _lastSpeechBytes = 0;
  }
}

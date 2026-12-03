import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:orientir/lan.dart';
import 'package:orientir/question_audio.dart';

void addFrames(
  QuestionAudio question,
  int count, {
  required bool speech,
  int value = 0,
}) {
  for (var index = 0; index < count; index++) {
    final frame = Uint8List(QuestionAudio.frameBytes)
      ..fillRange(0, QuestionAudio.frameBytes, value);
    question.add(frame, speech: speech);
  }
}

void main() {
  test('Live may prepare the camera before capture and cancels on continued speech', () {
    final question = QuestionAudio(maxAudioLimit);
    addFrames(question, 200, speech: false);
    expect(question.canPrepareCamera, isFalse);
    addFrames(question, 20, speech: true);
    addFrames(question, 99, speech: false);
    expect(question.canPrepareCamera, isFalse);
    addFrames(question, 1, speech: false);
    expect(question.canPrepareCamera, isTrue);
    expect(question.end, isNull);
    addFrames(question, 3, speech: true);
    expect(question.canPrepareCamera, isFalse);
    addFrames(question, 150, speech: false);
    expect(question.end, QuestionEnd.speech);
    expect(question.canPrepareCamera, isFalse);
  });

  test(
    'sends at 3 seconds of classified silence and omits the entire tail',
    () {
      final question = QuestionAudio(maxAudioLimit);
      addFrames(question, 30, speech: true, value: 1);
      addFrames(question, 149, speech: false);
      expect(question.end, isNull);
      addFrames(question, 1, speech: false);
      expect(question.end, QuestionEnd.speech);
      expect(question.finish(), everyElement(1));
    },
  );

  test(
    'preserves a 2 second internal pause and starts a new silence count',
    () {
      final question = QuestionAudio(maxAudioLimit);
      addFrames(question, 20, speech: true, value: 1);
      addFrames(question, 100, speech: false);
      expect(question.end, isNull);
      addFrames(question, 20, speech: true, value: 2);
      addFrames(question, 149, speech: false);
      expect(question.end, isNull);
      addFrames(question, 1, speech: false);
      final audio = question.finish();
      expect(audio, hasLength(140 * QuestionAudio.frameBytes));
      expect(audio[20 * QuestionAudio.frameBytes], 0);
      expect(audio[120 * QuestionAudio.frameBytes], 2);
    },
  );

  test(
    'non-speech PCM does not reset the silence timer regardless of amplitude',
    () {
      final question = QuestionAudio(maxAudioLimit);
      addFrames(question, 20, speech: true);
      addFrames(question, 150, speech: false, value: 79);
      expect(question.end, QuestionEnd.speech);
      expect(question.finish(), hasLength(20 * QuestionAudio.frameBytes));
    },
  );

  test('an empty recording times out without PCM to send', () {
    final question = QuestionAudio(maxAudioLimit);
    addFrames(question, 299, speech: false);
    expect(question.end, isNull);
    addFrames(question, 1, speech: false);
    expect(question.end, QuestionEnd.empty);
    expect(question.finish(), isEmpty);
  });

  test(
    'cancellation discards recorded speech and rejects subsequent samples',
    () {
      final question = QuestionAudio(maxAudioLimit);
      addFrames(question, 20, speech: true);
      question.cancel();
      addFrames(question, 20, speech: true);
      expect(question.finish(), isEmpty);
    },
  );

  test('a 16 second spoken question reaches the normal silence endpoint', () {
    final question = QuestionAudio(maxAudioLimit);
    addFrames(question, 800, speech: true);
    expect(question.end, isNull);
    addFrames(question, 150, speech: false);
    expect(question.end, QuestionEnd.speech);
    expect(question.finish(), hasLength(16 * pcmBytesPerSecond));
  });

  test(
    'rejects speech beyond the advertised limit without sending a prefix',
    () {
      final question = QuestionAudio(legacyAudioLimit);
      addFrames(question, 400, speech: true);
      expect(question.end, isNull);
      addFrames(question, 1, speech: true);
      expect(question.end, QuestionEnd.limit);
      expect(question.finish(), isEmpty);
    },
  );

  test('legacy health supports 8 seconds, new health can advertise 25', () {
    expect(advertisedAudioLimit({'speech': true}), legacyAudioLimit);
    expect(
      advertisedAudioLimit({'max_audio_bytes': maxAudioLimit}),
      maxAudioLimit,
    );
  });
}

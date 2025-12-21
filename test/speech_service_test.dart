import 'package:flutter_test/flutter_test.dart';

import 'package:mind_metric/services/speech_service.dart';

void main() {
  test('parses speech mode command', () {
    final command = SpeechService.parseCommand('Speech mode please');
    expect(command, SpeechCommandType.speechMode);
  });

  test('parses enable/disable commands', () {
    expect(
      SpeechService.parseCommand('enable speech commands'),
      SpeechCommandType.enableSpeechCommands,
    );
    expect(
      SpeechService.parseCommand('disable speech commands'),
      SpeechCommandType.disableSpeechCommands,
    );
    expect(
      SpeechService.parseCommand('enable tts'),
      SpeechCommandType.enableTts,
    );
    expect(
      SpeechService.parseCommand('disable tts'),
      SpeechCommandType.disableTts,
    );
  });

  test('parses session control commands', () {
    expect(
      SpeechService.parseCommand('start session now'),
      SpeechCommandType.startSession,
    );
    expect(
      SpeechService.parseCommand('stop session'),
      SpeechCommandType.stopSession,
    );
    expect(
      SpeechService.parseCommand('recalibrate'),
      SpeechCommandType.recalibrate,
    );
  });

  test('returns none for unknown text', () {
    expect(
      SpeechService.parseCommand('hello there'),
      SpeechCommandType.none,
    );
  });
}

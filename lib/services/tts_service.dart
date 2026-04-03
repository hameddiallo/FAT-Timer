import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';

class TtsService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;

  Future<void> _prepareToSpeak() async {
    try {
      await _tts.stop();
    } catch (_) {
      // Ignore stop errors; some platforms can be finicky here.
    }
    await Future.delayed(const Duration(milliseconds: 120));
  }

  Future<void> init() async {
    await _tts.setLanguage("en-US");
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    try {
      await _tts.awaitSpeakCompletion(true);
    } catch (_) {
      // Some platforms don't support awaitSpeakCompletion.
    }
    _initialized = true;
  }

  Future<void> speak(String text) async {
    if (!_initialized) {
      await init();
    }
    await _prepareToSpeak();
    await _tts.speak(text);
  }

  Future<void> speakAndWait(String text,
      {Duration fallbackDelay = const Duration(seconds: 2)}) async {
    if (!_initialized) {
      await init();
    }

    final completer = Completer<void>();

    try {
      _tts.setCompletionHandler(() {
        if (!completer.isCompleted) {
          completer.complete();
        }
      });

      await _prepareToSpeak();
      await _tts.speak(text);

      await completer.future.timeout(fallbackDelay, onTimeout: () {});
    } catch (_) {
      await _prepareToSpeak();
      await _tts.speak(text);
      await Future.delayed(fallbackDelay);
    }
  }

  Future<void> speakAndWaitForStart(String text,
      {Duration fallbackDelay = const Duration(milliseconds: 300)}) async {
    if (!_initialized) {
      await init();
    }

    final completer = Completer<void>();

    try {
      _tts.setStartHandler(() {
        if (!completer.isCompleted) {
          completer.complete();
        }
      });

      await _prepareToSpeak();
      await _tts.speak(text);

      await completer.future.timeout(fallbackDelay, onTimeout: () {});
    } catch (_) {
      await _prepareToSpeak();
      await _tts.speak(text);
      await Future.delayed(fallbackDelay);
    }
  }

  Future<void> stop() async {
    await _tts.stop();
  }
}

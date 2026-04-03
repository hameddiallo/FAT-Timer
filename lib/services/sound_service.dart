import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter/foundation.dart';

class SoundService {
  final AudioPlayer _markPlayer = AudioPlayer();
  final AudioPlayer _setPlayer = AudioPlayer();
  final AudioPlayer _gunshotPlayer = AudioPlayer();
  bool _ready = false;
  bool _webUnlocked = false;
  String? errorMessage;

  Future<void> init() async {
    if (_ready) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());

      await _markPlayer.setAsset(
        'assets/sounds/on_your_marks.wav',
        preload: true,
      );
      await _setPlayer.setAsset(
        'assets/sounds/get_set.wav',
        preload: true,
      );

      final gunshotAsset =
          kIsWeb ? 'assets/sounds/gunshot.wav' : 'assets/sounds/gunshot.mp3';
      await _gunshotPlayer.setAsset(gunshotAsset, preload: true);

      await _markPlayer.setVolume(1.0);
      await _setPlayer.setVolume(1.0);
      await _gunshotPlayer.setVolume(1.0);
      _ready = true;
    } catch (e) {
      // On web, MP3 can fail to decode depending on encoding.
      errorMessage = e.toString();
      debugPrint('SoundService init error: $e');
      _ready = false;
    }
  }

  Future<void> playOnYourMarks() async {
    if (!_ready) {
      await init();
    }
    if (!_ready) return;
    try {
      await _markPlayer.setVolume(1.0);
      await _markPlayer.seek(Duration.zero);
      await _markPlayer.play();
    } catch (e) {
      debugPrint('SoundService marks error: $e');
    }
  }

  Future<void> playGetSet() async {
    if (!_ready) {
      await init();
    }
    if (!_ready) return;
    try {
      await _setPlayer.setVolume(1.0);
      await _setPlayer.seek(Duration.zero);
      await _setPlayer.play();
    } catch (e) {
      debugPrint('SoundService set error: $e');
    }
  }

  Future<void> prewarmGunshot() async {
    if (!_ready) {
      await init();
    }
    if (!_ready) return;
    final gunshotAsset =
        kIsWeb ? 'assets/sounds/gunshot.wav' : 'assets/sounds/gunshot.mp3';
    try {
      await _gunshotPlayer.setAsset(gunshotAsset, preload: true);
    } catch (e) {
      debugPrint('SoundService prewarm error: $e');
    }
  }

  Future<void> playGunshot({
    required VoidCallback onPlaybackStarted,
  }) async {
    if (!_ready) {
      await init();
    }
    if (!_ready) return;
    StreamSubscription<PlayerState>? sub;
    final started = Completer<void>();
    sub = _gunshotPlayer.playerStateStream.listen(
      (state) {
        if (state.playing &&
            state.processingState != ProcessingState.idle &&
            state.processingState != ProcessingState.loading) {
          if (!started.isCompleted) {
            onPlaybackStarted();
            started.complete();
            sub?.cancel();
          }
        }
      },
      onError: (Object e, StackTrace st) {
        if (!started.isCompleted) {
          started.complete();
        }
      },
    );
    try {
      await _gunshotPlayer.setVolume(1.0);
      await _gunshotPlayer.seek(Duration.zero);
      await _gunshotPlayer.play();
      await started.future;
    } catch (e) {
      debugPrint('SoundService gunshot error: $e');
    } finally {
      await sub?.cancel();
    }
  }

  Future<void> unlockForWebIfNeeded() async {
    if (!kIsWeb || _webUnlocked) return;
    if (!_ready) {
      await init();
    }
    if (!_ready) return;
    try {
      // Unlock autoplay on web using a user gesture.
      await _gunshotPlayer.setVolume(0);
      await _gunshotPlayer.play();
      await _gunshotPlayer.pause();
      await _gunshotPlayer.setVolume(1);
      _webUnlocked = true;
    } catch (e) {
      debugPrint('SoundService web unlock error: $e');
    }
  }

  Future<void> stopAll() async {
    try {
      await _markPlayer.stop();
      await _setPlayer.stop();
      await _gunshotPlayer.stop();
    } catch (e) {
      debugPrint('SoundService stop error: $e');
    }
  }

  Future<void> dispose() async {
    await _markPlayer.dispose();
    await _setPlayer.dispose();
    await _gunshotPlayer.dispose();
  }
}

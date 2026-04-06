import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter/foundation.dart';

class SoundService {
  final AudioPlayer _markPlayer = AudioPlayer();
  final AudioPlayer _setPlayer = AudioPlayer();
  final AudioPlayer _gunshotPlayer = AudioPlayer();
  AudioSession? _session;
  bool _ready = false;
  bool _webUnlocked = false;
  String? errorMessage;

  Future<void> init() async {
    if (_ready) return;
    try {
      _session = await AudioSession.instance;
      await _session!.configure(const AudioSessionConfiguration.music());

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

  Future<bool> _ensureReady() async {
    if (!_ready) {
      await init();
    }
    if (!_ready) return false;
    try {
      await _session?.setActive(true);
    } catch (e) {
      debugPrint('SoundService session activate error: $e');
    }
    return true;
  }

  Future<void> _playWithRetry(
    AudioPlayer player,
    String assetPath,
  ) async {
    final ok = await _ensureReady();
    if (!ok) return;
    try {
      await player.setVolume(1.0);
      await player.seek(Duration.zero);
      await player.play();
      return;
    } catch (e) {
      debugPrint('SoundService play error: $e');
    }

    // Retry once: re-load asset, then try again.
    try {
      await player.setAsset(assetPath, preload: true);
      await player.setVolume(1.0);
      await player.seek(Duration.zero);
      await player.play();
    } catch (e) {
      debugPrint('SoundService retry error: $e');
    }
  }

  Future<void> playOnYourMarks() async {
    await _playWithRetry(_markPlayer, 'assets/sounds/on_your_marks.wav');
  }

  Future<void> playGetSet() async {
    await _playWithRetry(_setPlayer, 'assets/sounds/get_set.wav');
  }

  Future<void> prewarmGunshot() async {
    final ok = await _ensureReady();
    if (!ok) return;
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
    final ok = await _ensureReady();
    if (!ok) return;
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
      // Retry once: re-load asset and play again.
      try {
        final gunshotAsset = kIsWeb
            ? 'assets/sounds/gunshot.wav'
            : 'assets/sounds/gunshot.mp3';
        await _gunshotPlayer.setAsset(gunshotAsset, preload: true);
        await _gunshotPlayer.setVolume(1.0);
        await _gunshotPlayer.seek(Duration.zero);
        await _gunshotPlayer.play();
        await started.future;
      } catch (retryError) {
        debugPrint('SoundService gunshot retry error: $retryError');
      }
    } finally {
      await sub?.cancel();
    }
  }

  Future<void> unlockForWebIfNeeded() async {
    if (!kIsWeb || _webUnlocked) return;
    final ok = await _ensureReady();
    if (!ok) return;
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

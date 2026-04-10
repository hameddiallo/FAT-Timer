import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/sprint_state.dart';
import '../screens/photo_finish_review.dart';
import '../services/camera_service.dart';
import '../services/sound_service.dart';

class SprintHomePage extends StatefulWidget {
  const SprintHomePage({super.key});

  @override
  State<SprintHomePage> createState() => _SprintHomePageState();
}

class _SprintHomePageState extends State<SprintHomePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const String _runHistoryKey = 'sprint_run_history';
  static const String _runModeKey = 'sprint_run_mode';
  static const Color _navy = Color(0xFF0B1B2B);
  static const Color _navyDeep = Color(0xFF07121E);
  static const Color _gold = Color(0xFFC9A227);
  static const Color _ringBlue = Color(0xFF1E5BB8);
  static const Color _ringYellow = Color(0xFFF2B705);
  static const Color _ringBlack = Color(0xFF111111);
  static const Color _ringGreen = Color(0xFF0E8F4A);
  static const Color _ringRed = Color(0xFFD0342C);
  static const Duration _minFinishElapsed = Duration(milliseconds: 250);
  final bool _videoReviewAvailable = !kIsWeb;
  String selectedDistance = '60m';
  SprintStatus status = SprintStatus.ready;
  String statusMessage = 'Ready';
  String timeText = '--.---';
  int startDelay = 5;
  RunMode _runMode = RunMode.autoDetection;

  final SoundService _soundService = SoundService();
  final CameraService _cameraService = CameraService();
  List<CameraDescription> _cameras = [];
  bool _cameraLoading = false;
  String? _cameraError;
  bool _isCalibrating = false;
  bool _isCalibrated = false;
  int _calibrationSecondsRemaining = 3;
  double _calibrationSum = 0;
  int _calibrationSamples = 0;
  double _baselineBrightness = 0;
  bool _processingFrame = false;
  int _consecutiveTriggers = 0;
  Duration? _firstTriggerTime;
  bool _finishDetected = false;
  bool _detectionFlash = false;
  bool _captureInProgress = false;
  Uint8List? _finishCaptureBytes;
  String? _lastRunVideoPath;
  double _sensitivity = 40;
  late final AnimationController _glowController;
  Timer? _calibrationTimer;

  int _countdownRemaining = 0;
  final Stopwatch _stopwatch = Stopwatch();
  late final Ticker _ticker;
  int _lastDisplayedTick10 = -1;
  bool _hasSavedCurrentRun = false;
  int _sequenceId = 0;
  final List<Timer> _pendingTimers = [];
  final Random _rng = Random();

  final List<String> distances =
      List.generate(41, (index) => '${index * 10}m');
  final List<int> delayOptions = [3, 5, 10, 15, 20, 30];
  final List<_RunEntry> _runHistory = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _soundService.init();
    _ticker = createTicker(_onTick);
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _loadSensitivity();
    _loadRunMode();
    _loadRunHistory();
    _initializeCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _soundService.dispose();
    _glowController.dispose();
    _cameraService.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _disposeCamera();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      if (_cameras.isEmpty) return;
      _initializeCamera();
    }
  }

  Future<void> _initializeCamera() async {
    if (_cameraLoading) return;
    setState(() {
      _cameraLoading = true;
      _cameraError = null;
    });
    try {
      _cameras = await availableCameras();
      await _cameraService.initialize(_cameras);
      _cameraError = _cameraService.errorMessage;
      _isCalibrated = false;
    } catch (e) {
      _cameraError = e.toString();
    } finally {
      if (mounted) {
        setState(() {
          _cameraLoading = false;
        });
      }
    }
  }

  Future<void> _startSprint() async {
    if (_isCalibrating) {
      setState(() {
        statusMessage = 'Calibration in progress.';
      });
      return;
    }
    if (_runMode == RunMode.autoDetection &&
        (!_isCalibrated || _isCalibrating)) {
      setState(() {
        statusMessage = 'Calibrate before starting.';
      });
      return;
    }
    if (_runMode == RunMode.videoReview && !_videoReviewAvailable) {
      setState(() {
        statusMessage = 'Video review is not supported on web.';
      });
      return;
    }
    if (_runMode == RunMode.autoDetection) {
      await _startAutoSprint();
      return;
    }
    await _startVideoSprint();
  }

  Future<void> _startAutoSprint() async {
    await _soundService.unlockForWebIfNeeded();
    final int currentSequence = ++_sequenceId;
    _stopwatch
      ..stop()
      ..reset();
    _ticker.stop();
    _finishDetected = false;
    _consecutiveTriggers = 0;
    _firstTriggerTime = null;
    _lastRunVideoPath = null;
    await _startImageStream();
    setState(() {
      status = SprintStatus.waitingToStart;
      _countdownRemaining = startDelay;
      _hasSavedCurrentRun = false;
      statusMessage = startDelay > 0
          ? 'Get to start line: $startDelay'
          : 'On your marks';
      timeText = '--.---';
      _lastDisplayedTick10 = -1;
    });

    if (startDelay > 0) {
      final okDelay =
          await _runStartDelayCountdown(currentSequence, startDelay);
      if (!okDelay) return;
    }

    await _soundService.playOnYourMarks();
    if (!_isSequenceActive(currentSequence)) return;

    final gapOneMs = 3500 + _rng.nextInt(1501);
    final okGapOne =
        await _waitGap(Duration(milliseconds: gapOneMs), currentSequence);
    if (!okGapOne) return;

    setState(() {
      status = SprintStatus.countdown;
      statusMessage = 'Get set';
    });

    await _soundService.playGetSet();
    await _soundService.prewarmGunshot();
    if (!_isSequenceActive(currentSequence)) return;

    final gapTwoMs = 1500 + _rng.nextInt(1501);
    final okGapTwo =
        await _waitGap(Duration(milliseconds: gapTwoMs), currentSequence);
    if (!okGapTwo) return;

    await _soundService.playGunshot(
      onPlaybackStarted: () {
        if (!_isSequenceActive(currentSequence)) return;
        _stopwatch
          ..reset()
          ..start();
        _ticker.start();
        setState(() {
          status = SprintStatus.running;
          statusMessage = 'GO!';
        });
      },
    );
  }

  Future<void> _startVideoSprint() async {
    await _soundService.unlockForWebIfNeeded();
    final int currentSequence = ++_sequenceId;
    _stopwatch
      ..stop()
      ..reset();
    _ticker.stop();
    _finishDetected = false;
    _consecutiveTriggers = 0;
    _firstTriggerTime = null;
    _lastRunVideoPath = null;
    await _stopImageStream();
    setState(() {
      status = SprintStatus.waitingToStart;
      _countdownRemaining = startDelay;
      _hasSavedCurrentRun = false;
      statusMessage = startDelay > 0
          ? 'Get to start line: $startDelay'
          : 'On your marks';
      timeText = '--.---';
      _lastDisplayedTick10 = -1;
    });

    if (startDelay > 0) {
      final okDelay =
          await _runStartDelayCountdown(currentSequence, startDelay);
      if (!okDelay) return;
    }

    await _soundService.playOnYourMarks();
    if (!_isSequenceActive(currentSequence)) return;

    final gapOneMs = 3500 + _rng.nextInt(1501);
    final okGapOne =
        await _waitGap(Duration(milliseconds: gapOneMs), currentSequence);
    if (!okGapOne) return;

    setState(() {
      status = SprintStatus.countdown;
      statusMessage = 'Get set';
    });

    await _soundService.playGetSet();
    await _soundService.prewarmGunshot();
    if (!_isSequenceActive(currentSequence)) return;

    final gapTwoMs = 1500 + _rng.nextInt(1501);
    final okGapTwo =
        await _waitGap(Duration(milliseconds: gapTwoMs), currentSequence);
    if (!okGapTwo) return;

    await _soundService.playGunshot(
      onPlaybackStarted: () {
        if (!_isSequenceActive(currentSequence)) return;
        _stopwatch
          ..reset()
          ..start();
        _ticker.start();
        setState(() {
          status = SprintStatus.running;
          statusMessage = 'GO!';
        });
        _startVideoRecording();
      },
    );
  }

  void _onTick(Duration _) {
    if (status != SprintStatus.running) return;
    final elapsed = _stopwatch.elapsed;
    final tick10 = elapsed.inMilliseconds ~/ 10;
    if (tick10 != _lastDisplayedTick10) {
      _lastDisplayedTick10 = tick10;
      setState(() {
        timeText = _formatTime(elapsed);
      });
    }
  }

  String _formatTime(Duration duration) {
    final milliseconds = duration.inMilliseconds;
    final seconds = milliseconds / 1000;
    return seconds.toStringAsFixed(3);
  }

  void _stopSprint({Duration? overrideElapsed}) {
    _stopwatch.stop();
    _ticker.stop();
    _stopImageStream();
    setState(() {
      status = SprintStatus.finished;
      statusMessage = 'Finished!';
      timeText = _formatTime(overrideElapsed ?? _stopwatch.elapsed);
      _hasSavedCurrentRun = false;
    });
  }

  Future<void> _stopVideoSprint() async {
    _stopwatch.stop();
    _ticker.stop();
    await _stopVideoRecording();
    setState(() {
      status = SprintStatus.finished;
      statusMessage = 'Finished! Review ready.';
      timeText = _formatTime(_stopwatch.elapsed);
      _hasSavedCurrentRun = false;
    });
  }

  void _reset() {
    _stopwatch
      ..stop()
      ..reset();
    _ticker.stop();
    _sequenceId++;
    _cancelPendingTimers();
    _soundService.stopAll();
    _calibrationTimer?.cancel();
    _isCalibrating = false;
    _finishDetected = false;
    _consecutiveTriggers = 0;
    _firstTriggerTime = null;
    _finishCaptureBytes = null;
    _lastRunVideoPath = null;
    _stopImageStream();
    _stopVideoRecordingIfNeeded();
    setState(() {
      status = SprintStatus.ready;
      statusMessage = 'Ready';
      timeText = '--.---';
      _countdownRemaining = 0;
      _lastDisplayedTick10 = -1;
      _hasSavedCurrentRun = false;
    });
  }

  void _saveRun() {
    if (status != SprintStatus.finished || _hasSavedCurrentRun) return;
    setState(() {
      _hasSavedCurrentRun = true;
      _runHistory.insert(
        0,
        _RunEntry(
          distance: selectedDistance,
          time: timeText,
          timestamp: DateTime.now(),
        ),
      );
    });
    _saveRunHistory();
  }

  void _cancel() {
    _reset();
  }

  Future<void> _clearHistory() async {
    final confirmed = await _confirmClearHistory();
    if (!confirmed) return;
    setState(() {
      _runHistory.clear();
    });
    _saveRunHistory();
  }

  Future<bool> _confirmClearHistory() async {
    if (!mounted) return false;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Clear history?'),
          content: const Text(
            'This will permanently remove all saved runs.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Clear'),
            ),
          ],
        );
      },
    );
    return result ?? false;
  }

  Color _getStatusColor() {
    switch (status) {
      case SprintStatus.ready:
        return _ringBlue;
      case SprintStatus.waitingToStart:
        return _ringYellow;
      case SprintStatus.countdown:
        return _gold;
      case SprintStatus.running:
        return _ringGreen;
      case SprintStatus.finished:
        return _ringRed;
    }
  }

  bool _isSequenceActive(int sequenceId) {
    return mounted && _sequenceId == sequenceId;
  }

  Future<bool> _waitGap(Duration duration, int sequenceId) {
    if (!_isSequenceActive(sequenceId)) {
      return Future.value(false);
    }
    final completer = Completer<bool>();
    Timer? timer;
    timer = Timer(duration, () {
      _pendingTimers.remove(timer);
      if (!completer.isCompleted) {
        completer.complete(_isSequenceActive(sequenceId));
      }
    });
    _pendingTimers.add(timer);
    return completer.future;
  }

  Future<bool> _runStartDelayCountdown(int sequenceId, int seconds) {
    if (!_isSequenceActive(sequenceId)) {
      return Future.value(false);
    }
    if (seconds <= 0) {
      return Future.value(true);
    }
    final completer = Completer<bool>();
    int remaining = seconds;
    Timer? timer;
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_isSequenceActive(sequenceId)) {
        _pendingTimers.remove(timer);
        timer?.cancel();
        if (!completer.isCompleted) {
          completer.complete(false);
        }
        return;
      }
      remaining -= 1;
      if (remaining <= 0) {
        _pendingTimers.remove(timer);
        timer?.cancel();
        if (!completer.isCompleted) {
          completer.complete(true);
        }
        return;
      }
      setState(() {
        _countdownRemaining = remaining;
        statusMessage = 'Get to start line: $remaining';
      });
    });
    _pendingTimers.add(timer);
    return completer.future;
  }

  void _cancelPendingTimers() {
    for (final timer in _pendingTimers) {
      timer.cancel();
    }
    _pendingTimers.clear();
  }

  double _thresholdForSensitivity(double value) {
    const double minThreshold = 4;
    const double maxThreshold = 30;
    final t = (value.clamp(1, 100) - 1) / 99;
    return maxThreshold - (maxThreshold - minThreshold) * t;
  }

  Future<void> _loadSensitivity() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getDouble('sprint_sensitivity');
    if (!mounted) return;
    setState(() {
      _sensitivity = stored ?? 40;
    });
  }

  Future<void> _saveSensitivity(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('sprint_sensitivity', value);
  }

  Future<void> _loadRunMode() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_runModeKey);
    if (!mounted) return;
    setState(() {
      if (stored == RunMode.videoReview.name && _videoReviewAvailable) {
        _runMode = RunMode.videoReview;
      } else {
        _runMode = RunMode.autoDetection;
      }
    });
  }

  Future<void> _saveRunMode(RunMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_runModeKey, mode.name);
  }

  void _setRunMode(RunMode mode) {
    if (mode == _runMode) return;
    setState(() {
      _runMode = mode;
      if (_runMode == RunMode.autoDetection) {
        _isCalibrated = false;
      } else {
        _isCalibrating = false;
        _finishDetected = false;
      }
    });
    _saveRunMode(mode);
  }

  Future<void> _loadRunHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_runHistoryKey);
    if (stored == null || stored.isEmpty) return;
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! List) return;
      _runHistory
        ..clear()
        ..addAll(decoded.whereType<Map>().map((item) {
          final distance = item['distance'];
          final time = item['time'];
          final timestampRaw = item['timestamp'];
          DateTime? timestamp;
          if (timestampRaw is String) {
            timestamp = DateTime.tryParse(timestampRaw);
          }
          if (distance is String && time is String) {
            return _RunEntry(
              distance: distance,
              time: time,
              timestamp: timestamp,
            );
          }
          return null;
        }).whereType<_RunEntry>());
      if (!mounted) return;
      setState(() {});
    } catch (_) {}
  }

  Future<void> _saveRunHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = _runHistory
        .map((entry) => {
              'distance': entry.distance,
              'time': entry.time,
              'timestamp': entry.timestamp?.toIso8601String(),
            })
        .toList();
    await prefs.setString(_runHistoryKey, jsonEncode(payload));
  }

  String _formatTimestamp(DateTime timestamp) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months[timestamp.month - 1];
    final day = timestamp.day;
    final year = timestamp.year;
    int hour = timestamp.hour;
    final minute = timestamp.minute.toString().padLeft(2, '0');
    final period = hour >= 12 ? 'PM' : 'AM';
    hour = hour % 12;
    if (hour == 0) hour = 12;
    return '$month $day, $year $hour:$minute $period';
  }

  Future<void> _startImageStream() async {
    final controller = _cameraService.controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isStreamingImages) return;
    try {
      await controller.startImageStream(_handleCameraImage);
    } catch (e) {
      setState(() {
        _cameraError = e.toString();
      });
    }
  }

  Future<void> _stopImageStream() async {
    final controller = _cameraService.controller;
    if (controller == null) return;
    if (!controller.value.isStreamingImages) return;
    try {
      await controller.stopImageStream();
    } catch (_) {}
  }

  Future<void> _disposeCamera() async {
    await _stopImageStream();
    await _stopVideoRecordingIfNeeded();
    _cameraService.dispose();
    if (!mounted) return;
    setState(() {
      _cameraError = null;
    });
  }

  void _handleCameraImage(CameraImage image) {
    if (_processingFrame) return;
    _processingFrame = true;
    try {
      final brightness = _computeCenterStripBrightness(image);
      if (_isCalibrating) {
        _calibrationSum += brightness;
        _calibrationSamples += 1;
        return;
      }

      if (!_isCalibrated || status != SprintStatus.running) {
        _consecutiveTriggers = 0;
        _firstTriggerTime = null;
        return;
      }

      if (_finishDetected) return;

      if (_stopwatch.elapsed < _minFinishElapsed) {
        _consecutiveTriggers = 0;
        _firstTriggerTime = null;
        return;
      }

      final diff = (brightness - _baselineBrightness).abs();
      final threshold = _thresholdForSensitivity(_sensitivity);
      if (diff >= threshold) {
        _consecutiveTriggers += 1;
        if (_consecutiveTriggers == 1) {
          _firstTriggerTime = _stopwatch.elapsed;
        }
        if (_consecutiveTriggers >= 3) {
          _finishDetected = true;
          _triggerFinishFromCamera();
        }
      } else {
        _consecutiveTriggers = 0;
        _firstTriggerTime = null;
      }
    } finally {
      _processingFrame = false;
    }
  }

  void _triggerFinishFromCamera() {
    final firstTime = _firstTriggerTime ?? _stopwatch.elapsed;
    _stopSprint(overrideElapsed: firstTime);
    _flashDetection();
    _stopImageStream();
    _captureFinishFrame();
  }

  Future<void> _startVideoRecording() async {
    final controller = _cameraService.controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isRecordingVideo) return;
    try {
      await controller.startVideoRecording();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraError = e.toString();
      });
    }
  }

  Future<void> _stopVideoRecording() async {
    final controller = _cameraService.controller;
    if (controller == null || !controller.value.isRecordingVideo) return;
    try {
      final file = await controller.stopVideoRecording();
      if (!mounted) return;
      setState(() {
        _lastRunVideoPath = file.path;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraError = e.toString();
      });
    }
  }

  Future<void> _stopVideoRecordingIfNeeded() async {
    final controller = _cameraService.controller;
    if (controller == null || !controller.value.isRecordingVideo) return;
    try {
      await controller.stopVideoRecording();
    } catch (_) {}
  }

  Future<void> _openVideoReview() async {
    final path = _lastRunVideoPath;
    if (path == null || path.isEmpty) return;
    final reviewed = await Navigator.of(context).push<Duration>(
      MaterialPageRoute(
        builder: (_) => PhotoFinishReviewPage(
          videoPath: path,
          initialPosition: _stopwatch.elapsed,
        ),
      ),
    );
    if (reviewed == null || !mounted) return;
    setState(() {
      timeText = _formatTime(reviewed);
      statusMessage = 'Reviewed';
      _hasSavedCurrentRun = false;
    });
  }

  Future<void> _captureFinishFrame() async {
    if (_captureInProgress) return;
    final controller = _cameraService.controller;
    if (controller == null || !controller.value.isInitialized) return;
    _captureInProgress = true;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      final shot = await controller.takePicture();
      final bytes = await shot.readAsBytes();
      if (!mounted) return;
      setState(() {
        _finishCaptureBytes = bytes;
      });
    } catch (_) {
      // If capture fails (device/web), ignore and keep UI responsive.
    } finally {
      _captureInProgress = false;
    }
  }

  void _flashDetection() {
    setState(() {
      _detectionFlash = true;
    });
    Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _detectionFlash = false;
      });
    });
  }

  double _computeCenterStripBrightness(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final stripWidth = (width * 0.10).round().clamp(1, width);
    final startX = ((width - stripWidth) / 2).round();
    final endX = (startX + stripWidth).clamp(0, width);

    if (image.format.group == ImageFormatGroup.yuv420) {
      final plane = image.planes.first;
      final bytes = plane.bytes;
      final bytesPerRow = plane.bytesPerRow;
      int sum = 0;
      int count = 0;
      for (int y = 0; y < height; y += 2) {
        final rowStart = y * bytesPerRow;
        for (int x = startX; x < endX; x += 2) {
          final index = rowStart + x;
          if (index >= bytes.length) continue;
          sum += bytes[index];
          count += 1;
        }
      }
      if (count == 0) return 0;
      return sum / count;
    }

    // Fallback for BGRA on web: compute luma from RGB.
    final plane = image.planes.first;
    final bytes = plane.bytes;
    final bytesPerRow = plane.bytesPerRow;
    int sum = 0;
    int count = 0;
    for (int y = 0; y < height; y += 2) {
      final rowStart = y * bytesPerRow;
      for (int x = startX; x < endX; x += 2) {
        final index = rowStart + (x * 4);
        if (index + 2 >= bytes.length) continue;
        final b = bytes[index];
        final g = bytes[index + 1];
        final r = bytes[index + 2];
        final luma = (0.2126 * r + 0.7152 * g + 0.0722 * b).round();
        sum += luma;
        count += 1;
      }
    }
    if (count == 0) return 0;
    return sum / count;
  }

  Future<void> _startCalibration() async {
    if (_isCalibrating) return;
    if (_cameraService.controller == null ||
        !_cameraService.controller!.value.isInitialized) {
      await _initializeCamera();
    }
    if (_cameraService.controller == null ||
        !_cameraService.controller!.value.isInitialized) {
      return;
    }

    await _startImageStream();
    setState(() {
      _isCalibrating = true;
      _isCalibrated = false;
      _calibrationSecondsRemaining = 3;
      _calibrationSum = 0;
      _calibrationSamples = 0;
      _baselineBrightness = 0;
    });

    _calibrationTimer?.cancel();
    _calibrationTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_calibrationSecondsRemaining <= 1) {
        timer.cancel();
        _completeCalibration();
        return;
      }
      setState(() {
        _calibrationSecondsRemaining -= 1;
      });
    });
  }

  void _completeCalibration() {
    final double average = _calibrationSamples == 0
        ? 0.0
        : _calibrationSum / _calibrationSamples;
    setState(() {
      _baselineBrightness = average;
      _isCalibrated = _calibrationSamples > 0;
      _isCalibrating = false;
      _calibrationSecondsRemaining = 3;
    });
  }

  Widget _buildRing(
    Color color, {
    double size = 60,
    double stroke = 5,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: color.withOpacity(0.85),
          width: stroke,
        ),
      ),
    );
  }

  Widget _buildRings() {
    return Positioned(
      top: 8,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Opacity(
          opacity: 0.2,
          child: SizedBox(
            height: 70,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildRing(_ringBlue, size: 54, stroke: 4),
                const SizedBox(width: 8),
                _buildRing(_ringBlack, size: 54, stroke: 4),
                const SizedBox(width: 8),
                _buildRing(_ringRed, size: 54, stroke: 4),
                const SizedBox(width: 8),
                _buildRing(_ringYellow, size: 54, stroke: 4),
                const SizedBox(width: 8),
                _buildRing(_ringGreen, size: 54, stroke: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCameraPane() {
    final controller = _cameraService.controller;
    if (_cameraLoading) {
      return const Center(
        child: CircularProgressIndicator(
          color: Colors.white70,
        ),
      );
    }

    if (_cameraError != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _cameraError!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 42,
              child: OutlinedButton(
                onPressed: _initializeCamera,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color: Colors.white.withOpacity(0.7),
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text(
                  'RETRY CAMERA',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (controller == null || !controller.value.isInitialized) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Camera unavailable.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 42,
              child: OutlinedButton(
                onPressed: _initializeCamera,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color: Colors.white.withOpacity(0.7),
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text(
                  'ENABLE CAMERA',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Center(
      child: AspectRatio(
        aspectRatio: controller.value.aspectRatio,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final stripWidth = constraints.maxWidth * 0.10;
            final stripLeft = (constraints.maxWidth - stripWidth) / 2;
            final glowOpacity = 0.25 + (_glowController.value * 0.35);
            final showGlow = _isCalibrated && !_isCalibrating;

            return Stack(
              fit: StackFit.expand,
              children: [
                if (status == SprintStatus.finished &&
                    _finishCaptureBytes != null)
                  Positioned.fill(
                    child: Image.memory(
                      _finishCaptureBytes!,
                      fit: BoxFit.cover,
                    ),
                  )
                else
                  CameraPreview(controller),
                Positioned(
                  left: stripLeft,
                  top: 0,
                  bottom: 0,
                  width: stripWidth,
                  child: AnimatedBuilder(
                    animation: _glowController,
                    builder: (context, child) {
                      final color = _detectionFlash
                          ? Colors.greenAccent
                          : Colors.white;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: color.withOpacity(showGlow ? 0.08 : 0.04),
                              boxShadow: showGlow
                                  ? [
                                      BoxShadow(
                                        color: color.withOpacity(glowOpacity),
                                        blurRadius: 18,
                                        spreadRadius: 2,
                                      ),
                                    ]
                                  : [],
                            ),
                          ),
                          Align(
                            alignment: Alignment.center,
                            child: Container(
                              width: 2,
                              color: color.withOpacity(0.9),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                if (_detectionFlash)
                  Container(
                    color: Colors.green.withOpacity(0.18),
                  ),
                if (_isCalibrating)
                  Container(
                    color: Colors.black.withOpacity(0.35),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'Calibrating...',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.1,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Clear the lane',
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.8),
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            '$_calibrationSecondsRemaining',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 48,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!_isCalibrated && !_isCalibrating)
                  Container(
                    color: Colors.black.withOpacity(0.35),
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'Positioning Guide',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Stand the phone upright at the finish line.\n'
                            'Point the rear camera across the lane.\n'
                            'Keep the background behind the line as clean as possible.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.85),
                              fontSize: 14,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 18),
                          SizedBox(
                            height: 44,
                            child: ElevatedButton(
                              onPressed: _startCalibration,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _ringGreen,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text(
                                'START CALIBRATION',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildFinishIndicator() {
    final showIndicator =
        status == SprintStatus.running || status == SprintStatus.finished;
    if (!showIndicator) return const SizedBox.shrink();
    final detected = _finishDetected;
    final manualStop = status == SprintStatus.finished && !detected;
    final color = detected
        ? _ringGreen
        : manualStop
            ? _ringRed
            : Colors.white24;
    final label = detected
        ? 'FINISH DETECTED'
        : manualStop
            ? 'MANUAL STOP'
            : 'FINISH ARMED';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(detected ? 0.2 : 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color, width: 1.2),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: detected ? Colors.white : Colors.white70,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.1,
          fontSize: 12,
        ),
      ),
    );
  }

  Widget _buildSettingsTab() {
    final canChange = status == SprintStatus.ready;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_navy, _navyDeep],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: ListView(
          children: [
            const Text(
              'RUN MODE',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),
            _buildRunModeOption(
              mode: RunMode.autoDetection,
              title: 'Auto Detection',
              subtitle:
                  'Uses live camera brightness to auto-detect the finish line.',
              enabled: canChange,
            ),
            const SizedBox(height: 12),
            _buildRunModeOption(
              mode: RunMode.videoReview,
              title: 'Video Review',
              subtitle:
                  'Records a clip during the run so you can scrub and pick the exact finish frame.',
              enabled: canChange && _videoReviewAvailable,
              disabledMessage: !_videoReviewAvailable
                  ? 'Not supported on web.'
                  : null,
            ),
            const SizedBox(height: 16),
            Text(
              canChange
                  ? 'Switching modes will not affect saved runs.'
                  : 'Finish or reset the current run to change modes.',
              style: TextStyle(
                color: Colors.white.withOpacity(0.7),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Note: Video Review mode does not use auto detection while recording.',
              style: TextStyle(
                color: Colors.white.withOpacity(0.6),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRunModeOption({
    required RunMode mode,
    required String title,
    required String subtitle,
    required bool enabled,
    String? disabledMessage,
  }) {
    final selected = _runMode == mode;
    return InkWell(
      onTap: enabled ? () => _setRunMode(mode) : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: _navyDeep,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? _gold : Colors.white24,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? _gold : Colors.white54,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: enabled ? Colors.white : Colors.white38,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: enabled ? Colors.white70 : Colors.white38,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (disabledMessage != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      disabledMessage,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.5),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: _navyDeep,
        appBar: AppBar(
          title: const Text('SPRINT FAT | OLYMPIC TIMING'),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          bottom: const TabBar(
            indicatorColor: Colors.white,
            labelStyle: TextStyle(
              fontWeight: FontWeight.bold,
              letterSpacing: 1.1,
            ),
            tabs: [
              Tab(text: 'TIMING'),
              Tab(text: 'HISTORY'),
              Tab(text: 'SETTINGS'),
            ],
          ),
          actions: const [],
        ),
        body: TabBarView(
          children: [
            Column(
        children: [
          Expanded(
            flex: 2,
            child: Stack(
              children: [
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [_navy, _navyDeep],
                    ),
                  ),
                  alignment: Alignment.center,
                  child: _buildCameraPane(),
                ),
                _buildRings(),
                Positioned(
                  left: 0,
                  right: 0,
                  top: MediaQuery.of(context).size.height * 0.3,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: _ringRed,
                      boxShadow: [
                        BoxShadow(
                          color: _ringRed.withOpacity(0.45),
                          blurRadius: 10,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 20,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: _getStatusColor(),
                        borderRadius: BorderRadius.circular(30),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.3),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: Text(
                        statusMessage,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  ),
                ),
                if (status == SprintStatus.waitingToStart &&
                    _countdownRemaining > 0)
                  Center(
                    child: Text(
                      '$_countdownRemaining',
                      style: TextStyle(
                        fontSize: 180,
                        fontWeight: FontWeight.bold,
                        color: Colors.white.withOpacity(0.9),
                        shadows: [
                          Shadow(
                            color: Colors.black.withOpacity(0.7),
                            blurRadius: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(24.0),
              decoration: BoxDecoration(
                color: _navyDeep,
                border: Border(
                  top: BorderSide(
                    color: _gold.withOpacity(0.45),
                    width: 1.5,
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Column(
                      children: [
                        const Text(
                          'DISTANCE',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButton<String>(
                          value: selectedDistance,
                          dropdownColor: _navy,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                          items: distances.map((distance) {
                            return DropdownMenuItem(
                              value: distance,
                              child: Text(distance),
                            );
                          }).toList(),
                          onChanged: status == SprintStatus.ready
                              ? (value) {
                                  setState(() {
                                    selectedDistance = value!;
                                  });
                                }
                              : null,
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        const Text(
                          'START DELAY',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButton<int>(
                          value: startDelay,
                          dropdownColor: _navy,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                          items: delayOptions.map((delay) {
                            return DropdownMenuItem(
                              value: delay,
                              child: Text('${delay}s'),
                            );
                          }).toList(),
                          onChanged: status == SprintStatus.ready
                              ? (value) {
                                  setState(() {
                                    startDelay = value!;
                                  });
                                }
                              : null,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (_runMode == RunMode.autoDetection)
                  Column(
                    children: [
                      const Text(
                        'SENSITIVITY',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: _gold,
                          inactiveTrackColor: _gold.withOpacity(0.2),
                          thumbColor: Colors.white,
                          overlayColor: _gold.withOpacity(0.2),
                        ),
                        child: Slider(
                          min: 1,
                          max: 100,
                          divisions: 99,
                          value: _sensitivity,
                          onChanged: status == SprintStatus.ready &&
                                  !_isCalibrating
                              ? (value) {
                                  setState(() {
                                    _sensitivity = value;
                                  });
                                  _saveSensitivity(value);
                                }
                              : null,
                        ),
                      ),
                      Text(
                        '${_sensitivity.round()} / 100',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 40,
                        child: OutlinedButton(
                          onPressed: status == SprintStatus.ready &&
                                  !_isCalibrating
                              ? _startCalibration
                              : null,
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: Colors.white.withOpacity(0.7),
                              width: 1.2,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text(
                            'RECALIBRATE',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: _navy,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.2),
                      ),
                    ),
                    child: const Text(
                      'Video Review mode records a clip and requires manual stop. Calibration and sensitivity are disabled.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const SizedBox(height: 22),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: 24,
                  ),
                  decoration: BoxDecoration(
                    color: _navy,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _gold,
                      width: 2.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: _gold.withOpacity(0.25),
                        blurRadius: 18,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Text(
                    timeText,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 72,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      fontFamily: 'Courier',
                      letterSpacing: 4,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _buildFinishIndicator(),
                const SizedBox(height: 18),
                if (status == SprintStatus.ready)
                  SizedBox(
                    width: double.infinity,
                    height: 60,
                    child: ElevatedButton(
                      onPressed: _runMode == RunMode.videoReview
                          ? (_videoReviewAvailable && !_isCalibrating
                              ? _startSprint
                              : null)
                          : (_isCalibrated && !_isCalibrating
                              ? _startSprint
                              : null),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _ringGreen,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        _runMode == RunMode.videoReview
                            ? 'START REVIEW'
                            : 'START SPRINT',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ),
                if (status == SprintStatus.waitingToStart ||
                    status == SprintStatus.countdown)
                  SizedBox(
                    width: double.infinity,
                    height: 60,
                    child: ElevatedButton(
                      onPressed: _cancel,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _ringRed,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'CANCEL',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ),
                if (status == SprintStatus.running)
                  SizedBox(
                    width: double.infinity,
                    height: 60,
                    child: ElevatedButton(
                      onPressed: _runMode == RunMode.videoReview
                          ? _stopVideoSprint
                          : _stopSprint,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _ringRed,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        _runMode == RunMode.videoReview
                            ? 'STOP & REVIEW'
                            : 'STOP (Manual)',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ),
                if (status == SprintStatus.finished)
                  if (_runMode == RunMode.videoReview)
                    Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 60,
                                child: ElevatedButton(
                                  onPressed: _reset,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _ringBlue,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: const Text(
                                    'RESET',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: SizedBox(
                                height: 60,
                                child: OutlinedButton(
                                  onPressed:
                                      _lastRunVideoPath == null || _hasSavedCurrentRun
                                          ? null
                                          : _openVideoReview,
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(
                                      color: Colors.white,
                                      width: 2,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: const Text(
                                    'REVIEW',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          height: 60,
                          child: OutlinedButton(
                            onPressed: _hasSavedCurrentRun ? null : _saveRun,
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(
                                color: Colors.white,
                                width: 2,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text(
                              'SAVE',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 60,
                            child: ElevatedButton(
                              onPressed: _reset,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _ringBlue,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text(
                                'RESET',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                  letterSpacing: 1.1,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SizedBox(
                            height: 60,
                            child: OutlinedButton(
                              onPressed: _hasSavedCurrentRun ? null : _saveRun,
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                  color: Colors.white,
                                  width: 2,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text(
                                'SAVE',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                  letterSpacing: 1.1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
            ),
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [_navy, _navyDeep],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: _runHistory.isEmpty
                    ? const Center(
                        child: Text(
                          'No runs saved yet.',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'RUN HISTORY',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.2,
                                ),
                              ),
                              TextButton(
                                onPressed:
                                    _runHistory.isEmpty ? null : _clearHistory,
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                ),
                                child: const Text(
                                  'CLEAR',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Expanded(
                            child: ListView.separated(
                              itemCount: _runHistory.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final entry = _runHistory[index];
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 14,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _navyDeep,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: _gold.withOpacity(0.6),
                                      width: 1,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            entry.distance,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 18,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            entry.time,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 18,
                                              fontWeight: FontWeight.bold,
                                              fontFamily: 'Courier',
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (entry.timestamp != null) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          _formatTimestamp(entry.timestamp!),
                                          style: TextStyle(
                                            color:
                                                Colors.white.withOpacity(0.65),
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 0.4,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                  ),
              ),
            ),
            _buildSettingsTab(),
          ],
        ),
      ),
    );
  }

}

enum RunMode {
  autoDetection,
  videoReview,
}

class _RunEntry {
  const _RunEntry({
    required this.distance,
    required this.time,
    this.timestamp,
  });

  final String distance;
  final String time;
  final DateTime? timestamp;
}

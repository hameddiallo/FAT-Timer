import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../utils/video_controller_factory.dart';

class PhotoFinishReviewPage extends StatefulWidget {
  const PhotoFinishReviewPage({
    super.key,
    required this.videoPath,
    this.initialPosition,
  });

  final String videoPath;
  final Duration? initialPosition;

  @override
  State<PhotoFinishReviewPage> createState() => _PhotoFinishReviewPageState();
}

class _PhotoFinishReviewPageState extends State<PhotoFinishReviewPage> {
  late final VideoPlayerController _controller;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _dragging = false;
  double _finishLineX = 0.7;

  @override
  void initState() {
    super.initState();
    _controller = createVideoController(widget.videoPath);
    _controller.addListener(_onControllerUpdate);
    _controller.initialize().then((_) {
      if (!mounted) return;
      _duration = _controller.value.duration;
      final initial = widget.initialPosition ?? Duration.zero;
      if (initial > Duration.zero && initial < _duration) {
        _controller.seekTo(initial);
        _position = initial;
      } else {
        _position = _controller.value.position;
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onControllerUpdate)
      ..dispose();
    super.dispose();
  }

  void _onControllerUpdate() {
    if (!_controller.value.isInitialized || _dragging) return;
    final nextPosition = _controller.value.position;
    if (nextPosition != _position) {
      setState(() {
        _position = nextPosition;
      });
    }
  }

  void _seekTo(Duration position) {
    final clamped = position < Duration.zero
        ? Duration.zero
        : (position > _duration ? _duration : position);
    _controller.seekTo(clamped);
    setState(() {
      _position = clamped;
    });
  }

  String _formatTime(Duration duration) {
    final seconds = duration.inMilliseconds / 1000;
    return seconds.toStringAsFixed(3);
  }

  @override
  Widget build(BuildContext context) {
    final initialized = _controller.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('PHOTO FINISH REVIEW'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: initialized
          ? Column(
              children: [
                Expanded(
                  child: Center(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final maxWidth = constraints.maxWidth;
                        final lineLeft =
                            (maxWidth * _finishLineX).clamp(0.0, maxWidth);
                        return Stack(
                          children: [
                            Center(
                              child: AspectRatio(
                                aspectRatio: _controller.value.aspectRatio,
                                child: VideoPlayer(_controller),
                              ),
                            ),
                            Positioned(
                              left: lineLeft - 1,
                              top: 0,
                              bottom: 0,
                              child: Container(
                                width: 2,
                                color: Colors.redAccent,
                              ),
                            ),
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onPanUpdate: (details) {
                                  final dx = details.localPosition.dx;
                                  setState(() {
                                    _finishLineX = (dx / maxWidth)
                                        .clamp(0.0, 1.0);
                                  });
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  decoration: const BoxDecoration(
                    color: Colors.black,
                    border: Border(
                      top: BorderSide(color: Colors.white24),
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        _formatTime(_position),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Slider(
                        min: 0,
                        max: _duration.inMilliseconds.toDouble().clamp(1, 1e9),
                        value:
                            _position.inMilliseconds.toDouble().clamp(0, 1e9),
                        onChangeStart: (_) {
                          setState(() {
                            _dragging = true;
                          });
                        },
                        onChanged: (value) {
                          _seekTo(Duration(milliseconds: value.round()));
                        },
                        onChangeEnd: (_) {
                          setState(() {
                            _dragging = false;
                          });
                        },
                        activeColor: Colors.redAccent,
                        inactiveColor: Colors.white24,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton(
                            onPressed: () => _seekTo(
                              _position - const Duration(milliseconds: 10),
                            ),
                            icon: const Icon(Icons.chevron_left),
                            color: Colors.white,
                          ),
                          IconButton(
                            onPressed: () {
                              if (_controller.value.isPlaying) {
                                _controller.pause();
                              } else {
                                _controller.play();
                              }
                              setState(() {});
                            },
                            icon: Icon(
                              _controller.value.isPlaying
                                  ? Icons.pause
                                  : Icons.play_arrow,
                            ),
                            color: Colors.white,
                          ),
                          IconButton(
                            onPressed: () => _seekTo(
                              _position + const Duration(milliseconds: 10),
                            ),
                            icon: const Icon(Icons.chevron_right),
                            color: Colors.white,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.of(context).pop(_position);
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.redAccent,
                          ),
                          child: const Text(
                            'SAVE TIME',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text(
                          'CANCEL',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
    );
  }
}

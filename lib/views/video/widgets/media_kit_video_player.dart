/// Modern gesture-driven media_kit video player with custom HUD.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../foundation/log.dart';

class MediaKitVideoPlayer extends StatefulWidget {
  const MediaKitVideoPlayer({
    super.key,
    required this.source,
    required this.onFailure,
    this.title = '',
    this.initialPosition = Duration.zero,
    this.isFullscreen = false,
    this.onToggleFullscreen,
    this.onNextEpisode,
    this.qualityLabel,
    this.onOpenQuality,
    this.onOpenEpisodes,
    this.onOpenLines,
    this.onProgress,
    this.onCompleted,
  });

  final String source;
  final VoidCallback onFailure;
  final String title;
  final Duration initialPosition;
  final bool isFullscreen;
  final VoidCallback? onToggleFullscreen;
  final VoidCallback? onNextEpisode;
  final String? qualityLabel;
  final VoidCallback? onOpenQuality;
  final VoidCallback? onOpenEpisodes;
  final VoidCallback? onOpenLines;
  final void Function(Duration position, Duration duration)? onProgress;
  final VoidCallback? onCompleted;

  @override
  State<MediaKitVideoPlayer> createState() => _MediaKitVideoPlayerState();
}

class _MediaKitVideoPlayerState extends State<MediaKitVideoPlayer> {
  static const List<double> _speedOptions = <double>[
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    2.0,
  ];

  Player? _player;
  VideoController? _videoController;
  final List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];

  bool _playing = false;
  bool _buffering = true;
  bool _hasFrame = false;
  bool _reportedError = false;
  bool _showControls = true;
  bool _locked = false;
  bool _longPressBoosting = false;
  bool _completedTriggered = false;
  bool _initialSeekApplied = false;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  Duration _lastReportedPosition = Duration.zero;
  double _playbackRate = 1.0;
  BoxFit _boxFit = BoxFit.contain;

  double? _scrubValueMs;
  Duration? _dragStartPosition;
  double _dragDeltaPx = 0;

  String? _transientNotice;
  Timer? _hideControlsTimer;
  Timer? _noticeTimer;
  int _openGeneration = 0;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  void _initPlayer() {
    try {
      final player = Player(
        configuration: const PlayerConfiguration(
          title: 'JoyComic',
        ),
      );
      final videoController = VideoController(player);
      _player = player;
      _videoController = videoController;

      _subs.addAll(<StreamSubscription<dynamic>>[
        player.stream.playing.listen((value) {
          if (!mounted) return;
          setState(() => _playing = value);
          if (value) {
            _scheduleAutoHide();
          } else {
            _hideControlsTimer?.cancel();
            _emitProgress(force: true);
          }
        }),
        player.stream.buffering.listen((value) {
          if (!mounted) return;
          setState(() => _buffering = value);
        }),
        player.stream.position.listen((value) {
          if (!mounted) return;
          if (_scrubValueMs == null) {
            setState(() => _position = value);
          } else {
            _position = value;
          }
          if (!_hasFrame && value > Duration.zero) {
            setState(() => _hasFrame = true);
          }
          if ((value - _lastReportedPosition).abs() >=
              const Duration(seconds: 5)) {
            _emitProgress();
          }
        }),
        player.stream.duration.listen((value) {
          if (!mounted) return;
          setState(() {
            _duration = value;
            if (value > Duration.zero) _hasFrame = true;
          });
          _applyInitialSeekIfNeeded();
        }),
        player.stream.buffer.listen((value) {
          if (!mounted) return;
          setState(() => _buffer = value);
        }),
        player.stream.completed.listen((completed) {
          if (!mounted || !completed || _completedTriggered) return;
          _completedTriggered = true;
          _emitProgress(force: true);
          widget.onCompleted?.call();
        }),
        player.stream.error.listen((message) {
          if (!mounted || message.trim().isEmpty) return;
          Log.e('media_kit error', error: message);
          _triggerFailure();
        }),
      ]);

      unawaited(_openCurrentSource());
    } catch (error, stackTrace) {
      Log.e(
        'media_kit initialization failed',
        error: error,
        stackTrace: stackTrace,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => _triggerFailure());
    }
  }

  Future<void> _openCurrentSource() async {
    final player = _player;
    if (player == null) return;
    final generation = ++_openGeneration;
    _reportedError = false;
    _completedTriggered = false;
    _initialSeekApplied = false;
    setState(() {
      _buffering = true;
      _hasFrame = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      _buffer = Duration.zero;
      _scrubValueMs = null;
    });
    try {
      await player.open(
        Media(
          widget.source,
          httpHeaders: const <String, String>{'user-agent': 'Mozilla/5.0'},
        ),
        play: true,
      );
      if (!mounted || generation != _openGeneration) return;
      if (_playbackRate != 1.0) {
        await player.setRate(_playbackRate);
      }
      _applyInitialSeekIfNeeded();
      _scheduleAutoHide();
    } catch (error, stackTrace) {
      if (!mounted || generation != _openGeneration) return;
      Log.e('media_kit open failed', error: error, stackTrace: stackTrace);
      _triggerFailure();
    }
  }

  void _applyInitialSeekIfNeeded() {
    if (_initialSeekApplied) return;
    final initial = widget.initialPosition;
    if (initial <= const Duration(seconds: 2)) {
      _initialSeekApplied = true;
      return;
    }
    if (_duration <= Duration.zero) return;
    _initialSeekApplied = true;
    final clamped = initial >= _duration - const Duration(seconds: 5)
        ? Duration.zero
        : initial;
    if (clamped > Duration.zero) {
      unawaited(_player?.seek(clamped));
      _showNotice('已续播至 ${_formatDuration(clamped)}');
    }
  }

  void _triggerFailure() {
    if (_reportedError || !mounted) return;
    _reportedError = true;
    widget.onFailure();
  }

  void _emitProgress({bool force = false}) {
    final callback = widget.onProgress;
    if (callback == null || _duration <= Duration.zero) return;
    if (!force &&
        (_position - _lastReportedPosition).abs() <
            const Duration(seconds: 4)) {
      return;
    }
    _lastReportedPosition = _position;
    callback(_position, _duration);
  }

  @override
  void didUpdateWidget(covariant MediaKitVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _emitProgress(force: true);
      _lastReportedPosition = Duration.zero;
      unawaited(_openCurrentSource());
    }
    if (oldWidget.isFullscreen && !widget.isFullscreen && _locked) {
      setState(() => _locked = false);
    }
  }

  @override
  void dispose() {
    _emitProgress(force: true);
    _hideControlsTimer?.cancel();
    _noticeTimer?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    unawaited(_player?.dispose());
    super.dispose();
  }

  void _scheduleAutoHide() {
    _hideControlsTimer?.cancel();
    if (!_playing || !_showControls) return;
    _hideControlsTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!mounted || !_playing || _scrubValueMs != null) return;
      setState(() => _showControls = false);
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _scheduleAutoHide();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _showNotice(String text) {
    _noticeTimer?.cancel();
    setState(() => _transientNotice = text);
    _noticeTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _transientNotice = null);
    });
  }

  void _seekRelative(Duration delta) {
    final player = _player;
    if (player == null || _duration <= Duration.zero) return;
    final targetMs = (_position.inMilliseconds + delta.inMilliseconds).clamp(
      0,
      _duration.inMilliseconds,
    );
    final target = Duration(milliseconds: targetMs);
    setState(() => _position = target);
    unawaited(player.seek(target));
    final sign = delta.isNegative ? '-' : '+';
    _showNotice('$sign${delta.inSeconds.abs()}s · ${_formatDuration(target)}');
    _scheduleAutoHide();
  }

  void _handleDoubleTap(TapDownDetails details, double width) {
    if (_locked) {
      _toggleControls();
      return;
    }
    if (width <= 0) return;
    final ratio = details.localPosition.dx / width;
    if (ratio < 0.3) {
      _seekRelative(const Duration(seconds: -10));
    } else if (ratio > 0.7) {
      _seekRelative(const Duration(seconds: 10));
    } else {
      _togglePlayPause();
    }
  }

  void _togglePlayPause() {
    final player = _player;
    if (player == null) return;
    unawaited(player.playOrPause());
    _scheduleAutoHide();
  }

  void _startLongPressBoost() {
    if (_locked || _longPressBoosting) return;
    final player = _player;
    if (player == null) return;
    _longPressBoosting = true;
    unawaited(player.setRate(2.0));
    setState(() => _transientNotice = '2.0x 倍速快进中');
  }

  void _endLongPressBoost() {
    if (!_longPressBoosting) return;
    _longPressBoosting = false;
    unawaited(_player?.setRate(_playbackRate));
    if (mounted) setState(() => _transientNotice = null);
  }

  void _setPlaybackRate(double rate) {
    setState(() => _playbackRate = rate);
    unawaited(_player?.setRate(rate));
    _showNotice('${rate}x');
    _scheduleAutoHide();
  }

  void _cycleBoxFit() {
    final next = switch (_boxFit) {
      BoxFit.contain => BoxFit.cover,
      BoxFit.cover => BoxFit.fill,
      _ => BoxFit.contain,
    };
    final label = switch (next) {
      BoxFit.contain => '适应画面',
      BoxFit.cover => '铺满裁剪',
      _ => '拉伸填充',
    };
    setState(() => _boxFit = next);
    _showNotice(label);
    _scheduleAutoHide();
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (_locked || _duration <= Duration.zero) return;
    _dragStartPosition = _position;
    _dragDeltaPx = 0;
    _hideControlsTimer?.cancel();
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details, double width) {
    final startPos = _dragStartPosition;
    if (_locked || startPos == null || _duration <= Duration.zero || width <= 0) {
      return;
    }
    _dragDeltaPx += details.delta.dx;
    final secondsSpan = (_duration.inSeconds.clamp(30, 120)).toDouble();
    final deltaMs = ((_dragDeltaPx / width) * secondsSpan * 1000).round();
    final targetMs = (startPos.inMilliseconds + deltaMs).clamp(
      0,
      _duration.inMilliseconds,
    );
    setState(() {
      _scrubValueMs = targetMs.toDouble();
      _transientNotice =
          '${_formatDuration(Duration(milliseconds: targetMs))} / ${_formatDuration(_duration)}';
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final targetMs = _scrubValueMs?.round();
    _dragStartPosition = null;
    _dragDeltaPx = 0;
    if (targetMs != null) {
      final target = Duration(milliseconds: targetMs);
      setState(() {
        _scrubValueMs = null;
        _position = target;
        _transientNotice = null;
      });
      unawaited(_player?.seek(target));
      _scheduleAutoHide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final videoController = _videoController;
    if (videoController == null) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        TapDownDetails? lastTapDown;
        return ColoredBox(
          color: Colors.black,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleControls,
            onDoubleTapDown: (details) => lastTapDown = details,
            onDoubleTap: () {
              final details = lastTapDown;
              if (details != null) {
                _handleDoubleTap(details, width);
              } else {
                _togglePlayPause();
              }
            },
            onLongPressStart: (_) => _startLongPressBoost(),
            onLongPressEnd: (_) => _endLongPressBoost(),
            onLongPressCancel: _endLongPressBoost,
            onHorizontalDragStart: _onHorizontalDragStart,
            onHorizontalDragUpdate: (details) =>
                _onHorizontalDragUpdate(details, width),
            onHorizontalDragEnd: _onHorizontalDragEnd,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Center(
                  child: Video(
                    controller: videoController,
                    fit: _boxFit,
                    fill: Colors.black,
                    controls: NoVideoControls,
                    wakelock: true,
                  ),
                ),
                if (_buffering || !_hasFrame)
                  const IgnorePointer(
                    child: Center(
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                if (_transientNotice != null)
                  IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Text(
                          _transientNotice!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_showControls) _buildHudOverlay(context),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHudOverlay(BuildContext context) {
    if (_locked) {
      return SafeArea(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Material(
              color: Colors.black.withValues(alpha: 0.6),
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: '解锁屏幕',
                color: Colors.white,
                onPressed: () {
                  setState(() => _locked = false);
                  _scheduleAutoHide();
                },
                icon: const Icon(Icons.lock_outline_rounded),
              ),
            ),
          ),
        ),
      );
    }

    final durationMs = _duration.inMilliseconds.toDouble();
    final safeMax = durationMs > 0 ? durationMs : 1.0;
    final currentMs = (_scrubValueMs ?? _position.inMilliseconds.toDouble())
        .clamp(0.0, safeMax);
    final bufferRatio = durationMs > 0
        ? (_buffer.inMilliseconds / durationMs).clamp(0.0, 1.0)
        : 0.0;
    final accent = Theme.of(context).colorScheme.primary;

    return Stack(
      children: <Widget>[
        // Top gradient + fullscreen bar
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(
              widget.isFullscreen ? 16 : 8,
              widget.isFullscreen ? 12 : 6,
              12,
              18,
            ),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[Color(0xB8000000), Colors.transparent],
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Row(
                children: <Widget>[
                  if (widget.isFullscreen && widget.onToggleFullscreen != null)
                    IconButton(
                      color: Colors.white,
                      tooltip: '退出全屏',
                      onPressed: widget.onToggleFullscreen,
                      icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
                    ),
                  if (widget.title.isNotEmpty)
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (widget.isFullscreen && widget.onOpenLines != null)
                    TextButton(
                      onPressed: widget.onOpenLines,
                      child: const Text(
                        '线路',
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                  if (widget.isFullscreen && widget.onOpenEpisodes != null)
                    TextButton(
                      onPressed: widget.onOpenEpisodes,
                      child: const Text(
                        '选集',
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                  if (widget.isFullscreen)
                    IconButton(
                      color: Colors.white,
                      tooltip: '锁定屏幕',
                      onPressed: () => setState(() => _locked = true),
                      icon: const Icon(Icons.lock_open_rounded, size: 20),
                    ),
                ],
              ),
            ),
          ),
        ),
        // Bottom gradient + slider & actions
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(
              10,
              20,
              10,
              widget.isFullscreen ? 12 : 6,
            ),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: <Color>[Color(0xCC000000), Colors.transparent],
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: bufferRatio,
                            minHeight: 3,
                            backgroundColor: Colors.white.withValues(alpha: 0.22),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Colors.white.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                          activeTrackColor: accent,
                          inactiveTrackColor: Colors.transparent,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          value: currentMs,
                          min: 0,
                          max: safeMax,
                          onChangeStart: (val) {
                            _hideControlsTimer?.cancel();
                            setState(() => _scrubValueMs = val);
                          },
                          onChanged: (val) {
                            setState(() => _scrubValueMs = val);
                          },
                          onChangeEnd: (val) {
                            final target = Duration(milliseconds: val.round());
                            setState(() {
                              _scrubValueMs = null;
                              _position = target;
                            });
                            unawaited(_player?.seek(target));
                            _scheduleAutoHide();
                          },
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: <Widget>[
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        color: Colors.white,
                        tooltip: _playing ? '暂停' : '播放',
                        onPressed: _togglePlayPause,
                        icon: Icon(
                          _playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                      ),
                      if (widget.onNextEpisode != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          color: Colors.white,
                          tooltip: '下一集',
                          onPressed: widget.onNextEpisode,
                          icon: const Icon(Icons.skip_next_rounded),
                        ),
                      Text(
                        '${_formatDuration(_scrubValueMs != null ? Duration(milliseconds: _scrubValueMs!.round()) : _position)} / ${_formatDuration(_duration)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                      const Spacer(),
                      PopupMenuButton<double>(
                        tooltip: '倍速',
                        onSelected: _setPlaybackRate,
                        itemBuilder: (_) => _speedOptions
                            .map(
                              (rate) => PopupMenuItem<double>(
                                value: rate,
                                child: Text(
                                  '${rate}x',
                                  style: TextStyle(
                                    fontWeight: rate == _playbackRate
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Text(
                            _playbackRate == 1.0 ? '倍速' : '${_playbackRate}x',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      if (widget.onOpenQuality != null)
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: widget.onOpenQuality,
                          child: Text(
                            widget.qualityLabel ?? '清晰度',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        color: Colors.white,
                        tooltip: '画面比例',
                        onPressed: _cycleBoxFit,
                        icon: const Icon(Icons.aspect_ratio_rounded, size: 19),
                      ),
                      if (widget.onToggleFullscreen != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          color: Colors.white,
                          tooltip: widget.isFullscreen ? '退出全屏' : '全屏',
                          onPressed: widget.onToggleFullscreen,
                          icon: Icon(
                            widget.isFullscreen
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _formatDuration(Duration duration) {
    if (duration <= Duration.zero) return '00:00';
    final totalSeconds = duration.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    String twoDigits(int v) => v.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${twoDigits(minutes)}:${twoDigits(seconds)}';
    }
    return '${twoDigits(minutes)}:${twoDigits(seconds)}';
  }
}

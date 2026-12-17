import 'dart:async';

import 'package:flutter/material.dart';

import 'native_player.dart';
import 'native_player_value.dart';

/// Ready-made controls for a [NativePlayer]: play / pause, skip back and
/// forward, a seek bar with the loaded range, the time, and a
/// picture-in-picture button.
///
/// A tap shows or hides them; they hide on their own while the video plays.
/// `NativePlayerView(controls: true)` draws them over the picture. They use
/// Material icons, so the app needs `uses-material-design: true`.
class NativePlayerControls extends StatefulWidget {
  /// Creates controls for [player].
  const NativePlayerControls({
    super.key,
    required this.player,
    this.skipDuration = const Duration(seconds: 10),
    this.autoHideAfter = const Duration(seconds: 3),
    this.showPictureInPictureButton = true,
    this.color = const Color(0xFFFFFFFF),
    this.accentColor = const Color(0xFFFFFFFF),
  });

  /// The player that is controlled.
  final NativePlayer player;

  /// How far the skip buttons move.
  final Duration skipDuration;

  /// How long the controls stay visible while the video plays.
  final Duration autoHideAfter;

  /// Whether the picture-in-picture button is shown when the player allows
  /// picture-in-picture and the device supports it.
  final bool showPictureInPictureButton;

  /// The color of icons and text.
  final Color color;

  /// The color of the played part of the seek bar.
  final Color accentColor;

  @override
  State<NativePlayerControls> createState() => _NativePlayerControlsState();
}

class _NativePlayerControlsState extends State<NativePlayerControls> {
  bool _visible = true;
  Timer? _hideTimer;

  /// Where the thumb is while the seek bar is dragged.
  Duration? _scrub;

  NativePlayer get _player => widget.player;

  @override
  void initState() {
    super.initState();
    _player.addListener(_onValue);
    _scheduleHide();
  }

  @override
  void didUpdateWidget(NativePlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player, _player)) {
      oldWidget.player.removeListener(_onValue);
      _player.addListener(_onValue);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _player.removeListener(_onValue);
    super.dispose();
  }

  bool _wasPlaying = false;

  void _onValue() {
    final playing = _player.value.isPlaying;
    if (playing != _wasPlaying) {
      _wasPlaying = playing;
      if (playing) {
        _scheduleHide();
      } else {
        _hideTimer?.cancel();
        _visible = true;
      }
    }
    if (mounted) setState(() {});
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_player.value.isPlaying || _scrub != null) return;
    _hideTimer = Timer(widget.autoHideAfter, () {
      if (mounted) setState(() => _visible = false);
    });
  }

  void _show() {
    setState(() => _visible = true);
    _scheduleHide();
  }

  void _toggle() {
    if (_visible && _player.value.isPlaying) {
      _hideTimer?.cancel();
      setState(() => _visible = false);
    } else {
      _show();
    }
  }

  void _act(VoidCallback action) {
    action();
    _show();
  }

  @override
  Widget build(BuildContext context) {
    final value = _player.value;
    // The system draws its own controls in the picture-in-picture window.
    if (value.isInPictureInPicture) return const SizedBox.shrink();

    final shown = _visible || !value.isPlaying || value.hasError;
    final waiting =
        value.status == NativePlayerStatus.loading ||
        (value.isBuffering && value.isPlaying);

    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (waiting && !shown) Center(child: _Spinner(color: widget.color)),
            AnimatedOpacity(
              opacity: shown ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(
                ignoring: !shown,
                child: DecoratedBox(
                  decoration: const BoxDecoration(color: Color(0x66000000)),
                  child: _buildChrome(value, waiting: waiting),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChrome(NativePlayerValue value, {required bool waiting}) {
    final color = widget.color;
    final canSeek = value.duration > Duration.zero && !value.isLive;
    final position = _scrub ?? value.position;

    final Widget center;
    if (value.hasError) {
      center = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, color: color, size: 36),
          if (_player.media != null)
            IconButton(
              onPressed: () => _act(_player.retry),
              iconSize: 32,
              color: color,
              icon: const Icon(Icons.refresh),
            ),
        ],
      );
    } else {
      center = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canSeek)
            IconButton(
              onPressed: () => _act(() => _player.seekBy(-widget.skipDuration)),
              iconSize: 32,
              color: color,
              icon: Icon(_replayIcon(widget.skipDuration)),
            ),
          const SizedBox(width: 20),
          SizedBox.square(
            dimension: 64,
            child: waiting
                ? Center(child: _Spinner(color: color))
                : IconButton(
                    onPressed: () => _act(_player.playOrPause),
                    iconSize: 48,
                    color: color,
                    icon: Icon(
                      value.isCompleted
                          ? Icons.replay
                          : value.isPlaying
                          ? Icons.pause
                          : Icons.play_arrow,
                    ),
                  ),
          ),
          const SizedBox(width: 20),
          if (canSeek)
            IconButton(
              onPressed: () => _act(() => _player.seekBy(widget.skipDuration)),
              iconSize: 32,
              color: color,
              icon: Icon(_forwardIcon(widget.skipDuration)),
            ),
        ],
      );
    }

    final showPip =
        widget.showPictureInPictureButton &&
        value.pictureInPicture &&
        value.isPictureInPictureAvailable;
    final style = TextStyle(
      color: color,
      fontSize: 12,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Center(child: center),
        Positioned(
          left: 12,
          right: 4,
          bottom: 4,
          child: Row(
            children: [
              Text(
                value.isLive
                    ? 'LIVE'
                    : '${_clock(position)} / ${_clock(value.duration)}',
                style: style,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: canSeek
                    ? _SeekBar(
                        position: position,
                        duration: value.duration,
                        buffered: value.buffered,
                        color: color,
                        accentColor: widget.accentColor,
                        onScrub: (target) {
                          _hideTimer?.cancel();
                          setState(() => _scrub = target);
                        },
                        onScrubEnd: () {
                          final target = _scrub;
                          setState(() => _scrub = null);
                          if (target != null) _player.seek(target);
                          _scheduleHide();
                        },
                      )
                    : const SizedBox(height: 40),
              ),
              if (showPip)
                IconButton(
                  onPressed: _player.enterPictureInPicture,
                  iconSize: 22,
                  color: color,
                  icon: const Icon(Icons.picture_in_picture_alt),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ],
    );
  }

  static IconData _replayIcon(Duration skip) => switch (skip.inSeconds) {
    5 => Icons.replay_5,
    10 => Icons.replay_10,
    30 => Icons.replay_30,
    _ => Icons.fast_rewind,
  };

  static IconData _forwardIcon(Duration skip) => switch (skip.inSeconds) {
    5 => Icons.forward_5,
    10 => Icons.forward_10,
    30 => Icons.forward_30,
    _ => Icons.fast_forward,
  };

  /// `m:ss`, or `h:mm:ss` from one hour.
  static String _clock(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = (total % 60).toString().padLeft(2, '0');
    if (hours == 0) return '$minutes:$seconds';
    return '$hours:${minutes.toString().padLeft(2, '0')}:$seconds';
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 36,
    child: CircularProgressIndicator(strokeWidth: 3, color: color),
  );
}

/// A seek bar that also shows how far the media is loaded.
class _SeekBar extends StatelessWidget {
  const _SeekBar({
    required this.position,
    required this.duration,
    required this.buffered,
    required this.color,
    required this.accentColor,
    required this.onScrub,
    required this.onScrubEnd,
  });

  final Duration position;
  final Duration duration;
  final Duration buffered;
  final Color color;
  final Color accentColor;
  final ValueChanged<Duration> onScrub;
  final VoidCallback onScrubEnd;

  static const double _thumbRadius = 6;

  double _fraction(Duration d) => duration <= Duration.zero
      ? 0
      : (d.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final track = constraints.maxWidth - _thumbRadius * 2;

        void scrubTo(double dx) {
          if (track <= 0) return;
          final fraction = ((dx - _thumbRadius) / track).clamp(0.0, 1.0);
          onScrub(duration * fraction);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => scrubTo(d.localPosition.dx),
          onTapUp: (_) => onScrubEnd(),
          onTapCancel: onScrubEnd,
          onHorizontalDragStart: (d) => scrubTo(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => scrubTo(d.localPosition.dx),
          onHorizontalDragEnd: (_) => onScrubEnd(),
          onHorizontalDragCancel: onScrubEnd,
          child: SizedBox(
            height: 40,
            child: CustomPaint(
              painter: _SeekBarPainter(
                played: _fraction(position),
                loaded: _fraction(buffered),
                color: color,
                accentColor: accentColor,
                thumbRadius: _thumbRadius,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SeekBarPainter extends CustomPainter {
  const _SeekBarPainter({
    required this.played,
    required this.loaded,
    required this.color,
    required this.accentColor,
    required this.thumbRadius,
  });

  final double played;
  final double loaded;
  final Color color;
  final Color accentColor;
  final double thumbRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final start = thumbRadius;
    final width = size.width - thumbRadius * 2;
    if (width <= 0) return;
    final paint = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    void line(double to, Color color) => canvas.drawLine(
      Offset(start, y),
      Offset(start + width * to, y),
      paint..color = color,
    );

    line(1, color.withValues(alpha: 0.25));
    if (loaded > 0) line(loaded, color.withValues(alpha: 0.45));
    if (played > 0) line(played, accentColor);
    canvas.drawCircle(
      Offset(start + width * played, y),
      thumbRadius,
      Paint()..color = accentColor,
    );
  }

  @override
  bool shouldRepaint(_SeekBarPainter old) =>
      old.played != played ||
      old.loaded != loaded ||
      old.color != color ||
      old.accentColor != accentColor;
}

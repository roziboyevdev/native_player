import 'dart:async';

// Flutter marks this library deprecated in favour of package:material_ui.
// It stays on purpose: almost every app still builds on it, and the widgets
// of material_ui are other classes (Theme, Material, MaterialLocalizations),
// so the controls would not find an app's theme or localizations. Moving
// over follows once apps have.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'native_player.dart';
import 'native_player_seek_bar.dart';
import 'native_player_subtitles.dart';
import 'native_player_value.dart';

/// Controls for a feed of short videos (reels, shorts, stories): nothing on
/// the picture but the video itself.
///
/// * a tap pauses and plays; a play sign stays in the middle while paused;
/// * holding a finger on the picture plays faster ([holdSpeed]) until it is
///   lifted;
/// * a double tap calls [onDoubleTap] (a like) and pops a heart where it
///   was;
/// * a thin progress line along the bottom edge (above the home indicator
///   when the picture fills the screen), which can be dragged;
/// * a spinner while the video waits for data, and a retry button when it
///   fails.
///
/// ```dart
/// final player = NativePlayer()..setLooping(true);
///
/// Stack(
///   fit: StackFit.expand,
///   children: [
///     // Contained by default; `fit: BoxFit.cover` fills the screen.
///     NativePlayerView(player: player),
///     NativePlayerReelControls(
///       player: player,
///       onDoubleTap: (_) => like(video),
///     ),
///     // Your own buttons, caption, avatar… over it.
///   ],
/// );
/// ```
///
/// Everything can be switched off: with [holdSpeed] null, no [onDoubleTap]
/// and [showProgress] off, a tap that plays and pauses is all there is.
class NativePlayerReelControls extends StatefulWidget {
  /// Creates reel controls for [player].
  const NativePlayerReelControls({
    super.key,
    required this.player,
    this.onTap,
    this.onDoubleTap,
    this.doubleTapIcon = Icons.favorite,
    this.doubleTapColor = const Color(0xFFFF3040),
    this.holdSpeed = 2,
    this.showProgress = true,
    this.seekable = true,
    this.progressStyle = const NativePlayerSeekBarStyle(
      playedColor: Color(0xFFFFFFFF),
      bufferedColor: Color(0x4DFFFFFF),
      trackColor: Color(0x33FFFFFF),
      idleThickness: 2,
      activeThickness: 4,
      activeThumbRadius: 7,
    ),
    this.showSubtitles = true,
    this.subtitleStyle,
    this.color = const Color(0xFFFFFFFF),
    this.playIconBuilder,
  });

  /// The player that is controlled.
  final NativePlayer player;

  /// Called on a tap instead of playing or pausing.
  final VoidCallback? onTap;

  /// Called on a double tap, with where it was: the moment to like the
  /// video. Without it a tap plays and pauses at once, with no wait for a
  /// second one.
  final ValueChanged<Offset>? onDoubleTap;

  /// What pops up where the picture was double tapped. Null for nothing.
  final IconData? doubleTapIcon;

  /// The color of [doubleTapIcon].
  final Color doubleTapColor;

  /// How fast the video plays while a finger rests on it. Null to switch
  /// it off.
  final double? holdSpeed;

  /// Whether the progress line is shown along the bottom edge.
  final bool showProgress;

  /// Whether the progress line can be dragged to move in the video.
  final bool seekable;

  /// How the progress line looks.
  final NativePlayerSeekBarStyle progressStyle;

  /// Whether the subtitles that are turned on are drawn.
  final bool showSubtitles;

  /// How the text of the subtitles looks.
  final TextStyle? subtitleStyle;

  /// The color of the play sign, the spinner and the hints.
  final Color color;

  /// Draws the sign shown while the video is paused, instead of the bundled
  /// one.
  final WidgetBuilder? playIconBuilder;

  @override
  State<NativePlayerReelControls> createState() =>
      _NativePlayerReelControlsState();
}

class _NativePlayerReelControlsState extends State<NativePlayerReelControls> {
  static const _doubleTapWindow = Duration(milliseconds: 300);
  static const _heartLife = Duration(milliseconds: 800);

  /// A tap that waits to see whether a second one follows.
  Timer? _pendingTap;

  /// The speed before the finger came down, while it rests.
  double? _speedBeforeHold;

  /// Where the hearts are, and a key for each so it animates on its own.
  final List<(int, Offset)> _hearts = [];
  int _heartId = 0;

  bool _scrubbing = false;

  NativePlayer get _player => widget.player;

  @override
  void initState() {
    super.initState();
    _player.addListener(_onValue);
  }

  @override
  void didUpdateWidget(NativePlayerReelControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player, _player)) {
      oldWidget.player.removeListener(_onValue);
      _player.addListener(_onValue);
    }
  }

  @override
  void dispose() {
    _pendingTap?.cancel();
    _player.removeListener(_onValue);
    super.dispose();
  }

  void _onValue() {
    if (mounted) setState(() {});
  }

  void _tap() {
    final custom = widget.onTap;
    if (custom != null) return custom();
    final value = _player.value;
    if (value.isCompleted) {
      _player.seek(Duration.zero);
      _player.play();
    } else {
      _player.playOrPause();
    }
  }

  void _onTapUp(TapUpDetails details) {
    if (widget.onDoubleTap == null) return _tap();
    final pending = _pendingTap;
    if (pending != null && pending.isActive) {
      pending.cancel();
      _pendingTap = null;
      _doubleTap(details.localPosition);
    } else {
      _pendingTap = Timer(_doubleTapWindow, () {
        _pendingTap = null;
        if (mounted) _tap();
      });
    }
  }

  void _doubleTap(Offset at) {
    widget.onDoubleTap?.call(at);
    if (widget.doubleTapIcon == null) return;
    final id = _heartId++;
    setState(() => _hearts.add((id, at)));
    Timer(_heartLife, () {
      if (mounted) setState(() => _hearts.removeWhere((h) => h.$1 == id));
    });
  }

  void _holdStart() {
    final speed = widget.holdSpeed;
    final value = _player.value;
    if (speed == null || !value.isPlaying || value.isLive) return;
    _pendingTap?.cancel();
    _pendingTap = null;
    _speedBeforeHold = value.speed;
    _player.setSpeed(speed);
    setState(() {});
  }

  void _holdEnd() {
    final before = _speedBeforeHold;
    if (before == null) return;
    _speedBeforeHold = null;
    _player.setSpeed(before);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final value = _player.value;
    // The system draws its own controls in the picture-in-picture window.
    if (value.isInPictureInPicture) return const SizedBox.shrink();

    final holding = _speedBeforeHold != null;
    final waiting =
        value.status == NativePlayerStatus.loading ||
        (value.isBuffering && value.isPlaying);
    final paused =
        !value.isPlaying &&
        !waiting &&
        !value.hasError &&
        value.status != NativePlayerStatus.idle;
    final progress =
        widget.showProgress && value.duration > Duration.zero && !value.isLive;
    final barHeight = widget.progressStyle.height;
    // Above the home indicator of a page that fills the screen; on the edge
    // of a picture that does not reach the bottom of it.
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _onTapUp,
        onLongPressStart: widget.holdSpeed == null ? null : (_) => _holdStart(),
        onLongPressEnd: widget.holdSpeed == null ? null : (_) => _holdEnd(),
        onLongPressCancel: widget.holdSpeed == null ? null : _holdEnd,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.showSubtitles && !_scrubbing)
              NativePlayerSubtitles(
                player: _player,
                style: widget.subtitleStyle,
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  bottom + (progress ? barHeight : 0) + 16,
                ),
              ),
            if (value.hasError)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline, color: widget.color, size: 40),
                    if (_player.media != null)
                      IconButton(
                        icon: Icon(Icons.refresh, color: widget.color),
                        iconSize: 32,
                        onPressed: _player.retry,
                      ),
                  ],
                ),
              )
            else
              IgnorePointer(
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween(begin: 1.3, end: 1.0).animate(animation),
                        child: child,
                      ),
                    ),
                    child: waiting
                        ? SizedBox.square(
                            key: const ValueKey('waiting'),
                            dimension: 36,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: widget.color.withValues(alpha: 0.85),
                            ),
                          )
                        : paused
                        ? KeyedSubtree(
                            key: const ValueKey('paused'),
                            child:
                                widget.playIconBuilder?.call(context) ??
                                Icon(
                                  value.isCompleted
                                      ? Icons.replay
                                      : Icons.play_arrow_rounded,
                                  size: 72,
                                  color: widget.color.withValues(alpha: 0.85),
                                  shadows: const [
                                    Shadow(
                                      color: Color(0x66000000),
                                      blurRadius: 12,
                                    ),
                                  ],
                                ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            if (holding)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 16,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        color: Color(0x80000000),
                        borderRadius: BorderRadius.all(Radius.circular(16)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            Text(
                              '${_speedName(widget.holdSpeed!)}×',
                              style: TextStyle(
                                color: widget.color,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Icon(
                              Icons.fast_forward_rounded,
                              size: 16,
                              color: widget.color,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            for (final (id, at) in _hearts)
              Positioned(
                key: ValueKey(id),
                left: at.dx - 48,
                top: at.dy - 48,
                child: IgnorePointer(
                  child: _Heart(
                    icon: widget.doubleTapIcon!,
                    color: widget.doubleTapColor,
                    life: _heartLife,
                  ),
                ),
              ),
            if (progress)
              Positioned(
                left: 0,
                right: 0,
                bottom: bottom,
                height: barHeight,
                child: IgnorePointer(
                  ignoring: !widget.seekable,
                  child: NativePlayerSeekBar(
                    player: _player,
                    chapters: const [],
                    style: widget.progressStyle,
                    showThumb: false,
                    alignToBottom: true,
                    onScrubStart: () => setState(() => _scrubbing = true),
                    onScrubEnd: (_) => setState(() => _scrubbing = false),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _speedName(double speed) =>
      '${speed == speed.roundToDouble() ? speed.toInt() : speed}';
}

/// A heart that grows, tilts a little and fades where the picture was
/// double tapped.
class _Heart extends StatelessWidget {
  const _Heart({required this.icon, required this.color, required this.life});

  final IconData icon;
  final Color color;
  final Duration life;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: life,
    builder: (context, t, child) {
      final grow = Curves.elasticOut.transform((t * 2).clamp(0.0, 1.0));
      final fade = t < 0.6 ? 1.0 : 1 - (t - 0.6) / 0.4;
      return Opacity(
        opacity: fade.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, -24 * t),
          child: Transform.rotate(
            angle: -0.2,
            child: Transform.scale(scale: 0.4 + 0.6 * grow, child: child),
          ),
        ),
      );
    },
    child: Icon(
      icon,
      size: 96,
      color: color,
      shadows: const [Shadow(color: Color(0x40000000), blurRadius: 16)],
    ),
  );
}

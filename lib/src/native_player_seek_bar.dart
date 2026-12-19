import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
// Flutter marks this library deprecated in favour of package:material_ui.
// It stays on purpose: almost every app still builds on it, and the widgets
// of material_ui are other classes (Theme, Material, MaterialLocalizations),
// so the controls would not find an app's theme or localizations. Moving
// over follows once apps have.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'native_player.dart';
import 'native_player_tracks.dart';

/// How a [NativePlayerSeekBar] looks.
///
/// ```dart
/// NativePlayerSeekBarStyle(
///   playedColor: Colors.amber,
///   thumbColor: Colors.white,
///   thickness: 4,
///   barRadius: 2,
/// )
/// ```
@immutable
class NativePlayerSeekBarStyle {
  /// Creates a style. Everything left out looks as the big video apps do it.
  const NativePlayerSeekBarStyle({
    this.playedColor = const Color(0xFFFF0033),
    this.bufferedColor = const Color(0x73FFFFFF),
    this.trackColor = const Color(0x4DFFFFFF),
    this.thumbColor,
    this.idleThickness = 2,
    this.thickness = 3,
    this.activeThickness = 5,
    this.thumbRadius = 6,
    this.activeThumbRadius = 9,
    this.chapterGap = 2,
    this.barRadius = 0,
    this.height = 24,
  });

  /// The part that has been played.
  final Color playedColor;

  /// The part that is loaded ahead.
  final Color bufferedColor;

  /// The rest of the bar.
  final Color trackColor;

  /// The thumb. Without it, [playedColor].
  final Color? thumbColor;

  /// How thick the bar is without its thumb (`showThumb: false`): the line
  /// that the controls leave while they are hidden.
  final double idleThickness;

  /// How thick the bar is.
  final double thickness;

  /// How thick the bar is while it is dragged.
  final double activeThickness;

  /// The radius of the thumb. Zero for a bar without one.
  final double thumbRadius;

  /// The radius of the thumb while it is dragged.
  final double activeThumbRadius;

  /// The space left open where a chapter begins.
  final double chapterGap;

  /// How round the ends of the bar and of its chapters are.
  final double barRadius;

  /// How tall the strip is that takes the touches. The bar is drawn inside
  /// it.
  final double height;

  /// A copy of this style with the given fields replaced.
  NativePlayerSeekBarStyle copyWith({
    Color? playedColor,
    Color? bufferedColor,
    Color? trackColor,
    Color? thumbColor,
    double? idleThickness,
    double? thickness,
    double? activeThickness,
    double? thumbRadius,
    double? activeThumbRadius,
    double? chapterGap,
    double? barRadius,
    double? height,
  }) => NativePlayerSeekBarStyle(
    playedColor: playedColor ?? this.playedColor,
    bufferedColor: bufferedColor ?? this.bufferedColor,
    trackColor: trackColor ?? this.trackColor,
    thumbColor: thumbColor ?? this.thumbColor,
    idleThickness: idleThickness ?? this.idleThickness,
    thickness: thickness ?? this.thickness,
    activeThickness: activeThickness ?? this.activeThickness,
    thumbRadius: thumbRadius ?? this.thumbRadius,
    activeThumbRadius: activeThumbRadius ?? this.activeThumbRadius,
    chapterGap: chapterGap ?? this.chapterGap,
    barRadius: barRadius ?? this.barRadius,
    height: height ?? this.height,
  );

  @override
  bool operator ==(Object other) =>
      other is NativePlayerSeekBarStyle &&
      other.playedColor == playedColor &&
      other.bufferedColor == bufferedColor &&
      other.trackColor == trackColor &&
      other.thumbColor == thumbColor &&
      other.idleThickness == idleThickness &&
      other.thickness == thickness &&
      other.activeThickness == activeThickness &&
      other.thumbRadius == thumbRadius &&
      other.activeThumbRadius == activeThumbRadius &&
      other.chapterGap == chapterGap &&
      other.barRadius == barRadius &&
      other.height == height;

  @override
  int get hashCode => Object.hash(
    playedColor,
    bufferedColor,
    trackColor,
    thumbColor,
    idleThickness,
    thickness,
    activeThickness,
    thumbRadius,
    activeThumbRadius,
    chapterGap,
    barRadius,
    height,
  );
}

/// What `NativePlayerControls.seekBarBuilder` is given to draw a seek bar
/// of its own with.
@immutable
class NativePlayerSeekBarDetails {
  /// Creates the details of a seek bar.
  const NativePlayerSeekBarDetails({
    required this.player,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.chapters,
    required this.isScrubbing,
    required this.controlsVisible,
    required this.isFullscreen,
    required this.scrub,
    required this.scrubEnd,
  });

  /// The player.
  final NativePlayer player;

  /// Where the thumb is: where the bar is dragged to, else where the media
  /// is.
  final Duration position;

  /// How long the media is.
  final Duration duration;

  /// How far the media is loaded.
  final Duration buffered;

  /// The parts of the media, in order.
  final List<NativePlayerChapter> chapters;

  /// Whether the bar is being dragged.
  final bool isScrubbing;

  /// Whether the rest of the controls is on screen. Outside full screen the
  /// bar is asked for while they are hidden too, to stay as a thin line.
  final bool controlsVisible;

  /// Whether this is the full-screen page.
  final bool isFullscreen;

  /// Call while your bar is dragged: the controls step aside and show the
  /// time (and chapter) under the finger. Nothing is played from there yet.
  final ValueChanged<Duration> scrub;

  /// Call when the drag ends: the player moves to where [scrub] left off.
  final VoidCallback scrubEnd;

  /// [position] as a part of [duration], from 0 to 1.
  double get progress => duration <= Duration.zero
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
}

/// Draws a seek bar from [NativePlayerSeekBarDetails].
typedef NativePlayerSeekBarBuilder = Widget Function(
  BuildContext context,
  NativePlayerSeekBarDetails details,
);

/// A seek bar for a [NativePlayer]: what is played, what is loaded, where
/// the chapters begin, and a thumb to drag.
///
/// It works on its own, wherever you put it: under the picture, in a mini
/// player, in your own controls.
///
/// ```dart
/// NativePlayerSeekBar(
///   player: player,
///   style: const NativePlayerSeekBarStyle(playedColor: Colors.amber),
/// )
/// ```
///
/// Nothing is drawn for a live stream or while the length is unknown.
class NativePlayerSeekBar extends StatefulWidget {
  /// Creates a seek bar for [player].
  const NativePlayerSeekBar({
    super.key,
    required this.player,
    this.style = const NativePlayerSeekBarStyle(),
    this.chapters,
    this.showThumb = true,
    this.alignToBottom = false,
    this.onScrubStart,
    this.onScrub,
    this.onScrubEnd,
  });

  /// The player that is moved.
  final NativePlayer player;

  /// How the bar looks.
  final NativePlayerSeekBarStyle style;

  /// Where the bar is split. Without it, the chapters of the media
  /// (`player.value.chapters`); an empty list for a bar in one piece.
  final List<NativePlayerChapter>? chapters;

  /// Whether the thumb is drawn. Without it the bar is a thin line
  /// ([NativePlayerSeekBarStyle.idleThickness]) that can still be dragged.
  final bool showThumb;

  /// Whether the bar is drawn along the bottom of its strip instead of
  /// through the middle: for a bar that lies on the edge of the picture.
  final bool alignToBottom;

  /// Called when a drag begins.
  final VoidCallback? onScrubStart;

  /// Called while the bar is dragged, with where the thumb is.
  final ValueChanged<Duration>? onScrub;

  /// Called when the drag ends, after the player was told to move there.
  final ValueChanged<Duration>? onScrubEnd;

  @override
  State<NativePlayerSeekBar> createState() => _NativePlayerSeekBarState();
}

class _NativePlayerSeekBarState extends State<NativePlayerSeekBar> {
  /// Where the thumb is while the bar is dragged.
  Duration? _scrub;

  void _scrubTo(Duration target) {
    if (_scrub == null) widget.onScrubStart?.call();
    setState(() => _scrub = target);
    widget.onScrub?.call(target);
  }

  void _end() {
    final target = _scrub;
    if (target == null) return;
    setState(() => _scrub = null);
    widget.player.seek(target);
    widget.onScrubEnd?.call(target);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.player,
    builder: (context, value, _) {
      final style = widget.style;
      if (value.duration <= Duration.zero || value.isLive) {
        return SizedBox(height: style.height);
      }
      final position = _scrub ?? value.position;
      return Semantics(
        slider: true,
        value: _spoken(position),
        increasedValue: _spoken(_stepped(position, value.duration, 10)),
        decreasedValue: _spoken(_stepped(position, value.duration, -10)),
        onIncrease: () => widget.player.seekBy(const Duration(seconds: 10)),
        onDecrease: () => widget.player.seekBy(const Duration(seconds: -10)),
        child: SizedBox(
          height: style.height,
          child: NativePlayerSeekBarTrack(
            position: position,
            duration: value.duration,
            buffered: value.buffered,
            chapters: widget.chapters ?? value.chapters,
            style: style,
            alignToBottom: widget.alignToBottom,
            emphasis: _scrub != null
                ? 2
                : widget.showThumb
                ? 1
                : 0,
            onScrub: _scrubTo,
            onScrubEnd: _end,
          ),
        ),
      );
    },
  );

  static Duration _stepped(Duration from, Duration length, int seconds) {
    final to = from + Duration(seconds: seconds);
    return to < Duration.zero
        ? Duration.zero
        : to > length
        ? length
        : to;
  }

  static String _spoken(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '${total ~/ 60}:$seconds';
  }
}

/// The bar of a [NativePlayerSeekBar] without a player behind it: it draws
/// what it is given and reports where it is dragged. For a seek bar that is
/// driven by something else than a [NativePlayer]'s own value.
class NativePlayerSeekBarTrack extends StatelessWidget {
  /// Creates a bar.
  const NativePlayerSeekBarTrack({
    super.key,
    required this.position,
    required this.duration,
    this.buffered = Duration.zero,
    this.chapters = const [],
    this.style = const NativePlayerSeekBarStyle(),
    this.alignToBottom = false,
    this.emphasis = 1,
    required this.onScrub,
    required this.onScrubEnd,
  });

  /// Where the thumb is.
  final Duration position;

  /// How long the media is.
  final Duration duration;

  /// How far the media is loaded.
  final Duration buffered;

  /// Where the bar is split.
  final List<NativePlayerChapter> chapters;

  /// How the bar looks.
  final NativePlayerSeekBarStyle style;

  /// Whether the bar is drawn along the bottom of its strip.
  final bool alignToBottom;

  /// 0: a thin line. 1: a bar with a thumb. 2: thick, with a large thumb,
  /// as while it is dragged. Changes are animated.
  final double emphasis;

  /// Called with where the bar is touched or dragged to.
  final ValueChanged<Duration> onScrub;

  /// Called when the finger is lifted.
  final VoidCallback onScrubEnd;

  double _fraction(Duration d) => duration <= Duration.zero
      ? 0
      : (d.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        void scrubTo(double dx) {
          if (width <= 0) return;
          onScrub(duration * (dx / width).clamp(0.0, 1.0));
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
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: emphasis),
            duration: const Duration(milliseconds: 120),
            builder: (context, emphasis, _) => CustomPaint(
              size: Size.infinite,
              painter: _SeekBarPainter(
                played: _fraction(position),
                loaded: _fraction(buffered),
                breaks: [
                  for (final chapter in chapters)
                    if (chapter.start > Duration.zero &&
                        chapter.start < duration)
                      _fraction(chapter.start),
                ],
                style: style,
                alignToBottom: alignToBottom,
                emphasis: emphasis,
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
    required this.breaks,
    required this.style,
    required this.alignToBottom,
    required this.emphasis,
  });

  final double played;
  final double loaded;

  /// Where chapters begin, as fractions of the bar, in order.
  final List<double> breaks;
  final NativePlayerSeekBarStyle style;
  final bool alignToBottom;
  final double emphasis;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    if (width <= 0) return;
    final grow = (emphasis - 1).clamp(0.0, 1.0);
    final shown = emphasis.clamp(0.0, 1.0);
    final thickness = lerpDouble(
      lerpDouble(style.idleThickness, style.thickness, shown),
      style.activeThickness,
      grow,
    )!;
    final radius = lerpDouble(
      style.thumbRadius * shown,
      style.activeThumbRadius,
      grow,
    )!;
    final y = alignToBottom ? size.height - thickness / 2 : size.height / 2;
    final round = Radius.circular(math.min(style.barRadius, thickness / 2));
    final gap = style.chapterGap;
    final paint = Paint();

    void line(double from, double to, Color color) {
      if (to <= from) return;
      final rect = Rect.fromLTRB(
        from,
        y - thickness / 2,
        to,
        y + thickness / 2,
      );
      paint.color = color;
      if (round == Radius.zero) {
        canvas.drawRect(rect, paint);
      } else {
        canvas.drawRRect(RRect.fromRectAndRadius(rect, round), paint);
      }
    }

    final edges = [0.0, ...breaks, 1.0];
    for (var i = 0; i + 1 < edges.length; i++) {
      final from = edges[i] * width + (i == 0 ? 0 : gap / 2);
      final to = edges[i + 1] * width - (i + 2 == edges.length ? 0 : gap / 2);
      line(from, to, style.trackColor);
      line(from, math.min(to, loaded * width), style.bufferedColor);
      line(from, math.min(to, played * width), style.playedColor);
    }
    if (radius > 0) {
      canvas.drawCircle(
        Offset(played * width, y),
        radius,
        paint..color = style.thumbColor ?? style.playedColor,
      );
    }
  }

  @override
  bool shouldRepaint(_SeekBarPainter old) =>
      old.played != played ||
      old.loaded != loaded ||
      old.style != style ||
      old.alignToBottom != alignToBottom ||
      old.emphasis != emphasis ||
      !listEquals(old.breaks, breaks);
}

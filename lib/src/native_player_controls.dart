import 'dart:async';

// Flutter marks this library deprecated in favour of package:material_ui.
// It stays on purpose: almost every app still builds on it, and the widgets
// of material_ui are other classes (Theme, Material, MaterialLocalizations),
// so the controls would not find an app's theme or localizations. Moving
// over follows once apps have.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'native_player.dart';
import 'native_player_channel.dart';
import 'native_player_menus.dart';
import 'native_player_seek_bar.dart';
import 'native_player_subtitles.dart';
import 'native_player_tracks.dart';
import 'native_player_value.dart';
import 'native_player_view.dart';

/// Ready-made controls for a [NativePlayer], laid out the way the big video
/// apps do it:
///
/// * play / pause in the middle, between "previous" and "next" (or skip back
///   and forward when the app gives no [onPrevious] and [onNext]);
/// * the time in a pill at the bottom left, the full-screen button at the
///   bottom right;
/// * a seek bar along the bottom edge of the picture, split into
///   chapters, that stays as a thin line while the controls are hidden and
///   grows while it is dragged;
/// * picture-in-picture, subtitles, a menu of quality, speed, subtitles and
///   loop, and the app's own [actions] at the top right;
/// * the subtitles that are turned on, over the picture;
/// * a double tap on the left or right side skips back or forward.
///
/// Every part can be yours: the seek bar ([seekBarStyle], [seekBarBuilder]),
/// the menu ([onSettings]), the list of chapters ([onChapters]), the
/// subtitles ([subtitleStyle], [subtitleBuilder]) and the words ([labels]).
/// The parts are widgets of their own too (`NativePlayerSeekBar`,
/// `NativePlayerSettings`, `NativePlayerChapterList`, …), for controls built
/// from scratch.
///
/// A tap shows or hides them; they hide on their own while the video plays.
/// `NativePlayerView(controls: true)` draws them over the picture; to set
/// them up, leave that off and stack them over the view yourself:
///
/// ```dart
/// Stack(
///   fit: StackFit.expand,
///   children: [
///     NativePlayerView(player: player),
///     NativePlayerControls(player: player, onNext: playNext),
///   ],
/// );
/// ```
///
/// They use Material icons, so the app needs `uses-material-design: true`.
/// Full screen and the menus need a [Navigator] above the controls.
class NativePlayerControls extends StatefulWidget {
  /// Creates controls for [player].
  const NativePlayerControls({
    super.key,
    required this.player,
    this.title,
    this.subtitle,
    this.chapters = const [],
    this.actions = const [],
    this.onBack,
    this.onPrevious,
    this.onNext,
    this.skipDuration = const Duration(seconds: 10),
    this.autoHideAfter = const Duration(seconds: 3),
    this.showPictureInPictureButton = true,
    bool showSettingsButton = true,
    @Deprecated('Use showSettingsButton') bool showSpeedButton = true,
    this.showSubtitleButton = true,
    this.showFullscreenButton = true,
    this.fullscreenFit = BoxFit.contain,
    this.pinchToZoom = true,
    this.showSkipButtons = true,
    this.showTime = true,
    this.showChapterTitle = true,
    this.showSeekBar = true,
    this.doubleTapToSkip = true,
    this.showSubtitles = true,
    this.settings = NativePlayerSetting.values,
    this.speeds = kNativePlayerSpeeds,
    this.orientationsAfterFullscreen = DeviceOrientation.values,
    this.color = const Color(0xFFFFFFFF),
    this.accentColor = const Color(0xFFFF0033),
    this.labels = const NativePlayerLabels(),
    this.seekBarStyle,
    this.seekBarBuilder,
    this.subtitleStyle,
    this.subtitleBuilder,
    this.onSettings,
    this.onChapters,
  }) : showSettingsButton = showSettingsButton && showSpeedButton,
       _isFullscreen = false;

  /// The same controls, for the full-screen page.
  NativePlayerControls._fullscreen(NativePlayerControls from)
    : player = from.player,
      title = from.title,
      subtitle = from.subtitle,
      chapters = from.chapters,
      actions = from.actions,
      onBack = from.onBack,
      onPrevious = from.onPrevious,
      onNext = from.onNext,
      skipDuration = from.skipDuration,
      autoHideAfter = from.autoHideAfter,
      showPictureInPictureButton = from.showPictureInPictureButton,
      showSettingsButton = from.showSettingsButton,
      showSubtitleButton = from.showSubtitleButton,
      showFullscreenButton = from.showFullscreenButton,
      fullscreenFit = from.fullscreenFit,
      pinchToZoom = from.pinchToZoom,
      showSkipButtons = from.showSkipButtons,
      showTime = from.showTime,
      showChapterTitle = from.showChapterTitle,
      showSeekBar = from.showSeekBar,
      doubleTapToSkip = from.doubleTapToSkip,
      showSubtitles = from.showSubtitles,
      settings = from.settings,
      speeds = from.speeds,
      orientationsAfterFullscreen = from.orientationsAfterFullscreen,
      color = from.color,
      accentColor = from.accentColor,
      labels = from.labels,
      seekBarStyle = from.seekBarStyle,
      seekBarBuilder = from.seekBarBuilder,
      subtitleStyle = from.subtitleStyle,
      subtitleBuilder = from.subtitleBuilder,
      onSettings = from.onSettings,
      onChapters = from.onChapters,
      _isFullscreen = true;

  /// The player that is controlled.
  final NativePlayer player;

  /// Shown at the top left in full screen. Without it, the title of the
  /// media's metadata is shown.
  final String? title;

  /// Shown under the [title]: the channel or author. Without it, the artist
  /// of the media's metadata is shown.
  final String? subtitle;

  /// The parts of the media, in order. The seek bar is split where they
  /// begin, and the one that plays is named next to the time.
  ///
  /// Left empty, the chapters of the media itself are shown
  /// (`player.value.chapters`): those given with the media, or the ones a
  /// YouTube video lists in its description.
  final List<NativePlayerChapter> chapters;

  /// The app's own buttons, shown at the top right before the bundled ones.
  final List<Widget> actions;

  /// With it, an arrow is shown at the top left outside full screen, for
  /// leaving or minimizing the page.
  final VoidCallback? onBack;

  /// Goes to the previous media. With [onPrevious] or [onNext], the buttons
  /// around play / pause are "previous" and "next" (the one without a
  /// callback is dimmed); without both, they skip by [skipDuration].
  final VoidCallback? onPrevious;

  /// Goes to the next media. See [onPrevious].
  final VoidCallback? onNext;

  /// How far a double tap on a side, and the skip buttons, move.
  final Duration skipDuration;

  /// How long the controls stay visible while the video plays.
  final Duration autoHideAfter;

  /// Whether the picture-in-picture button is shown when the player allows
  /// picture-in-picture and the device supports it.
  final bool showPictureInPictureButton;

  /// Whether the button that opens the menu of [settings] is shown.
  final bool showSettingsButton;

  /// Whether the button that turns subtitles on and off is shown, when the
  /// media has any.
  final bool showSubtitleButton;

  /// Whether the subtitles that are turned on are drawn over the picture.
  /// Turn it off to draw `player.value.subtitleText` somewhere else.
  final bool showSubtitles;

  /// What the menu lists, in this order: any of quality, speed, subtitles
  /// and loop. What the media has no choice of is left out by itself.
  final List<NativePlayerSetting> settings;

  /// Whether the full-screen button is shown. Full screen turns the device
  /// to the shape of the video and hides the system bars.
  final bool showFullscreenButton;

  /// How the picture fills the screen when full screen opens:
  /// [BoxFit.contain] (the default) shows all of it with black bars,
  /// [BoxFit.cover] fills the screen and crops the edges. The picture in
  /// the page itself is fitted by the `fit` of your [NativePlayerView].
  final BoxFit fullscreenFit;

  /// Whether pinching in full screen switches between the whole picture
  /// ([BoxFit.contain]) and a filled screen ([BoxFit.cover]): spread two
  /// fingers to fill, pinch them together to see all of it again.
  final bool pinchToZoom;

  /// Whether the buttons on both sides of play / pause are shown: previous
  /// and next, or skip back and forward. Without them, play / pause stands
  /// alone in the middle.
  final bool showSkipButtons;

  /// Whether the time (or "LIVE") is shown at the bottom left.
  final bool showTime;

  /// Whether the name of the chapter that plays is shown next to the time.
  final bool showChapterTitle;

  /// Whether the seek bar is shown, and the line it leaves while the rest is
  /// hidden.
  final bool showSeekBar;

  /// Whether a double tap on a side of the picture skips back or forward.
  /// Without it a single tap shows and hides the controls at once.
  final bool doubleTapToSkip;

  /// The playback rates offered by the menu.
  final List<double> speeds;

  /// The words of the controls and their menus; give your own to translate
  /// them.
  final NativePlayerLabels labels;

  /// How the seek bar looks. Without it, the bar takes [color] and
  /// [accentColor].
  final NativePlayerSeekBarStyle? seekBarStyle;

  /// Draws a seek bar of your own in place of the bundled one, in a strip
  /// as tall as [seekBarStyle]'s height (24 without one). Report drags
  /// through the details it is given, and the rest of the controls behaves
  /// as with the bundled bar.
  ///
  /// ```dart
  /// seekBarBuilder: (context, bar) => Slider(
  ///   value: bar.progress,
  ///   onChanged: (part) => bar.scrub(bar.duration * part),
  ///   onChangeEnd: (_) => bar.scrubEnd(),
  /// ),
  /// ```
  final NativePlayerSeekBarBuilder? seekBarBuilder;

  /// How the text of the subtitles looks.
  final TextStyle? subtitleStyle;

  /// Draws the text of the subtitles your own way.
  final Widget Function(BuildContext context, String text)? subtitleBuilder;

  /// Called when the menu button is pressed, instead of opening the bundled
  /// bottom sheet: show `NativePlayerSettings`, or anything of your own,
  /// wherever you like.
  ///
  /// ```dart
  /// onSettings: () => showDialog(
  ///   context: context,
  ///   builder: (context) => Dialog(
  ///     child: NativePlayerSettings(
  ///       player: player,
  ///       onDone: () => Navigator.pop(context),
  ///     ),
  ///   ),
  /// ),
  /// ```
  final VoidCallback? onSettings;

  /// Called when the name of the chapter is pressed, instead of opening the
  /// bundled list of chapters in a bottom sheet.
  final VoidCallback? onChapters;

  /// What the app may turn to after full screen is left. Give the
  /// orientations your app is locked to, if it is.
  final List<DeviceOrientation> orientationsAfterFullscreen;

  /// The color of icons and text.
  final Color color;

  /// The color of the played part of the seek bar.
  final Color accentColor;

  final bool _isFullscreen;

  @override
  State<NativePlayerControls> createState() => _NativePlayerControlsState();
}

class _NativePlayerControlsState extends State<NativePlayerControls> {
  static const _doubleTapWindow = Duration(milliseconds: 300);
  static const _skipFeedback = Duration(milliseconds: 700);

  static const _lyingOrientations = [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];
  static const _uprightOrientations = [DeviceOrientation.portraitUp];

  /// Counts the times full screen was opened, by any controls.
  static int _turn = 0;

  /// Behind the round buttons and the pills.
  static const _plate = Color(0x80000000);

  bool _visible = true;
  Timer? _hideTimer;

  /// Where the thumb is while the seek bar is dragged.
  Duration? _scrub;

  /// Open while a second tap on the same side counts as a double tap.
  Timer? _tapWindow;
  int _tapSide = 0;

  /// The side that is being skipped on (-1 left, 1 right, 0 none), how far
  /// in all, and from where.
  int _skipSide = 0;
  Duration _skipTotal = Duration.zero;
  Duration _skipFrom = Duration.zero;
  Timer? _skipTimer;

  bool _wasPlaying = false;

  /// The subtitles that were on, for the button that turns them back on.
  NativeSubtitleTrack? _lastSubtitles;

  NativePlayer get _player => widget.player;

  List<NativePlayerChapter> get _chapters =>
      widget.chapters.isNotEmpty ? widget.chapters : _player.value.chapters;

  NativePlayerSeekBarStyle get _barStyle =>
      widget.seekBarStyle ??
      NativePlayerSeekBarStyle(
        playedColor: widget.accentColor,
        bufferedColor: widget.color.withValues(alpha: 0.45),
        trackColor: widget.color.withValues(alpha: 0.3),
      );

  bool get _canSeek {
    final value = _player.value;
    return value.duration > Duration.zero && !value.isLive;
  }

  @override
  void initState() {
    super.initState();
    _wasPlaying = _player.value.isPlaying;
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
    _tapWindow?.cancel();
    _skipTimer?.cancel();
    _player.removeListener(_onValue);
    super.dispose();
  }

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
    if (!mounted) return;
    setState(() => _visible = true);
    _scheduleHide();
  }

  void _toggle() {
    if (_visible) {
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

  // ---------------------------------------------------------------------------
  // Taps on the picture
  // ---------------------------------------------------------------------------

  void _onTapUp(TapUpDetails details) {
    final width = context.size?.width ?? 0;
    final x = details.localPosition.dx;
    final side = width <= 0
        ? 0
        : x < width * 0.38
        ? -1
        : x > width * 0.62
        ? 1
        : 0;
    if (!widget.doubleTapToSkip) return _toggle();
    final again =
        (_tapWindow?.isActive ?? false) &&
        side != 0 &&
        side == _tapSide &&
        _canSeek;
    _tapSide = side;
    _tapWindow?.cancel();
    _tapWindow = Timer(_doubleTapWindow, () {});
    if (again) {
      _skip(side);
    } else {
      _toggle();
    }
  }

  /// One more [NativePlayerControls.skipDuration] to [side].
  void _skip(int side) {
    if (_skipSide != side) {
      _skipTotal = Duration.zero;
      _skipFrom = _player.value.position;
    }
    _skipTotal += widget.skipDuration;
    _player.seek(_skipFrom + _skipTotal * side);
    _hideTimer?.cancel();
    _skipTimer?.cancel();
    _skipTimer = Timer(_skipFeedback, () {
      _skipTotal = Duration.zero;
      if (mounted) setState(() => _skipSide = 0);
    });
    setState(() {
      _skipSide = side;
      _visible = false;
    });
  }

  // ---------------------------------------------------------------------------
  // Speed and full screen
  // ---------------------------------------------------------------------------

  Future<void> _openSettings() async {
    final custom = widget.onSettings;
    if (custom != null) return _act(custom);
    _hideTimer?.cancel();
    await NativePlayerSettings.show(
      context,
      _player,
      settings: widget.settings,
      speeds: widget.speeds,
      labels: widget.labels,
    );
    _show();
  }

  Future<void> _openChapters() async {
    final custom = widget.onChapters;
    if (custom != null) return _act(custom);
    _hideTimer?.cancel();
    await NativePlayerChapterList.show(
      context,
      _player,
      chapters: _chapters,
      labels: widget.labels,
    );
    _show();
  }

  /// Subtitles off, or back on: the ones that were on, else the first that
  /// people wrote, else the first.
  void _toggleSubtitles() {
    final value = _player.value;
    final shown = value.subtitleTrack;
    if (shown != null) {
      _lastSubtitles = shown;
      _player.setSubtitleTrack(null);
    } else {
      final tracks = value.subtitleTracks;
      final last = _lastSubtitles;
      _player.setSubtitleTrack(
        last != null && tracks.contains(last)
            ? last
            : tracks.where((track) => !track.isAutoGenerated).firstOrNull ??
                  tracks.firstOrNull,
      );
    }
    _show();
  }

  // Dragging the seek bar: the controls step aside, and the player moves
  // when the finger is lifted.

  void _scrubTo(Duration target) {
    _hideTimer?.cancel();
    setState(() => _scrub = target);
  }

  void _scrubEnd() {
    final target = _scrub;
    setState(() => _scrub = null);
    if (target != null) _player.seek(target);
    _scheduleHide();
  }

  Future<void> _toggleFullscreen() async {
    if (widget._isFullscreen) {
      // The page turns the device back before it goes: see _FullscreenPage.
      Navigator.of(context).maybePop();
      return;
    }
    final navigator = Navigator.maybeOf(context, rootNavigator: true);
    if (navigator == null) return;
    _hideTimer?.cancel();
    final after = widget.orientationsAfterFullscreen;
    final lying = _player.value.aspectRatio >= 1;
    final wasLying = MediaQuery.orientationOf(context) == Orientation.landscape;
    final turn = ++_turn;
    // How the app is held when full screen closes: the way it was, as far as
    // the app allows that.
    final back = [
      for (final orientation
          in wasLying ? _lyingOrientations : _uprightOrientations)
        if (after.contains(orientation)) orientation,
    ];
    final turnsBack = lying != wasLying && back.isNotEmpty;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky).ignore();
    SystemChrome.setPreferredOrientations(
      lying ? _lyingOrientations : _uprightOrientations,
    ).ignore();
    final controls = widget;
    await navigator.push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (context, _, _) => _FullscreenPage(
          controls: controls,
          back: turnsBack ? back : null,
          backLying: wasLying,
        ),
        transitionsBuilder: (context, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    // Also when these controls are gone by now.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).ignore();
    if (turnsBack) {
      // The app stays held the way it was turned back until the phone is
      // held so too: letting every orientation back while the phone still
      // lies on its side in the hand would turn the app straight back.
      await NativePlayerChannel.waitDeviceTurn(lying: wasLying);
      // Unless full screen was opened again meanwhile.
      if (turn != _turn) return;
    }
    SystemChrome.setPreferredOrientations(after).ignore();
    if (mounted) _show();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final value = _player.value;
    // The system draws its own controls in the picture-in-picture window.
    if (value.isInPictureInPicture) return const SizedBox.shrink();

    final fullscreen = widget._isFullscreen;
    final scrubbing = _scrub != null;
    final shown = (_visible || value.hasError) && !scrubbing;
    final waiting =
        value.status == NativePlayerStatus.loading ||
        (value.isBuffering && value.isPlaying);
    final canSeek = _canSeek;
    final position = _scrub ?? value.position;

    // In full screen the controls keep away from the notch and the bars.
    final safe = fullscreen ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
    final left = safe.left + (fullscreen ? 16 : 0);
    final right = safe.right + (fullscreen ? 16 : 0);
    final barBottom = fullscreen ? safe.bottom + 16 : 0.0;
    final barStyle = _barStyle;
    final chapters = _chapters;
    final aboveBar = barBottom + barStyle.height;

    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _onTapUp,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: _skipSide == 0
                    ? const SizedBox.expand()
                    : _SkipMark(
                        key: ValueKey(_skipSide),
                        side: _skipSide,
                        seconds: _skipTotal.inSeconds,
                        color: widget.color,
                      ),
              ),
            ),
            if (waiting && !shown && !scrubbing)
              Center(
                child: _Plate(size: 56, child: _Spinner(color: widget.color)),
              ),
            if (widget.showSubtitles && !scrubbing)
              NativePlayerSubtitles(
                player: _player,
                style: widget.subtitleStyle,
                builder: widget.subtitleBuilder,
                // Above the bar, and above the time while that is shown.
                padding: EdgeInsets.fromLTRB(
                  left + 16,
                  16,
                  right + 16,
                  shown ? aboveBar + 36 : (fullscreen ? safe.bottom : 0) + 12,
                ),
              ),
            AnimatedOpacity(
              opacity: shown ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(
                ignoring: !shown,
                child: _buildChrome(
                  value,
                  waiting: waiting,
                  canSeek: canSeek,
                  position: position,
                  insets: EdgeInsets.fromLTRB(left, safe.top, right, aboveBar),
                ),
              ),
            ),
            if (scrubbing)
              IgnorePointer(
                child: ColoredBox(
                  color: const Color(0x73000000),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        left + 12,
                        0,
                        right + 12,
                        aboveBar + 10,
                      ),
                      child: _Pill(
                        children: [
                          _text(
                            nativePlayerClock(position),
                            weight: FontWeight.w600,
                          ),
                          if (_chapterAt(position) case final chapter?)
                            Flexible(child: _text(chapter.title)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            // Outside full screen the bar stays, as a line, while the rest
            // is hidden.
            if (widget.showSeekBar &&
                canSeek &&
                (!fullscreen || shown || scrubbing))
              Positioned(
                key: const ValueKey('seek'),
                left: left,
                right: right,
                bottom: barBottom,
                height: barStyle.height,
                child:
                    widget.seekBarBuilder?.call(
                      context,
                      NativePlayerSeekBarDetails(
                        player: _player,
                        position: position,
                        duration: value.duration,
                        buffered: value.buffered,
                        chapters: chapters,
                        isScrubbing: scrubbing,
                        controlsVisible: shown,
                        isFullscreen: fullscreen,
                        scrub: _scrubTo,
                        scrubEnd: _scrubEnd,
                      ),
                    ) ??
                    NativePlayerSeekBarTrack(
                      position: position,
                      duration: value.duration,
                      buffered: value.buffered,
                      chapters: chapters,
                      style: barStyle,
                      // On the edge of the picture, or in the middle of
                      // its row.
                      alignToBottom: !fullscreen,
                      emphasis: scrubbing
                          ? 2
                          : shown
                          ? 1
                          : 0,
                      onScrub: _scrubTo,
                      onScrubEnd: _scrubEnd,
                    ),
              ),
          ],
        ),
      ),
    );
  }

  /// Everything that comes and goes with a tap. [insets] is where it has to
  /// keep away from: the notch, the system bars and the seek bar.
  Widget _buildChrome(
    NativePlayerValue value, {
    required bool waiting,
    required bool canSeek,
    required Duration position,
    required EdgeInsets insets,
  }) {
    final color = widget.color;
    final fullscreen = widget._isFullscreen;

    final Widget center;
    if (value.hasError) {
      center = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, color: color, size: 36),
          if (_player.media != null) ...[
            const SizedBox(height: 8),
            _RoundButton(
              icon: Icons.refresh,
              size: 48,
              iconSize: 30,
              color: color,
              onPressed: () => _act(_player.retry),
            ),
          ],
        ],
      );
    } else {
      final tracks = widget.onPrevious != null || widget.onNext != null;
      final skip = widget.skipDuration;
      final sides = widget.showSkipButtons;
      center = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!sides)
            const SizedBox.shrink()
          else if (tracks)
            _RoundButton(
              icon: Icons.skip_previous,
              color: color,
              onPressed: widget.onPrevious == null
                  ? null
                  : () => _act(widget.onPrevious!),
            )
          else if (canSeek)
            _RoundButton(
              icon: _replayIcon(skip),
              color: color,
              onPressed: () => _act(() => _player.seekBy(-skip)),
            )
          else
            const SizedBox(width: 40),
          if (sides) const SizedBox(width: 36),
          if (waiting)
            _Plate(size: 56, child: _Spinner(color: color))
          else
            _RoundButton(
              icon: value.isCompleted
                  ? Icons.replay
                  : value.isPlaying
                  ? Icons.pause
                  : Icons.play_arrow,
              size: 56,
              iconSize: 38,
              color: color,
              onPressed: () => _act(_player.playOrPause),
            ),
          if (sides) const SizedBox(width: 36),
          if (!sides)
            const SizedBox.shrink()
          else if (tracks)
            _RoundButton(
              icon: Icons.skip_next,
              color: color,
              onPressed: widget.onNext == null
                  ? null
                  : () => _act(widget.onNext!),
            )
          else if (canSeek)
            _RoundButton(
              icon: _forwardIcon(skip),
              color: color,
              onPressed: () => _act(() => _player.seekBy(skip)),
            )
          else
            const SizedBox(width: 40),
        ],
      );
    }

    final metadata = _player.media?.metadata;
    final title = widget.title ?? metadata?.title;
    final subtitle = widget.subtitle ?? metadata?.artist;
    final navigator = Navigator.maybeOf(context) != null;
    final showPip =
        widget.showPictureInPictureButton &&
        value.pictureInPicture &&
        value.isPictureInPictureAvailable;
    final chapter = _chapterAt(position);

    return DecoratedBox(
      // Darker where the text is, so it reads on a bright picture.
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x8C000000),
            Color(0x40000000),
            Color(0x40000000),
            Color(0x8C000000),
          ],
          stops: [0, 0.3, 0.7, 1],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: center),
          Positioned(
            top: insets.top + 4,
            left: insets.left + 4,
            right: insets.right + 4,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!fullscreen && widget.onBack != null)
                  _FlatButton(
                    icon: Icons.keyboard_arrow_down,
                    size: 30,
                    color: color,
                    onPressed: widget.onBack!,
                  ),
                Expanded(
                  child: fullscreen && title != null
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _text(title, size: 16, weight: FontWeight.w600),
                              if (subtitle != null)
                                _text(subtitle, size: 12, opacity: 0.7),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                ...widget.actions,
                if (showPip)
                  _FlatButton(
                    icon: Icons.picture_in_picture_alt,
                    size: 22,
                    color: color,
                    onPressed: _player.enterPictureInPicture,
                  ),
                if (widget.showSubtitleButton &&
                    value.subtitleTracks.isNotEmpty)
                  _FlatButton(
                    icon: value.subtitleTrack == null
                        ? Icons.closed_caption_off
                        : Icons.closed_caption,
                    color: color,
                    onPressed: _toggleSubtitles,
                  ),
                if (widget.showSettingsButton &&
                    (navigator || widget.onSettings != null))
                  _FlatButton(
                    icon: Icons.settings_outlined,
                    color: color,
                    onPressed: _openSettings,
                  ),
              ],
            ),
          ),
          Positioned(
            left: insets.left + 8,
            right: insets.right + 8,
            bottom: insets.bottom - 6,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.showTime)
                  _Pill(
                    children: [
                      if (value.isLive)
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: widget.accentColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      _text(
                        value.isLive
                            ? widget.labels.live
                            : '${nativePlayerClock(position)} / '
                                  '${nativePlayerClock(value.duration)}',
                      ),
                    ],
                  ),
                if (widget.showTime) const SizedBox(width: 8),
                Expanded(
                  child: chapter == null || !widget.showChapterTitle
                      ? const SizedBox.shrink()
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: _Pill(
                            onTap: navigator || widget.onChapters != null
                                ? _openChapters
                                : null,
                            children: [
                              Flexible(child: _text(chapter.title)),
                              if (navigator || widget.onChapters != null)
                                Icon(
                                  Icons.chevron_right,
                                  size: 16,
                                  color: color,
                                ),
                            ],
                          ),
                        ),
                ),
                if (widget.showFullscreenButton && navigator) ...[
                  const SizedBox(width: 8),
                  _RoundButton(
                    icon: fullscreen
                        ? Icons.close_fullscreen
                        : Icons.open_in_full,
                    size: 34,
                    iconSize: 18,
                    color: color,
                    onPressed: _toggleFullscreen,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _text(
    String text, {
    double size = 13,
    FontWeight weight = FontWeight.w500,
    double opacity = 1,
  }) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: widget.color.withValues(alpha: opacity),
      fontSize: size,
      fontWeight: weight,
      height: 1.25,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );

  /// The chapter that [position] is in.
  NativePlayerChapter? _chapterAt(Duration position) {
    NativePlayerChapter? found;
    for (final chapter in _chapters) {
      if (chapter.start > position) break;
      found = chapter;
    }
    return found;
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
}

/// The page that full screen is: the picture and the same controls, alone on
/// the screen. A pinch switches between the whole picture and a filled
/// screen.
class _FullscreenPage extends StatefulWidget {
  const _FullscreenPage({
    required this.controls,
    this.back,
    this.backLying = false,
  });

  final NativePlayerControls controls;

  /// How the device is turned back before the page goes, if it is: the page
  /// itself turns, so the page under it is never seen the wrong way round.
  final List<DeviceOrientation>? back;

  /// Whether [back] lies on its side.
  final bool backLying;

  @override
  State<_FullscreenPage> createState() => _FullscreenPageState();
}

class _FullscreenPageState extends State<_FullscreenPage> {
  /// How far apart two fingers must spread, or come together, to switch.
  static const _spread = 1.15;

  late BoxFit _fit = widget.controls.fullscreenFit;

  /// Where each finger on the screen is. Raw pointers, so a pinch takes
  /// nothing from the taps and drags of the controls.
  final Map<int, Offset> _fingers = {};
  double? _startSpan;
  double? _span;

  /// What was said about the last switch, for a moment.
  String? _hint;
  Timer? _hintTimer;

  bool _leaving = false;

  /// Completed once the page has turned back, before it goes.
  Completer<void>? _turned;

  @override
  void dispose() {
    _hintTimer?.cancel();
    super.dispose();
  }

  Orientation get _backOrientation =>
      widget.backLying ? Orientation.landscape : Orientation.portrait;

  /// Turns the device back, waits until this page has turned with it, and
  /// only then goes.
  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    _hintTimer?.cancel();
    setState(() => _hint = null);
    final back = widget.back;
    if (back != null) {
      SystemChrome.setPreferredOrientations(back).ignore();
      if (MediaQuery.orientationOf(context) != _backOrientation) {
        final turned = _turned = Completer<void>();
        // Not forever where the screen does not turn (a tablet that keeps
        // its way, a desktop window).
        await turned.future.timeout(
          const Duration(milliseconds: 1500),
          onTimeout: () {},
        );
        _turned = null;
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  double _currentSpan() {
    final points = _fingers.values.toList();
    return (points[0] - points[1]).distance;
  }

  void _down(PointerDownEvent event) {
    _fingers[event.pointer] = event.position;
    if (_fingers.length == 2) {
      _startSpan = _span = _currentSpan();
    } else {
      // A third finger is not a pinch.
      _startSpan = null;
    }
  }

  void _move(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    _fingers[event.pointer] = event.position;
    if (_startSpan != null && _fingers.length == 2) _span = _currentSpan();
  }

  void _up(PointerEvent event) {
    final start = _startSpan;
    final span = _span;
    _fingers.remove(event.pointer);
    _startSpan = null;
    if (start == null || span == null || start <= 0) return;
    final ratio = span / start;
    if (ratio >= _spread) {
      _show(BoxFit.cover);
    } else if (ratio <= 1 / _spread) {
      _show(BoxFit.contain);
    }
  }

  void _show(BoxFit fit) {
    if (fit == _fit) return;
    final labels = widget.controls.labels;
    _hintTimer?.cancel();
    setState(() {
      _fit = fit;
      _hint = fit == BoxFit.cover ? labels.zoomedToFill : labels.original;
    });
    _hintTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final turned = _turned;
    if (turned != null &&
        !turned.isCompleted &&
        MediaQuery.orientationOf(context) == _backOrientation) {
      turned.complete();
    }
    final controls = widget.controls;
    final page = Stack(
      fit: StackFit.expand,
      children: [
        NativePlayerView(player: controls.player, fit: _fit),
        NativePlayerControls._fullscreen(controls),
        // At the top, between the title and the buttons: the middle is the
        // play button's.
        Positioned(
          left: 0,
          right: 0,
          top: MediaQuery.paddingOf(context).top + 20,
          child: IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: _hint == null ? 0 : 1,
                duration: const Duration(milliseconds: 200),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Color(0x99000000),
                    borderRadius: BorderRadius.all(Radius.circular(18)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    // A page of its own, with no Material above it to give
                    // text its look.
                    child: Material(
                      type: MaterialType.transparency,
                      child: Text(
                        _hint ?? '',
                        style: TextStyle(
                          color: controls.color,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    return PopScope(
      // The back button and gesture go the same way as the close button.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: ColoredBox(
        color: const Color(0xFF000000),
        child: controls.pinchToZoom
            ? Listener(
                onPointerDown: _down,
                onPointerMove: _move,
                onPointerUp: _up,
                onPointerCancel: _up,
                child: page,
              )
            : page,
      ),
    );
  }
}

/// A dark disc that a button or the spinner sits on.
class _Plate extends StatelessWidget {
  const _Plate({required this.size, required this.child});

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: _NativePlayerControlsState._plate,
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: SizedBox.square(
      dimension: size,
      child: Center(child: child),
    ),
  );
}

/// An icon on a dark disc. Dimmed without [onPressed].
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.color,
    required this.onPressed,
    this.size = 40,
    this.iconSize = 26,
  });

  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) => Material(
    color: _NativePlayerControlsState._plate,
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onPressed,
      child: SizedBox.square(
        dimension: size,
        child: Icon(
          icon,
          size: iconSize,
          color: onPressed == null ? color.withValues(alpha: 0.35) : color,
        ),
      ),
    ),
  );
}

/// An icon with nothing behind it, for the top row.
class _FlatButton extends StatelessWidget {
  const _FlatButton({
    required this.icon,
    required this.color,
    required this.onPressed,
    this.size = 24,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => InkResponse(
    onTap: onPressed,
    radius: 22,
    child: SizedBox.square(
      dimension: 44,
      child: Icon(
        icon,
        size: size,
        color: color,
        shadows: const [Shadow(color: Color(0x80000000), blurRadius: 4)],
      ),
    ),
  );
}

/// Text on a dark, rounded plate.
class _Pill extends StatelessWidget {
  const _Pill({required this.children, this.onTap});

  final List<Widget> children;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: _NativePlayerControlsState._plate,
    borderRadius: const BorderRadius.all(Radius.circular(14)),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: children,
        ),
      ),
    ),
  );
}

/// What a double tap leaves on its side of the picture: which way, and how
/// many seconds so far.
class _SkipMark extends StatelessWidget {
  const _SkipMark({
    super.key,
    required this.side,
    required this.seconds,
    required this.color,
  });

  final int side;
  final int seconds;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final back = side < 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        // A bulge from the edge, round towards the middle.
        final round = Radius.elliptical(
          constraints.maxWidth * 0.2,
          constraints.maxHeight / 2,
        );
        return Align(
          alignment: back ? Alignment.centerLeft : Alignment.centerRight,
          child: FractionallySizedBox(
            widthFactor: 0.38,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: back
                    ? BorderRadius.horizontal(right: round)
                    : BorderRadius.horizontal(left: round),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    back ? Icons.fast_rewind : Icons.fast_forward,
                    color: color,
                    size: 26,
                  ),
                  Text(
                    '${back ? '−' : '+'}$seconds',
                    style: TextStyle(
                      color: color,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 30,
    child: CircularProgressIndicator(strokeWidth: 3, color: color),
  );
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'native_player.dart';
import 'native_player_channel.dart';
import 'native_player_controls.dart';
import 'native_player_value.dart';

/// Shows the picture of a [NativePlayer].
///
/// The view fills the space it is given; wrap it in an [AspectRatio] to give
/// it the shape of the video:
///
/// ```dart
/// ValueListenableBuilder(
///   valueListenable: player,
///   builder: (context, value, child) =>
///       AspectRatio(aspectRatio: value.aspectRatio, child: child),
///   child: NativePlayerView(player: player, controls: true),
/// );
/// ```
///
/// A player is shown by one view at a time: the one that was built last.
/// When that view goes (a full-screen page is closed), the picture returns to
/// the view before it.
class NativePlayerView extends StatefulWidget {
  /// Creates a view for [player].
  const NativePlayerView({
    super.key,
    required this.player,
    this.fit = BoxFit.contain,
    this.backgroundColor = const Color(0xFF000000),
    this.controls = false,
    this.fillWindowInPictureInPicture = true,
  });

  /// The player whose picture is shown.
  final NativePlayer player;

  /// How the picture is fitted into the view. iOS supports
  /// [BoxFit.contain], [BoxFit.cover] and [BoxFit.fill]; other values behave
  /// like [BoxFit.contain] there.
  final BoxFit fit;

  /// The color around the picture.
  final Color backgroundColor;

  /// Whether [NativePlayerControls] are drawn over the picture, as they are
  /// by default. To set them up (a title, chapters, "next" and "previous",
  /// colors) or for your own design, leave this off and stack
  /// [NativePlayerControls] or your own widgets over the view.
  final bool controls;

  /// Android shrinks the whole app into the picture-in-picture window. With
  /// this on, the view covers the window with the picture for as long as it
  /// lasts, so the rest of the app's interface never shows in it. Turn it off
  /// to lay the window out yourself from
  /// [NativePlayerValue.isInPictureInPicture].
  final bool fillWindowInPictureInPicture;

  @override
  State<NativePlayerView> createState() => _NativePlayerViewState();
}

class _NativePlayerViewState extends State<NativePlayerView> {
  static const _rectDebounce = Duration(milliseconds: 120);

  /// The views that show each player, oldest first. The last one has the
  /// picture and speaks to the platform for it.
  static final Expando<List<_NativePlayerViewState>> _views = Expando();

  OverlayEntry? _pipEntry;
  Timer? _rectTimer;
  Rect? _sentRect;
  Rect? _pendingRect;
  bool _tracking = false;

  /// The values of the last build, to rebuild only when one of them changed.
  Size? _size;
  int _turns = 0;
  bool _inPip = false;

  NativePlayer get _player => widget.player;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether no newer view shows the same player.
  bool get _isTop => identical(_views[_player]?.lastOrNull, this);

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(NativePlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player, _player)) {
      _detach(oldWidget.player);
      _attach();
    } else if (oldWidget.fit != widget.fit) {
      _sendFit();
    }
    if (!widget.fillWindowInPictureInPicture) _removePipEntry();
  }

  @override
  void dispose() {
    _detach(_player);
    super.dispose();
  }

  void _attach() {
    final player = _player;
    (_views[player] ??= []).add(this);
    _snapshot();
    player.addListener(_onValue);
    if (_inPip) {
      // Built while already in the window; the overlay exists after a frame.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncPipEntry();
      });
    }
    player.initialized.then(
      (_) {
        if (!mounted || !identical(player, _player)) return;
        setState(() {});
        _sendFit();
        _trackRect();
      },
      onError: (Object _) {
        // No native player (unsupported platform): only the background shows.
      },
    );
  }

  void _detach(NativePlayer player) {
    player.removeListener(_onValue);
    _removePipEntry();
    _rectTimer?.cancel();
    _rectTimer = null;
    _pendingRect = null;
    final views = _views[player];
    final wasTop = identical(views?.lastOrNull, this);
    views?.remove(this);
    final below = views?.lastOrNull;
    if (below != null) {
      // Another view still shows the player: the one under this one takes
      // the picture back, a newer one already has it.
      _sentRect = null;
      if (wasTop) below._takeOver();
      return;
    }
    if (_sentRect != null) {
      _sentRect = null;
      final id = player.playerId;
      if (id != null && !player.isDisposed) {
        NativePlayerChannel.setViewRect(id, null).ignore();
      }
    }
  }

  /// The newer view of the player is gone: tells the platform again how and
  /// where this one shows the picture.
  void _takeOver() {
    if (!mounted) return;
    _rectTimer?.cancel();
    _pendingRect = null;
    _sentRect = null;
    _sendFit();
    _syncPipEntry();
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _snapshot() {
    final value = _player.value;
    _size = value.size;
    _turns = value.rotationQuarterTurns;
    _inPip = value.isInPictureInPicture;
  }

  void _onValue() {
    final value = _player.value;
    final changed =
        value.size != _size ||
        value.rotationQuarterTurns != _turns ||
        value.isInPictureInPicture != _inPip;
    if (!changed || !mounted) return;
    setState(_snapshot);
    _syncPipEntry();
  }

  void _sendFit() {
    final id = _player.playerId;
    if (!_isIos || id == null || _player.isDisposed) return;
    NativePlayerChannel.invoke<void>('setFit', id, {
      'fit': widget.fit.name,
    }).ignore();
  }

  // ---------------------------------------------------------------------------
  // Android: where the view is, for the picture-in-picture animation
  // ---------------------------------------------------------------------------

  /// Checks the view's place after every frame the framework draws. No frame
  /// is scheduled for it, so it costs nothing while the screen is still.
  void _trackRect() {
    if (!_isAndroid || _tracking) return;
    _tracking = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _tracking = false;
      if (!mounted) return;
      _measure();
      _trackRect();
    });
  }

  void _measure() {
    final id = _player.playerId;
    final box = context.findRenderObject();
    // Under a newer view of the player (a full-screen page), this one keeps
    // quiet.
    if (id == null ||
        !_isTop ||
        box is! RenderBox ||
        !box.attached ||
        !box.hasSize) {
      return;
    }
    final ratio = View.of(context).devicePixelRatio;
    final origin = box.localToGlobal(Offset.zero);
    final rect = Rect.fromLTWH(
      origin.dx * ratio,
      origin.dy * ratio,
      box.size.width * ratio,
      box.size.height * ratio,
    );
    if (rect == (_pendingRect ?? _sentRect)) return;
    if (_sentRect == null) {
      // First report: tells the platform that a view shows the player.
      _send(id, rect);
      return;
    }
    // Moving (a scroll, a transition): wait until it rests.
    _pendingRect = rect;
    _rectTimer?.cancel();
    _rectTimer = Timer(_rectDebounce, () {
      final pending = _pendingRect;
      _pendingRect = null;
      if (pending != null && mounted) _send(id, pending);
    });
  }

  void _send(int id, Rect rect) {
    if (_player.isDisposed) return;
    _sentRect = rect;
    NativePlayerChannel.setViewRect(id, rect).ignore();
  }

  // ---------------------------------------------------------------------------
  // Android: the picture-in-picture window is the whole app
  // ---------------------------------------------------------------------------

  void _syncPipEntry() {
    final want =
        _isAndroid &&
        _inPip &&
        _isTop &&
        widget.fillWindowInPictureInPicture &&
        mounted;
    if (!want) {
      _removePipEntry();
      return;
    }
    if (_pipEntry != null) {
      _pipEntry!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final entry = OverlayEntry(
      builder: (_) => AbsorbPointer(
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: SizedBox.expand(child: _buildTexture(BoxFit.contain)),
        ),
      ),
    );
    _pipEntry = entry;
    overlay.insert(entry);
  }

  void _removePipEntry() {
    _pipEntry?.remove();
    _pipEntry?.dispose();
    _pipEntry = null;
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  Widget _buildTexture(BoxFit fit) {
    final textureId = _player.textureId;
    final size = _size;
    if (textureId == null || size == null) return const SizedBox.shrink();
    // The texture holds the frames as they are stored; `size` is the picture
    // as displayed, after the rotation.
    final turns = _turns % 4;
    final stored = turns.isOdd ? size.flipped : size;
    Widget picture = SizedBox(
      width: stored.width,
      height: stored.height,
      child: Texture(textureId: textureId),
    );
    if (turns != 0) picture = RotatedBox(quarterTurns: turns, child: picture);
    return FittedBox(fit: fit, clipBehavior: Clip.hardEdge, child: picture);
  }

  Widget _buildPicture() {
    final id = _player.playerId;
    if (id == null) return const SizedBox.shrink();
    if (_isAndroid) return _buildTexture(widget.fit);
    if (_isIos) {
      return UiKitView(
        key: ValueKey(id),
        viewType: NativePlayerChannel.viewType,
        creationParams: {'id': id, 'fit': widget.fit.name},
        creationParamsCodec: const StandardMessageCodec(),
        // Touches go to the Flutter widgets around the picture.
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      );
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: widget.backgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildPicture(),
          if (widget.controls) NativePlayerControls(player: _player),
        ],
      ),
    );
  }
}

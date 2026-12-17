import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'native_media.dart';
import 'native_player_channel.dart';
import 'native_player_event.dart';
import 'native_player_value.dart';

/// Plays one media at a time with the platform's own engine: AVPlayer on iOS,
/// Media3 ExoPlayer on Android.
///
/// The same native player keeps running when the video moves into the
/// picture-in-picture window, when the app goes to the background and when
/// it comes back, so there is no pause, reload or jump at any of these
/// points.
///
/// ```dart
/// final player = NativePlayer(
///   pictureInPicture: true,
///   backgroundPlayback: true,
/// );
/// await player.open(NativeMedia.network('https://example.com/video.mp4'));
/// ```
///
/// The player is a [ValueListenable]: [value] is its current state, and
/// listeners are called whenever it changes. One-off happenings (the end of
/// the media, a failure, a "next" press on the lock screen) arrive through
/// [events]. Show the picture with `NativePlayerView`.
///
/// Call [dispose] when the player is no longer needed.
class NativePlayer implements ValueListenable<NativePlayerValue> {
  /// Creates a player. Nothing is loaded until [open] is called.
  ///
  /// With [backgroundPlayback], sound continues after the app left the
  /// screen. With [pictureInPicture], the video can move into the system's
  /// picture-in-picture window, and with [autoEnterPictureInPicture] it does
  /// so on its own when the user leaves the app while it plays. All three
  /// can be changed later with [setBackgroundPlayback] and
  /// [setPictureInPicture].
  ///
  /// With [systemControls], the player shows up in the system's media
  /// controls (lock screen, Control Center, the Android media notification,
  /// headset buttons) and, on Android, runs the foreground service that keeps
  /// background playback alive. Turn it off only when another package (such
  /// as `audio_service`) already owns the media session of your app.
  NativePlayer({
    bool backgroundPlayback = false,
    bool pictureInPicture = false,
    bool autoEnterPictureInPicture = true,
    this.systemControls = true,
  }) : _value = ValueNotifier(
         NativePlayerValue(
           backgroundPlayback: backgroundPlayback,
           pictureInPicture: pictureInPicture,
           autoEnterPictureInPicture: autoEnterPictureInPicture,
         ),
       ) {
    _created = _create()..ignore();
  }

  /// Whether the player takes part in the system's media controls.
  final bool systemControls;

  final ValueNotifier<NativePlayerValue> _value;
  final StreamController<NativePlayerEvent> _events =
      StreamController.broadcast();

  late final Future<int> _created;
  StreamSubscription<Map<Object?, Object?>>? _subscription;
  int? _id;
  int? _textureId;
  bool _disposed = false;

  /// Bumped for every opened media, so state that still describes the
  /// previous one is dropped.
  int _token = 0;
  NativeMedia? _media;

  /// Whether the device and the app can show picture-in-picture at all.
  ///
  /// False on Android before 8.0, on devices without the feature, and on iOS
  /// when the app does not declare the `audio` background mode.
  static Future<bool> isPictureInPictureSupported() async {
    try {
      return await NativePlayerChannel.methods.invokeMethod<bool>(
            'isPictureInPictureSupported',
          ) ??
          false;
    } on Object {
      return false;
    }
  }

  @override
  NativePlayerValue get value => _value.value;

  @override
  void addListener(VoidCallback listener) => _value.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _value.removeListener(listener);

  /// One-off happenings: the end of the media, failures, "next" / "previous"
  /// presses in the system's media controls and picture-in-picture changes.
  Stream<NativePlayerEvent> get events => _events.stream;

  /// Completes once the native player exists. `NativePlayerView` waits for
  /// it; there is no need to await it before calling other methods.
  Future<void> get initialized => _created;

  /// The id of the native player, once it exists. Used by `NativePlayerView`.
  int? get playerId => _id;

  /// Android: the texture the picture is drawn into. Used by
  /// `NativePlayerView`.
  int? get textureId => _textureId;

  /// Whether [dispose] was called.
  bool get isDisposed => _disposed;

  /// The media given to the last [open], or null after [stop].
  NativeMedia? get media => _media;

  Future<int> _create() async {
    await NativePlayerChannel.ensureInitialized();
    final result = await NativePlayerChannel.methods
        .invokeMapMethod<String, Object?>('create', {
          'systemControls': systemControls,
          'backgroundPlayback': value.backgroundPlayback,
          'pictureInPicture': value.pictureInPicture,
          'autoEnterPictureInPicture': value.autoEnterPictureInPicture,
        });
    final id = result!['id']! as int;
    if (_disposed) {
      // Disposed while the platform was creating it.
      unawaited(NativePlayerChannel.invoke<void>('dispose', id));
      return id;
    }
    _id = id;
    _textureId = result['textureId'] as int?;
    _subscription = NativePlayerChannel.eventsOf(id).listen(_onEvent);
    return id;
  }

  /// Sends [method] once the native player exists; a no-op after [dispose].
  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?> arguments = const {},
  ]) async {
    if (_disposed) return null;
    final id = await _created;
    if (_disposed) return null;
    return NativePlayerChannel.invoke<T>(method, id, arguments);
  }

  void _update(NativePlayerValue next) {
    if (!_disposed) _value.value = next;
  }

  // ---------------------------------------------------------------------------
  // Media
  // ---------------------------------------------------------------------------

  /// Opens [media], replacing whatever was open, and starts playing it at
  /// [startAt] unless [autoPlay] is false.
  ///
  /// Opening a new media while the video is in picture-in-picture or playing
  /// in the background continues there.
  Future<void> open(
    NativeMedia media, {
    Duration startAt = Duration.zero,
    bool autoPlay = true,
  }) async {
    final token = ++_token;
    _media = media;
    _update(
      value.copyWith(
        status: NativePlayerStatus.loading,
        isPlaying: autoPlay,
        isBuffering: true,
        position: startAt,
        duration: Duration.zero,
        buffered: Duration.zero,
        isLive: false,
        error: () => null,
      ),
    );
    await _invoke<void>('open', {
      'token': token,
      'media': media.toMap(),
      'startMs': startAt.inMilliseconds,
      'autoPlay': autoPlay,
    });
  }

  /// Opens [media] again at the current position; for a "try again" button
  /// after a failure. Does nothing when no media was opened.
  Future<void> retry() async {
    final media = _media;
    if (media == null) return;
    await open(media, startAt: value.isLive ? Duration.zero : value.position);
  }

  /// Replaces how the open media is described in the system's media controls.
  Future<void> updateMetadata(NativeMediaMetadata metadata) =>
      _invoke<void>('setMetadata', {'metadata': metadata.toMap()});

  /// Stops playback and unloads the media. The player can [open] another one.
  Future<void> stop() async {
    final token = ++_token;
    _media = null;
    _update(
      value.copyWith(
        status: NativePlayerStatus.idle,
        isPlaying: false,
        isBuffering: false,
        position: Duration.zero,
        duration: Duration.zero,
        buffered: Duration.zero,
        isLive: false,
        size: () => null,
        error: () => null,
      ),
    );
    await _invoke<void>('stop', {'token': token});
  }

  // ---------------------------------------------------------------------------
  // Transport
  // ---------------------------------------------------------------------------

  /// Starts or resumes playback. A media that played to its end starts over.
  Future<void> play() => _invoke<void>('play');

  /// Pauses playback.
  Future<void> pause() => _invoke<void>('pause');

  /// Pauses when playing, plays when paused.
  Future<void> playOrPause() => value.isPlaying ? pause() : play();

  /// Moves to [position], clamped to the media.
  Future<void> seek(Duration position) {
    final duration = value.duration;
    var target = position < Duration.zero ? Duration.zero : position;
    if (duration > Duration.zero && target > duration) target = duration;
    // Shown at once, so a seek bar does not jump back while the engine seeks.
    _update(value.copyWith(position: target));
    return _invoke<void>('seek', {'positionMs': target.inMilliseconds});
  }

  /// Moves by [offset] from the current position; negative goes back.
  Future<void> seekBy(Duration offset) => seek(value.position + offset);

  /// Sets the playback rate; 1 is normal speed.
  Future<void> setSpeed(double speed) {
    assert(speed > 0, 'speed must be positive');
    _update(value.copyWith(speed: speed));
    return _invoke<void>('setSpeed', {'speed': speed});
  }

  /// Sets the volume from 0 (silent) to 1 (full).
  Future<void> setVolume(double volume) {
    final clamped = volume.clamp(0.0, 1.0);
    _update(value.copyWith(volume: clamped));
    return _invoke<void>('setVolume', {'volume': clamped});
  }

  /// Whether the media starts over when it ends.
  Future<void> setLooping(bool looping) {
    _update(value.copyWith(isLooping: looping));
    return _invoke<void>('setLooping', {'looping': looping});
  }

  // ---------------------------------------------------------------------------
  // Background playback, picture-in-picture, system controls
  // ---------------------------------------------------------------------------

  /// Whether sound continues after the app left the screen (Home, another
  /// app, a locked screen).
  ///
  /// While off, the player pauses when the app leaves the screen, unless the
  /// video moved into picture-in-picture. iOS additionally requires the
  /// `audio` background mode; see the README.
  Future<void> setBackgroundPlayback(bool enabled) {
    _update(value.copyWith(backgroundPlayback: enabled));
    return _invoke<void>('setBackgroundPlayback', {'enabled': enabled});
  }

  /// Whether the video may move into the picture-in-picture window, and
  /// whether it does so on its own ([autoEnter]) when the user leaves the
  /// app while it plays. Leave [autoEnter] out to keep its current value.
  ///
  /// Turning it off while the video is in the window brings it back.
  Future<void> setPictureInPicture(bool enabled, {bool? autoEnter}) {
    final auto = autoEnter ?? value.autoEnterPictureInPicture;
    _update(
      value.copyWith(
        pictureInPicture: enabled,
        autoEnterPictureInPicture: auto,
      ),
    );
    return _invoke<void>('setPictureInPicture', {
      'enabled': enabled,
      'autoEnter': auto,
    });
  }

  /// Moves the video into the picture-in-picture window now. Returns whether
  /// the system accepted the request; it is refused while
  /// [NativePlayerValue.isPictureInPictureAvailable] is false.
  Future<bool> enterPictureInPicture() async =>
      await _invoke<bool>('enterPictureInPicture') ?? false;

  /// Brings the video back from the picture-in-picture window.
  ///
  /// On Android the window belongs to the system and cannot be closed by the
  /// app: this brings the app back to the foreground instead.
  Future<void> exitPictureInPicture() => _invoke<void>('exitPictureInPicture');

  /// Whether "next" and "previous" are offered in the system's media
  /// controls. Presses arrive as [NativePlayerSkipToNextEvent] and
  /// [NativePlayerSkipToPreviousEvent] through [events].
  Future<void> setSkipControls({bool next = false, bool previous = false}) =>
      _invoke<void>('setSkipControls', {'next': next, 'previous': previous});

  // ---------------------------------------------------------------------------
  // Platform events
  // ---------------------------------------------------------------------------

  void _onEvent(Map<Object?, Object?> event) {
    if (_disposed) return;
    switch (event['event']) {
      case 'state':
        final token = event['token'];
        if (token is int && token != _token) return;
        _update(_merge(event));
      case 'completed':
        _events.add(const NativePlayerCompletedEvent());
      case 'error':
        _events.add(
          NativePlayerErrorEvent(
            NativePlayerError(
              code: event['code'] as String? ?? 'unknown',
              message: event['message'] as String? ?? '',
            ),
          ),
        );
      case 'skipToNext':
        _events.add(const NativePlayerSkipToNextEvent());
      case 'skipToPrevious':
        _events.add(const NativePlayerSkipToPreviousEvent());
      case 'pictureInPicture':
        final change = PictureInPictureChange.values
            .asNameMap()[event['change']];
        if (change != null) {
          _events.add(NativePlayerPictureInPictureEvent(change));
        }
    }
  }

  NativePlayerValue _merge(Map<Object?, Object?> state) {
    Duration ms(String key) =>
        Duration(milliseconds: (state[key] as num?)?.toInt() ?? 0);

    final status =
        NativePlayerStatus.values.asNameMap()[state['status']] ??
        NativePlayerStatus.idle;
    final width = (state['width'] as num?)?.toDouble() ?? 0;
    final height = (state['height'] as num?)?.toDouble() ?? 0;
    final errorCode = state['errorCode'] as String?;
    return value.copyWith(
      status: status,
      isPlaying: state['playing'] == true,
      isBuffering: state['buffering'] == true,
      position: ms('positionMs'),
      duration: ms('durationMs'),
      buffered: ms('bufferedMs'),
      speed: (state['speed'] as num?)?.toDouble(),
      volume: (state['volume'] as num?)?.toDouble(),
      isLooping: state['looping'] == true,
      isLive: state['live'] == true,
      size: () => width > 0 && height > 0 ? Size(width, height) : null,
      rotationQuarterTurns: ((state['rotation'] as num?)?.toInt() ?? 0) ~/ 90,
      error: () => status == NativePlayerStatus.error
          ? NativePlayerError(
              code: errorCode ?? 'unknown',
              message: state['errorMessage'] as String? ?? '',
            )
          : null,
      isPictureInPictureAvailable: state['pipAvailable'] == true,
      isInPictureInPicture: state['pipActive'] == true,
    );
  }

  /// Stops playback and releases the native player. The player must not be
  /// used afterwards.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // Neither is awaited: nothing arrives after `cancel` is called, and
    // waiting for them would only delay the release of the native player.
    unawaited(_subscription?.cancel());
    final id = _id;
    _value.dispose();
    unawaited(_events.close());
    if (id != null) {
      try {
        await NativePlayerChannel.invoke<void>('dispose', id);
      } on Object {
        // The engine is shutting down; the platform releases it itself.
      }
    }
  }
}

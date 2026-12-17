import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'chunk_proxy.dart';
import 'native_media.dart';
import 'native_player_channel.dart';
import 'native_player_event.dart';
import 'native_player_value.dart';
import 'native_youtube.dart';
import 'youtube/youtube_dash.dart';
import 'youtube/youtube_resolver.dart';
import 'youtube/youtube_streams.dart';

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

  /// Files that YouTube refused to hand out to the loopback proxy.
  StreamSubscription<ChunkRefusal>? _refusals;
  Timer? _refusalTimer;
  int? _id;
  int? _textureId;
  bool _disposed = false;

  /// Bumped for every opened media, so state that still describes the
  /// previous one is dropped.
  int _token = 0;
  NativeMedia? _media;

  /// Whether playback is wanted, as last said by the app or the platform.
  bool _playIntent = false;

  /// The YouTube video that is open, and how far its ways of playing it
  /// have been tried.
  _YoutubeSession? _youtube;

  /// A failure decided here, not by the platform: it stays although the
  /// platform reports a player with nothing open.
  NativePlayerError? _localError;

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
    _playIntent = autoPlay;
    _localError = null;
    _dropYoutube();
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
    if (media.isYoutube) {
      await _openYoutube(media, token);
      return;
    }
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

  // ---------------------------------------------------------------------------
  // YouTube
  // ---------------------------------------------------------------------------

  /// How many times a YouTube video is opened again another way after the
  /// platform failed to play it, before the failure is reported.
  static const _youtubeRecoveries = 3;

  /// A recovery that held for this long is forgotten: the next failure is a
  /// new one (signed URLs that expired during a long pause, for example).
  static const _youtubeRecoveryMemory = Duration(minutes: 5);

  /// How long a video may stand still after YouTube refused one of its
  /// files before that counts as the reason.
  @visibleForTesting
  static Duration youtubeRefusalPatience = const Duration(milliseconds: 1200);

  /// How close to the part of a video that YouTube refuses the picture may
  /// come before that part is taken care of.
  static const _youtubeEdge = Duration(milliseconds: 400);

  /// How far into the beginning of a video, which is all that YouTube
  /// handed out, it is asked whether the rest can be had.
  @visibleForTesting
  static Duration youtubeBetterAfter = const Duration(seconds: 12);

  /// Looks the streams of a YouTube [media] up and opens the best way of
  /// playing them that has not failed yet.
  ///
  /// The position and whether to play are read when the platform is handed
  /// the media, not before: a `seek` or `pause` made during the lookup
  /// counts.
  Future<void> _openYoutube(NativeMedia media, int token) async {
    final id = NativeYoutube.videoId(media.uri);
    if (id == null) {
      await _failYoutube(
        token,
        NativePlayerError.youtubeUnavailable,
        'Not a YouTube video: ${media.uri}',
      );
      return;
    }
    final session = _youtube ??= _YoutubeSession(id);
    // Streams of which nothing can be read are replaced before the
    // platform has failed at every one of them.
    session.dead ??= YoutubeResolver.instance.dead.listen((streams) {
      if (_disposed || !identical(_youtube, session)) return;
      if (!identical(session.streams, streams)) return;
      const message = 'YouTube refused the streams it handed out.';
      if (_recoverYoutube(message)) return;
      unawaited(
        _failYoutube(_token, NativePlayerError.youtubeBlocked, message),
      );
    });
    try {
      // After the beginning that YouTube hands out has been played, only
      // an answer of the other kind will do: it was asked for ahead of
      // time, so that the video does not wait for it here.
      final asked = session.better;
      session.better = null;
      final lookup =
          await (asked ??
              YoutubeResolver.instance.lookup(
                id,
                better: session.pastTheBeginning,
              ));
      if (_disposed || token != _token) return;
      final streams = lookup.streams;
      if (streams == null) {
        await _failYoutube(token, switch (lookup.failure) {
          YoutubeFailure.unavailable => NativePlayerError.youtubeUnavailable,
          YoutubeFailure.network => NativePlayerError.youtubeNetwork,
          _ => NativePlayerError.youtubeBlocked,
        }, lookup.reason ?? 'YouTube handed out no streams.');
        return;
      }
      if (streams.isLimited && session.pastTheBeginning) {
        // The beginning has been played, and YouTube still hands out no
        // more than that: nothing is left to play.
        await _failYoutube(
          token,
          NativePlayerError.youtubeBlocked,
          'YouTube hands out only the beginning of this video.',
        );
        return;
      }
      if (!identical(session.streams, streams)) {
        session
          ..streams = streams
          ..failed.clear();
      }
      final route = _youtubeRoutes(
        media,
        streams,
      ).where((r) => !session.failed.contains(r)).firstOrNull;
      if (route == null) {
        YoutubeResolver.instance.forget(id, distrust: !streams.isLimited);
        await _failYoutube(
          token,
          NativePlayerError.youtubeBlocked,
          session.lastFailure ?? 'The streams could not be played.',
        );
        return;
      }
      session.route = route;
      final platformMedia = await _youtubeMedia(media, streams, route);
      if (_disposed || token != _token) return;
      await _invoke<void>('open', {
        'token': token,
        'media': platformMedia,
        'startMs': value.isLive ? 0 : value.position.inMilliseconds,
        'autoPlay': _playIntent,
      });
      if (_disposed || token != _token) return;
      if (streams.isLimited && route == YoutubeRoute.progressive) {
        _askForBetter(session);
      }
    } on Object catch (error) {
      await _failYoutube(token, NativePlayerError.youtubeBlocked, '$error');
    }
  }

  /// While the beginning of a video plays, which is all that YouTube has
  /// handed out of it, asks for an answer of the other kind: by the time
  /// the beginning is over, it is known whether the rest can be played.
  void _askForBetter(_YoutubeSession session) {
    session.betterTimer?.cancel();
    session.betterTimer = Timer(youtubeBetterAfter, () {
      if (_disposed || !identical(_youtube, session)) return;
      session.better ??= YoutubeResolver.instance.lookup(
        session.id,
        better: true,
      );
    });
  }

  /// Forgets the YouTube video that was open, and what was still under
  /// way for it.
  void _dropYoutube() {
    _youtube?.betterTimer?.cancel();
    unawaited(_youtube?.dead?.cancel());
    _youtube = null;
    _refusalTimer?.cancel();
    _refusalTimer = null;
  }

  /// The proxy was refused a file of the open video by YouTube: its links
  /// have expired, or the part asked for is withheld.
  void _onRefused(ChunkRefusal refusal) {
    final session = _youtube;
    if (_disposed || session == null) return;
    if (!session.served.contains(refusal.url)) return;
    session.refusal = 'YouTube refused a file: HTTP ${refusal.status}';
    final until = refusal.until;
    final known = session.playableUntil;
    if (until != null && (known == null || until < known)) {
      session.playableUntil = until;
    }
    _watchRefusal();
  }

  /// Acts on a file that YouTube refused, once the video has stood still
  /// for [youtubeRefusalPatience].
  ///
  /// A player of an HLS stream does not always fail on a refused part: it
  /// may wait and ask again, for ever, so the refusal has to count as its
  /// failure. But it also reads far ahead of what it shows, and what it
  /// has read still plays: nothing is done about a refusal while the
  /// picture moves, or stops for a moment for a reason of its own.
  void _watchRefusal() {
    final session = _youtube;
    if (session == null || session.refusal == null) {
      _refusalTimer?.cancel();
      _refusalTimer = null;
      return;
    }
    // Where the refused part starts is known, and the picture is there:
    // no need to let the player run into it and stand still first.
    final until = session.playableUntil;
    if (until != null &&
        value.status == NativePlayerStatus.ready &&
        value.position >= until - _youtubeEdge) {
      _actOnRefusal();
      return;
    }
    final stalled =
        value.status == NativePlayerStatus.loading ||
        (value.status == NativePlayerStatus.ready && value.isBuffering);
    if (!stalled) {
      _refusalTimer?.cancel();
      _refusalTimer = null;
      return;
    }
    _refusalTimer ??= Timer(youtubeRefusalPatience, _actOnRefusal);
  }

  void _actOnRefusal() {
    _refusalTimer?.cancel();
    _refusalTimer = null;
    final message = _youtube?.refusal;
    if (_disposed || message == null) return;
    if (_recoverYoutube(message)) return;
    unawaited(_failYoutube(_token, NativePlayerError.youtubeBlocked, message));
  }

  /// What the platform is given to play [streams] by [route].
  Future<Map<String, Object?>> _youtubeMedia(
    NativeMedia media,
    YoutubeStreams streams,
    YoutubeRoute route,
  ) async {
    final maxHeight = media.maxHeight ?? 1080;
    final metadata =
        media.metadata ??
        NativeMediaMetadata(
          title: streams.title,
          artist: streams.author,
          artworkUrl: streams.artworkUrl,
        );
    final common = <String, Object?>{
      'kind': 'network',
      'headers': const <String, String>{},
      'package': null,
      'metadata': metadata.toMap(),
      // The long side: a vertical video is as tall as a wide one is wide.
      'maxResolution': (maxHeight * 16 / 9).round(),
    };
    if (route == YoutubeRoute.hls) {
      return {...common, 'uri': streams.hlsUrl, 'audioUrl': null};
    }

    // Files are refused when asked for in one piece. Android fetches them in
    // small ranges inside the player; AVPlayer cannot, so on iOS a loopback
    // proxy does it.
    final quality = streams.pick(maxHeight)!;
    final audio = quality.hasAudio ? null : streams.audioUrl;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final proxy = ChunkProxyHost.instance;
      _refusals ??= proxy.refusals.listen(_onRefused);
      _youtube?.served = {
        for (final quality in streams.qualities) quality.url,
        ?streams.audioUrl,
      };
      final adaptive = quality.hasAudio
          ? const <YoutubeQuality>[]
          : streams.adaptive(maxHeight);
      if (adaptive.isNotEmpty) {
        // Picture and sound in separate files cut into fragments: AVPlayer
        // reads such a file from end to end before it shows anything. As an
        // HLS stream it starts at once, and can change the quality too.
        // A light one first, so the first picture comes quickly.
        final first = adaptive.firstWhere(
          (q) => q.height <= 480,
          orElse: () => adaptive.last,
        );
        return {
          ...common,
          'uri': await proxy.playlist(
            videos: [
              for (final q in [first, ...adaptive.where((q) => q != first)])
                ChunkedTrack(
                  url: q.url,
                  initEnd: q.index!.initEnd,
                  indexStart: q.index!.start,
                  indexEnd: q.index!.end,
                  bitrate: q.bitrate,
                  codecs: q.codecs,
                  width: q.width,
                  height: q.frameHeight,
                  frameRate: q.frameRate,
                ),
            ],
            audio: ChunkedTrack(
              url: streams.audioUrl!,
              initEnd: streams.audioIndex!.initEnd,
              indexStart: streams.audioIndex!.start,
              indexEnd: streams.audioIndex!.end,
              bitrate: streams.audioBitrate,
              codecs: streams.audioCodecs,
            ),
          ),
          'audioUrl': null,
        };
      }
      return {
        ...common,
        'uri': await proxy.wrap(quality.url),
        'audioUrl': audio == null ? null : await proxy.wrap(audio),
      };
    }
    final adaptive = quality.hasAudio
        ? const <YoutubeQuality>[]
        : streams.adaptive(maxHeight);
    if (adaptive.isNotEmpty) {
      // Picture and sound in separate files cut into fragments: described
      // by a manifest, ExoPlayer starts with a few fragments of the file
      // that suits the connection, and changes the quality as it goes.
      final manifest = youtubeDashManifest(streams, adaptive);
      return {
        ...common,
        'uri': Uri.dataFromString(
          manifest,
          mimeType: 'application/dash+xml',
          encoding: utf8,
          base64: true,
        ).toString(),
        'mimeType': 'application/dash+xml',
        'audioUrl': null,
        'chunkSize': ChunkProxy.defaultChunkSize,
      };
    }
    return {
      ...common,
      'uri': quality.url,
      'audioUrl': audio,
      'chunkSize': ChunkProxy.defaultChunkSize,
    };
  }

  /// The ways of playing [streams], the one that starts soonest first.
  ///
  /// Files cut into fragments start with a list of a kilobyte or two and
  /// the first fragments. YouTube's own manifest names every fragment of
  /// every quality, hundreds of kilobytes to read before the first picture,
  /// so it comes second: for when the files stop working.
  List<YoutubeRoute> _youtubeRoutes(NativeMedia media, YoutubeStreams streams) {
    final routes = streams.routes;
    if (streams.adaptive(media.maxHeight ?? 1080).isEmpty) return routes;
    return [
      YoutubeRoute.progressive,
      for (final route in routes)
        if (route != YoutubeRoute.progressive) route,
    ];
  }

  /// The platform failed to play the open media. When that is a YouTube
  /// video with another way left to play it, that way is opened where the
  /// first one stopped, and the failure is not reported. Answers whether
  /// the failure was taken care of.
  ///
  /// Every way is opened under a token of its own, so a failure that the
  /// platform reports twice (as an event and in its state) is seen once:
  /// the second report carries a token that is no longer current.
  bool _recoverYoutube(String message) {
    final media = _media;
    final session = _youtube;
    if (media == null || session == null || !media.isYoutube) return false;
    final now = DateTime.now();
    final last = session.recoveredAt;
    if (last != null && now.difference(last) > _youtubeRecoveryMemory) {
      session.recoveries = 0;
    }
    session
      ..lastFailure = message
      // The files of the way that failed are no longer watched.
      ..served = const {}
      ..refusal = null
      ..playableUntil = null;
    final failed = session.route;
    if (failed != null) session.failed.add(failed);
    final streams = session.streams;
    final limited = streams?.isLimited ?? false;
    if (failed == YoutubeRoute.progressive && limited) {
      // The end of the part that YouTube hands out was reached.
      session
        ..pastTheBeginning = true
        ..betterTimer?.cancel();
    }
    final routeLeft =
        streams != null &&
        streams.routes.any((r) => !session.failed.contains(r));
    final exhausted = session.recoveries >= _youtubeRecoveries;
    if (!routeLeft || exhausted) {
      // Every way these streams offer has failed: YouTube is asked again.
      // Another client first, unless these were the limited kind, which
      // every client is handed alike.
      YoutubeResolver.instance.forget(session.id, distrust: !limited);
    }
    if (exhausted) return false;
    session
      ..recoveries += 1
      ..recoveredAt = now;

    final token = ++_token;
    _update(
      value.copyWith(
        status: NativePlayerStatus.loading,
        isPlaying: _playIntent,
        isBuffering: true,
        error: () => null,
      ),
    );
    unawaited(_openYoutube(media, token));
    return true;
  }

  /// Reports a YouTube failure that the platform knows nothing about, and
  /// unloads whatever the platform still plays.
  Future<void> _failYoutube(int token, String code, String message) async {
    if (_disposed || token != _token) return;
    final error = NativePlayerError(code: code, message: message);
    _youtube?.betterTimer?.cancel();
    _refusalTimer?.cancel();
    _refusalTimer = null;
    _localError = error;
    _playIntent = false;
    _update(
      value.copyWith(
        status: NativePlayerStatus.error,
        isPlaying: false,
        isBuffering: false,
        error: () => error,
      ),
    );
    _events.add(NativePlayerErrorEvent(error));
    await _invoke<void>('stop', {'token': token});
  }

  /// Replaces how the open media is described in the system's media controls.
  Future<void> updateMetadata(NativeMediaMetadata metadata) =>
      _invoke<void>('setMetadata', {'metadata': metadata.toMap()});

  /// Stops playback and unloads the media. The player can [open] another one.
  Future<void> stop() async {
    final token = ++_token;
    _media = null;
    _playIntent = false;
    _localError = null;
    _dropYoutube();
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
  Future<void> play() {
    // A failed YouTube video is looked up again: its URLs may have expired.
    if (value.hasError && (_media?.isYoutube ?? false)) return retry();
    _playIntent = true;
    return _invoke<void>('play');
  }

  /// Pauses playback.
  Future<void> pause() {
    _playIntent = false;
    return _invoke<void>('pause');
  }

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
        var next = _merge(event);
        final failure = next.error;
        if (failure != null) {
          if (_recoverYoutube('${failure.code}: ${failure.message}')) return;
          next = next.copyWith(error: () => _reported(failure));
        } else {
          _playIntent = next.isPlaying;
          final local = _localError;
          if (local != null) {
            next = next.copyWith(
              status: NativePlayerStatus.error,
              error: () => local,
            );
          }
        }
        _update(next);
        _watchRefusal();
      case 'completed':
        _events.add(const NativePlayerCompletedEvent());
      case 'error':
        final token = event['token'];
        if (token is int && token != _token) return;
        final failure = NativePlayerError(
          code: event['code'] as String? ?? 'unknown',
          message: event['message'] as String? ?? '',
        );
        if (_recoverYoutube('${failure.code}: ${failure.message}')) return;
        _events.add(NativePlayerErrorEvent(_reported(failure)));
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

  /// A platform failure as the app is told about it: for a YouTube video,
  /// what matters is that the platform could not play what YouTube handed
  /// out, not how exactly it failed.
  NativePlayerError _reported(NativePlayerError failure) {
    if (!(_media?.isYoutube ?? false)) return failure;
    return NativePlayerError(
      code: NativePlayerError.youtubeBlocked,
      message: '${failure.code}: ${failure.message}',
    );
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
    unawaited(_refusals?.cancel());
    _dropYoutube();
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

/// How far the ways of playing one YouTube video have been tried.
class _YoutubeSession {
  _YoutubeSession(this.id);

  final String id;

  /// What YouTube handed out, and the way of playing it that is open.
  YoutubeStreams? streams;
  YoutubeRoute? route;

  /// The ways of playing [streams] that the platform failed at.
  final Set<YoutubeRoute> failed = {};

  /// The files the loopback proxy serves for the open way of playing, and
  /// what YouTube said when it refused one of them.
  Set<String> served = const {};
  String? refusal;

  /// Where the part of the video that YouTube refuses starts, once known.
  Duration? playableUntil;

  /// Whether files of which only the beginning is handed out were played
  /// up to where they are refused, and the answer of the other kind that
  /// was asked for while they played.
  bool pastTheBeginning = false;
  Future<YoutubeLookup>? better;
  Timer? betterTimer;

  /// Listens for [streams] turning out to be unreadable.
  StreamSubscription<YoutubeStreams>? dead;

  int recoveries = 0;
  DateTime? recoveredAt;
  String? lastFailure;
}

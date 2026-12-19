import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'native_player_tracks.dart';

/// Where a `NativePlayer` is in the life of its media.
enum NativePlayerStatus {
  /// Nothing is open.
  idle,

  /// A media was opened and is not ready to play yet.
  loading,

  /// The media can play.
  ready,

  /// The media played to its end.
  completed,

  /// The media could not be opened or played; see [NativePlayerValue.error].
  error,
}

/// Why playback failed.
@immutable
class NativePlayerError {
  /// Creates an error description.
  const NativePlayerError({required this.code, required this.message});

  /// A short, platform-specific identifier of the failure.
  final String code;

  /// A description meant for logs, not for end users.
  final String message;

  /// [code] when a YouTube video does not exist, is private or may not be
  /// played outside YouTube. No other player can show it either.
  static const youtubeUnavailable = 'youtube_unavailable';

  /// [code] when YouTube refused to hand the video out to this device or
  /// network, or the streams it handed out could not be played. YouTube's
  /// own embedded player may still be able to show the video.
  static const youtubeBlocked = 'youtube_blocked';

  /// [code] when YouTube could not be reached.
  static const youtubeNetwork = 'youtube_network';

  /// Whether a `NativeMedia.youtube` failed for a reason that is YouTube's,
  /// not the player's.
  bool get isYoutube => code.startsWith('youtube_');

  @override
  bool operator ==(Object other) =>
      other is NativePlayerError &&
      other.code == code &&
      other.message == message;

  @override
  int get hashCode => Object.hash(code, message);

  @override
  String toString() => 'NativePlayerError($code, $message)';
}

/// An immutable snapshot of a `NativePlayer`.
@immutable
class NativePlayerValue {
  /// Creates a snapshot. Every field has the value of a player with nothing
  /// open.
  const NativePlayerValue({
    this.status = NativePlayerStatus.idle,
    this.isPlaying = false,
    this.isBuffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
    this.speed = 1,
    this.volume = 1,
    this.isLooping = false,
    this.isLive = false,
    this.size,
    this.rotationQuarterTurns = 0,
    this.error,
    this.backgroundPlayback = false,
    this.pictureInPicture = false,
    this.autoEnterPictureInPicture = true,
    this.isPictureInPictureAvailable = false,
    this.isInPictureInPicture = false,
    this.chapters = const [],
    this.qualities = const [],
    this.quality,
    this.subtitleTracks = const [],
    this.subtitleTrack,
    this.subtitleText,
  });

  /// Where the player is in the life of its media.
  final NativePlayerStatus status;

  /// Whether playback is wanted: true from `play()` until `pause()`, the end
  /// of the media or a failure. It stays true while the player waits for
  /// data, so this is what a play / pause button shows.
  final bool isPlaying;

  /// Whether the player is waiting for data.
  final bool isBuffering;

  /// The current position.
  final Duration position;

  /// The length of the media, or [Duration.zero] while unknown and for live
  /// streams.
  final Duration duration;

  /// How far the media is loaded.
  final Duration buffered;

  /// The playback rate; 1 is normal speed.
  final double speed;

  /// The volume from 0 (silent) to 1 (full).
  final double volume;

  /// Whether the media starts over when it ends.
  final bool isLooping;

  /// Whether the media is a live stream.
  final bool isLive;

  /// The size of the picture as displayed, or null before it is known and
  /// for audio-only media.
  final Size? size;

  /// Quarter turns the Android texture has to be rotated by; used by
  /// `NativePlayerView`.
  final int rotationQuarterTurns;

  /// Why playback failed, when [status] is [NativePlayerStatus.error].
  final NativePlayerError? error;

  /// Whether sound continues after the app left the screen.
  final bool backgroundPlayback;

  /// Whether picture-in-picture is allowed.
  final bool pictureInPicture;

  /// Whether leaving the app while the video plays enters picture-in-picture
  /// on its own.
  final bool autoEnterPictureInPicture;

  /// Whether picture-in-picture can start right now: it is allowed, the
  /// device and the app support it, and there is a picture to show.
  final bool isPictureInPictureAvailable;

  /// Whether the video is in the picture-in-picture window.
  final bool isInPictureInPicture;

  /// The parts of the media, in order: those given with the media, or the
  /// ones a YouTube video lists in its description. Empty without any.
  final List<NativePlayerChapter> chapters;

  /// The resolutions the media can be played in, best first. Empty for a
  /// media that comes in one resolution only, and until the stream has told.
  final List<NativeVideoQuality> qualities;

  /// The resolution chosen with `NativePlayer.setQuality`, or null while
  /// the player picks one by the connection. What is on screen right now is
  /// [size].
  final NativeVideoQuality? quality;

  /// The subtitles the media can be watched with: tracks of the stream,
  /// files given with the media and captions of a YouTube video.
  final List<NativeSubtitleTrack> subtitleTracks;

  /// The subtitles chosen with `NativePlayer.setSubtitleTrack`, or null
  /// while they are off.
  final NativeSubtitleTrack? subtitleTrack;

  /// What the chosen subtitles say right now; lines are set apart by `\n`.
  /// Null while nothing is said. `NativePlayerSubtitles` draws it.
  final String? subtitleText;

  /// The chapter that is playing, or null without chapters.
  NativePlayerChapter? get chapter => chapterAt(position);

  /// The chapter that [position] is in, or null without chapters.
  NativePlayerChapter? chapterAt(Duration position) {
    NativePlayerChapter? found;
    for (final chapter in chapters) {
      if (chapter.start > position) break;
      found = chapter;
    }
    return found;
  }

  /// Whether a media is open, in any state but failed.
  bool get hasMedia =>
      status != NativePlayerStatus.idle && status != NativePlayerStatus.error;

  /// Whether the media played to its end.
  bool get isCompleted => status == NativePlayerStatus.completed;

  /// Whether playback failed.
  bool get hasError => status == NativePlayerStatus.error;

  /// Width over height of the picture; 16:9 until the size is known.
  double get aspectRatio {
    final size = this.size;
    if (size == null || size.width <= 0 || size.height <= 0) return 16 / 9;
    return size.width / size.height;
  }

  /// A copy of this snapshot with the given fields replaced. Fields that
  /// can be null take a function, so they can be set to null.
  NativePlayerValue copyWith({
    NativePlayerStatus? status,
    bool? isPlaying,
    bool? isBuffering,
    Duration? position,
    Duration? duration,
    Duration? buffered,
    double? speed,
    double? volume,
    bool? isLooping,
    bool? isLive,
    ValueGetter<Size?>? size,
    int? rotationQuarterTurns,
    ValueGetter<NativePlayerError?>? error,
    bool? backgroundPlayback,
    bool? pictureInPicture,
    bool? autoEnterPictureInPicture,
    bool? isPictureInPictureAvailable,
    bool? isInPictureInPicture,
    List<NativePlayerChapter>? chapters,
    List<NativeVideoQuality>? qualities,
    ValueGetter<NativeVideoQuality?>? quality,
    List<NativeSubtitleTrack>? subtitleTracks,
    ValueGetter<NativeSubtitleTrack?>? subtitleTrack,
    ValueGetter<String?>? subtitleText,
  }) => NativePlayerValue(
    status: status ?? this.status,
    isPlaying: isPlaying ?? this.isPlaying,
    isBuffering: isBuffering ?? this.isBuffering,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    buffered: buffered ?? this.buffered,
    speed: speed ?? this.speed,
    volume: volume ?? this.volume,
    isLooping: isLooping ?? this.isLooping,
    isLive: isLive ?? this.isLive,
    size: size != null ? size() : this.size,
    rotationQuarterTurns: rotationQuarterTurns ?? this.rotationQuarterTurns,
    error: error != null ? error() : this.error,
    backgroundPlayback: backgroundPlayback ?? this.backgroundPlayback,
    pictureInPicture: pictureInPicture ?? this.pictureInPicture,
    autoEnterPictureInPicture:
        autoEnterPictureInPicture ?? this.autoEnterPictureInPicture,
    isPictureInPictureAvailable:
        isPictureInPictureAvailable ?? this.isPictureInPictureAvailable,
    isInPictureInPicture: isInPictureInPicture ?? this.isInPictureInPicture,
    chapters: chapters ?? this.chapters,
    qualities: qualities ?? this.qualities,
    quality: quality != null ? quality() : this.quality,
    subtitleTracks: subtitleTracks ?? this.subtitleTracks,
    subtitleTrack: subtitleTrack != null ? subtitleTrack() : this.subtitleTrack,
    subtitleText: subtitleText != null ? subtitleText() : this.subtitleText,
  );

  @override
  bool operator ==(Object other) =>
      other is NativePlayerValue &&
      other.status == status &&
      other.isPlaying == isPlaying &&
      other.isBuffering == isBuffering &&
      other.position == position &&
      other.duration == duration &&
      other.buffered == buffered &&
      other.speed == speed &&
      other.volume == volume &&
      other.isLooping == isLooping &&
      other.isLive == isLive &&
      other.size == size &&
      other.rotationQuarterTurns == rotationQuarterTurns &&
      other.error == error &&
      other.backgroundPlayback == backgroundPlayback &&
      other.pictureInPicture == pictureInPicture &&
      other.autoEnterPictureInPicture == autoEnterPictureInPicture &&
      other.isPictureInPictureAvailable == isPictureInPictureAvailable &&
      other.isInPictureInPicture == isInPictureInPicture &&
      listEquals(other.chapters, chapters) &&
      listEquals(other.qualities, qualities) &&
      other.quality == quality &&
      listEquals(other.subtitleTracks, subtitleTracks) &&
      other.subtitleTrack == subtitleTrack &&
      other.subtitleText == subtitleText;

  @override
  int get hashCode => Object.hash(
    status,
    isPlaying,
    isBuffering,
    position,
    duration,
    buffered,
    speed,
    volume,
    isLooping,
    isLive,
    size,
    rotationQuarterTurns,
    error,
    backgroundPlayback,
    pictureInPicture,
    autoEnterPictureInPicture,
    isPictureInPictureAvailable,
    isInPictureInPicture,
    Object.hash(
      Object.hashAll(chapters),
      Object.hashAll(qualities),
      quality,
      Object.hashAll(subtitleTracks),
      subtitleTrack,
      subtitleText,
    ),
  );

  @override
  String toString() =>
      'NativePlayerValue(status: ${status.name}, isPlaying: $isPlaying, '
      'isBuffering: $isBuffering, position: $position, duration: $duration, '
      'buffered: $buffered, speed: $speed, volume: $volume, '
      'isLooping: $isLooping, isLive: $isLive, size: $size, error: $error, '
      'backgroundPlayback: $backgroundPlayback, '
      'pictureInPicture: $pictureInPicture, '
      'autoEnterPictureInPicture: $autoEnterPictureInPicture, '
      'isPictureInPictureAvailable: $isPictureInPictureAvailable, '
      'isInPictureInPicture: $isInPictureInPicture, '
      'chapters: ${chapters.length}, qualities: $qualities, '
      'quality: $quality, subtitleTracks: $subtitleTracks, '
      'subtitleTrack: $subtitleTrack, subtitleText: $subtitleText)';
}

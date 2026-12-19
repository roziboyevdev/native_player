import 'package:flutter/foundation.dart';

import 'native_player_tracks.dart';

/// What a [NativeMedia] is shown as in the system's media controls: the lock
/// screen, Control Center, the Android media notification and Bluetooth
/// displays.
@immutable
class NativeMediaMetadata {
  /// Creates the description of a media.
  const NativeMediaMetadata({
    this.title,
    this.artist,
    this.album,
    this.artworkUrl,
  });

  /// The title, for example the name of the video.
  final String? title;

  /// The author, channel or artist.
  final String? artist;

  /// The album, playlist or show the media belongs to.
  final String? album;

  /// An `http(s)` or `file` URL of the cover image.
  final String? artworkUrl;

  /// The channel representation of this metadata.
  Map<String, Object?> toMap() => {
    'title': title,
    'artist': artist,
    'album': album,
    'artworkUrl': artworkUrl,
  };

  @override
  bool operator ==(Object other) =>
      other is NativeMediaMetadata &&
      other.title == title &&
      other.artist == artist &&
      other.album == album &&
      other.artworkUrl == artworkUrl;

  @override
  int get hashCode => Object.hash(title, artist, album, artworkUrl);

  @override
  String toString() =>
      'NativeMediaMetadata(title: $title, artist: $artist, album: $album, '
      'artworkUrl: $artworkUrl)';
}

/// Something a `NativePlayer` can play.
///
/// ```dart
/// NativeMedia.network(
///   'https://example.com/movie.m3u8',
///   metadata: NativeMediaMetadata(title: 'Movie'),
/// );
/// NativeMedia.file('/storage/emulated/0/Movies/clip.mp4');
/// NativeMedia.asset('assets/intro.mp4');
/// NativeMedia.youtube('https://youtu.be/aqz-KE-bpKQ');
/// ```
@immutable
class NativeMedia {
  /// A media loaded over the network: progressive files (MP4, WebM on
  /// Android), HLS, and DASH on Android.
  ///
  /// A video-only [url] can be joined with a separate [audioUrl]; both are
  /// then played in sync as one media. [headers] are sent with every request
  /// for [url] and [audioUrl].
  const NativeMedia.network(
    String url, {
    this.audioUrl,
    this.headers = const {},
    this.metadata,
    this.chapters = const [],
    this.subtitles = const [],
  }) : uri = url,
       _kind = _Kind.network,
       package = null,
       maxHeight = null;

  /// A media stored on the device at the absolute [path].
  const NativeMedia.file(
    String path, {
    this.metadata,
    this.chapters = const [],
    this.subtitles = const [],
  }) : uri = path,
       _kind = _Kind.file,
       audioUrl = null,
       headers = const {},
       package = null,
       maxHeight = null;

  /// A media bundled with the app as a Flutter asset. [package] is the
  /// package that declares the asset, when it is not the app itself.
  const NativeMedia.asset(
    String name, {
    this.package,
    this.metadata,
    this.chapters = const [],
    this.subtitles = const [],
  }) : uri = name,
       _kind = _Kind.asset,
       audioUrl = null,
       headers = const {},
       maxHeight = null;

  /// A YouTube video, played by the platform's own player: there is no web
  /// view, so picture-in-picture, background playback, your own controls and
  /// everything else work as with any other media.
  ///
  /// [video] is the id of the video (`aqz-KE-bpKQ`) or any link to it:
  /// `youtu.be/…`, `youtube.com/watch?v=…`, `/shorts/…`, `/live/…`,
  /// `/embed/…`.
  ///
  /// The picture is never larger than [maxHeight] (720 means 1280×720, or
  /// 720×1280 for a vertical video). Without [metadata], the title, channel
  /// and thumbnail of the video are shown in the system's media controls.
  ///
  /// YouTube sometimes refuses to hand a video out to anything but its own
  /// player. The player then fails with a `NativePlayerError` whose
  /// `isYoutube` is true; see the README for what to do then.
  const NativeMedia.youtube(
    String video, {
    int this.maxHeight = 1080,
    this.metadata,
    this.chapters = const [],
    this.subtitles = const [],
  }) : assert(maxHeight > 0, 'maxHeight must be positive'),
       uri = video,
       _kind = _Kind.youtube,
       audioUrl = null,
       headers = const {},
       package = null;

  final _Kind _kind;

  /// The URL, file path or asset name, depending on the constructor used.
  final String uri;

  /// The separate audio stream of a video-only network media.
  final String? audioUrl;

  /// HTTP headers sent with the requests of a network media.
  final Map<String, String> headers;

  /// The package that declares an asset media.
  final String? package;

  /// The largest picture height of a YouTube media; null for the others.
  final int? maxHeight;

  /// Whether this is a [NativeMedia.youtube].
  bool get isYoutube => _kind == _Kind.youtube;

  /// How the media is described in the system's media controls.
  final NativeMediaMetadata? metadata;

  /// The parts of the media, in order, for the seek bar and a list of
  /// chapters. A YouTube video without them brings its own: the timestamps
  /// of its description.
  final List<NativePlayerChapter> chapters;

  /// Subtitle files that come with the media. They are offered next to the
  /// subtitles of the stream itself and the captions of a YouTube video.
  final List<NativeSubtitle> subtitles;

  /// The channel representation of this media.
  Map<String, Object?> toMap() => {
    'kind': _kind.name,
    'uri': uri,
    'audioUrl': audioUrl,
    'headers': headers,
    'package': package,
    'metadata': metadata?.toMap(),
  };

  @override
  bool operator ==(Object other) =>
      other is NativeMedia &&
      other._kind == _kind &&
      other.uri == uri &&
      other.audioUrl == audioUrl &&
      other.package == package &&
      other.maxHeight == maxHeight &&
      other.metadata == metadata &&
      listEquals(other.chapters, chapters) &&
      listEquals(other.subtitles, subtitles) &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode =>
      Object.hash(_kind, uri, audioUrl, package, maxHeight, metadata);

  @override
  String toString() => 'NativeMedia.${_kind.name}($uri)';
}

enum _Kind { network, file, asset, youtube }

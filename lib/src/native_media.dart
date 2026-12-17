import 'package:flutter/foundation.dart';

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
  }) : uri = url,
       _kind = _Kind.network,
       package = null;

  /// A media stored on the device at the absolute [path].
  const NativeMedia.file(String path, {this.metadata})
    : uri = path,
      _kind = _Kind.file,
      audioUrl = null,
      headers = const {},
      package = null;

  /// A media bundled with the app as a Flutter asset. [package] is the
  /// package that declares the asset, when it is not the app itself.
  const NativeMedia.asset(String name, {this.package, this.metadata})
    : uri = name,
      _kind = _Kind.asset,
      audioUrl = null,
      headers = const {};

  final _Kind _kind;

  /// The URL, file path or asset name, depending on the constructor used.
  final String uri;

  /// The separate audio stream of a video-only network media.
  final String? audioUrl;

  /// HTTP headers sent with the requests of a network media.
  final Map<String, String> headers;

  /// The package that declares an asset media.
  final String? package;

  /// How the media is described in the system's media controls.
  final NativeMediaMetadata? metadata;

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
      other.metadata == metadata &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode => Object.hash(_kind, uri, audioUrl, package, metadata);

  @override
  String toString() => 'NativeMedia.${_kind.name}($uri)';
}

enum _Kind { network, file, asset }

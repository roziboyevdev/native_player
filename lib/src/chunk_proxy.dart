import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

/// One fragment of a file: where it starts, how many bytes it has and how
/// long it lasts.
typedef ChunkedFragment = ({int offset, int size, double seconds});

/// A file that upstream refused to hand out: its [url], the HTTP [status],
/// and, for a file cut into fragments, [until] where in it the picture or
/// sound can be played: the time at which the refused part starts.
typedef ChunkRefusal = ({String url, int status, Duration? until});

/// One file of a video that is cut into fragments: where it is, where the
/// list of its fragments is, and what a player needs to know to choose it.
class ChunkedTrack {
  /// Creates the description of a file.
  const ChunkedTrack({
    required this.url,
    required this.initEnd,
    required this.indexStart,
    required this.indexEnd,
    required this.bitrate,
    this.codecs,
    this.width,
    this.height,
    this.frameRate,
  });

  /// Where the file is.
  final String url;

  /// The last byte of the file's header.
  final int initEnd;

  /// The first and last byte of the list of fragments (the `sidx` box).
  final int indexStart;
  final int indexEnd;

  /// Bits a second, at most.
  final int bitrate;

  /// The codec, as in `avc1.4d401f`.
  final String? codecs;

  /// The size of the picture; null for sound.
  final int? width;
  final int? height;

  /// Frames a second; null for sound.
  final int? frameRate;
}

/// A loopback HTTP server between AVPlayer and a server that refuses large
/// byte ranges.
///
/// YouTube's `googlevideo.com` answers `403` to a request for more than a
/// few megabytes of a file, and AVPlayer cannot be told to ask for less: it
/// requests the rest of the file in one go. The player therefore talks to
/// this server, which serves whatever range it asks for by fetching it
/// upstream in [chunkSize] pieces.
///
/// A video whose picture and sound are separate files cut into fragments is
/// served as an HLS stream made up on the spot ([playlist]): AVPlayer would
/// otherwise read such a file from end to end before it shows anything.
///
/// Android does not need it: there the same is done inside ExoPlayer's own
/// data source.
class ChunkProxy {
  /// Creates a proxy. Nothing listens until the first [wrap].
  ChunkProxy({
    this.chunkSize = defaultChunkSize,
    this.onRefused,
    this.refusalHold = const Duration(minutes: 2),
    this.upstreamDelay = Duration.zero,
  });

  /// Added before every request upstream, to stand in for a slow network.
  final Duration upstreamDelay;

  /// Called when upstream refuses to hand a file out: the URL has expired,
  /// or that part of the file is withheld.
  ///
  /// The player is not told for [refusalHold]: to it, the part is merely
  /// slow to come. Told at once, a player of an HLS stream throws away
  /// what it has read ahead and plays the last seconds again and again,
  /// while what it has read plays to the end when it is left alone. Whoever
  /// listens here decides what happens when that end is reached.
  final void Function(ChunkRefusal refusal)? onRefused;

  /// How long the answer to a refused request is held back.
  final Duration refusalHold;

  /// Small enough for YouTube in every case seen: it refuses ranges of
  /// several megabytes, and of a file it hands out only in part, a range
  /// that reaches past the part it does hand out.
  static const defaultChunkSize = 1024 * 1024;

  /// Registered URLs kept for seeking; old ones are dropped first.
  static const _maxEntries = 256;

  /// How much of a video [playlist] reads ahead of the player, from where
  /// it starts: enough for AVPlayer to start without asking upstream.
  static const readAheadTime = Duration(seconds: 10);

  /// At most this much of one file is read ahead.
  static const readAheadBytes = 2 * 1024 * 1024;

  /// Bytes read ahead are kept for the most recent files, up to this much
  /// for all of them together.
  static const _maxAheadBytes = 24 * 1024 * 1024;

  /// The size of the ranges asked upstream.
  final int chunkSize;

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    // A connection that is kept costs nothing; a new one costs a few round
    // trips before the first byte. The next video usually comes from the
    // same server.
    ..idleTimeout = const Duration(minutes: 1);

  /// Other apps on the device can reach the loopback interface too; without
  /// this in the path they get nothing.
  final String _secret = _randomSecret();
  final Map<int, _Entry> _entries = {};

  /// The files with bytes read ahead, least recent first.
  final Set<_File> _aheadFiles = <_File>{};

  /// The headers and lists of fragments read by [prepare], by URL, least
  /// recent first.
  final Map<String, _Ahead> _prepared = {};
  static const _maxPrepared = 32;
  int _nextId = 0;
  HttpServer? _server;
  Future<HttpServer>? _starting;

  static String _randomSecret() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  /// Starts listening ahead of the first [wrap] or [playlist].
  Future<void> start() async {
    await _start();
  }

  /// The local URL that the player opens instead of [url].
  ///
  /// It ends in the container's extension, and the response carries its
  /// MIME type: AVPlayer refuses a stream it cannot tell the type of.
  Future<String> wrap(String url) async {
    final server = await _start();
    return _address(server, _add(_File(url)));
  }

  /// The local URL of an HLS stream that plays one of [videos] together
  /// with [audio], switching between the videos as the connection allows.
  /// The player starts with the first of them.
  ///
  /// The headers and lists of fragments of the sound and of the first
  /// video are read at once, in one request each, ahead of the player that
  /// will ask for them first, and so are their fragments from [start] on,
  /// for [readAheadTime]: the player starts without waiting for a round
  /// trip upstream for each of them. Those of the other videos are read
  /// when their playlists are first opened.
  Future<String> playlist({
    required List<ChunkedTrack> videos,
    required ChunkedTrack audio,
    Duration start = Duration.zero,
  }) async {
    final server = await _start();
    final soundEntry = _Media(audio, _add(_File(audio.url)), readFrom: start);
    final sound = _add(soundEntry);
    unawaited(_playlistOf(soundEntry));
    final lines = [
      '#EXTM3U',
      '#EXT-X-VERSION:7',
      '#EXT-X-INDEPENDENT-SEGMENTS',
      '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="audio",DEFAULT=YES,'
          'AUTOSELECT=YES,URI="$sound.m3u8"',
    ];
    for (final video in videos) {
      final first = identical(video, videos.first);
      final entry = _Media(
        video,
        _add(_File(video.url)),
        readFrom: first ? start : null,
      );
      if (first) unawaited(_playlistOf(entry));
      final codecs = [video.codecs, audio.codecs].nonNulls.join(',');
      lines
        ..add(
          [
            '#EXT-X-STREAM-INF:BANDWIDTH=${video.bitrate + audio.bitrate}',
            if (codecs.isNotEmpty) 'CODECS="$codecs"',
            if (video.width != null && video.height != null)
              'RESOLUTION=${video.width}x${video.height}',
            if (video.frameRate != null) 'FRAME-RATE=${video.frameRate}.000',
            'AUDIO="audio"',
          ].join(','),
        )
        ..add('${_add(entry)}.m3u8');
    }
    return _address(server, _add(_Master('${lines.join('\n')}\n')));
  }

  /// Reads the header and the list of fragments of each of [tracks] ahead
  /// of a [playlist] with them, which then has them at once. Also opens
  /// the connections to the server of the files, which the playlist then
  /// does not wait for. Completes when they have been read; never throws.
  Future<void> prepare(List<ChunkedTrack> tracks) async {
    final reading = <Future<int>>[];
    for (final track in tracks) {
      if (_prepared.containsKey(track.url)) continue;
      final head = _prepared[track.url] = _Ahead(0, track.indexEnd);
      reading.add(_fill(track.url, head));
    }
    while (_prepared.length > _maxPrepared) {
      _prepared.remove(_prepared.keys.first);
    }
    await reading.wait;
  }

  int _add(_Entry entry) {
    final id = _nextId++;
    _entries[id] = entry;
    while (_entries.length > _maxEntries) {
      final dropped = _entries.remove(_entries.keys.first);
      if (dropped is _File) _aheadFiles.remove(dropped);
    }
    return id;
  }

  String _address(HttpServer server, int id) =>
      'http://${server.address.address}:${server.port}'
      '/$_secret/${_name(id)}';

  /// `<id>.<extension>`: what the entry with [id] is called in URLs.
  String _name(int id) => switch (_entries[id]) {
    _File(:final url) => switch (_mime(url)) {
      ContentType(subType: 'webm') => '$id.webm',
      ContentType(primaryType: 'audio') => '$id.m4a',
      _ => '$id.mp4',
    },
    _ => '$id.m3u8',
  };

  /// Stops listening. The proxy starts again with the next [wrap].
  Future<void> close() async {
    final server = _server;
    _server = null;
    _starting = null;
    await server?.close(force: true);
  }

  /// YouTube states the type in the URL itself (`mime=video%2Fmp4`).
  static ContentType _mime(String url) {
    final mime = Uri.parse(url).queryParameters['mime'];
    if (mime != null) {
      try {
        final type = ContentType.parse(mime);
        if (type.subType.isNotEmpty) return type;
      } on Object {
        // Not a MIME type: assume the usual one.
      }
    }
    return ContentType('video', 'mp4');
  }

  /// iOS may close the listening socket while the app is suspended; the
  /// server is then bound again (on a new port) for the next [wrap].
  Future<HttpServer> _start() async {
    final server = _server;
    if (server != null) {
      if (await _accepts(server)) return server;
      _drop(server);
    }
    return _starting ??= HttpServer.bind(InternetAddress.loopbackIPv4, 0).then((
      bound,
    ) {
      _server = bound;
      bound.listen(
        _serve,
        onError: (Object _) => _drop(bound),
        onDone: () => _drop(bound),
      );
      return bound;
    });
  }

  void _drop(HttpServer server) {
    if (!identical(_server, server)) return;
    _server = null;
    _starting = null;
    unawaited(server.close(force: true).catchError((Object _) => server));
  }

  static Future<bool> _accepts(HttpServer server) async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
        timeout: const Duration(milliseconds: 300),
      );
      socket.destroy();
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    // `/<secret>/<id>.<extension>`
    final segments = request.uri.pathSegments;
    final id = segments.length == 2 && segments.first == _secret
        ? int.tryParse(segments.last.split('.').first)
        : null;
    final entry = id == null ? null : _entries[id];
    switch (entry) {
      case null:
        response.statusCode = HttpStatus.notFound;
        await response.close();
      case _Master(:final text):
        await _sendPlaylist(request, text);
      case _Media():
        await _sendPlaylist(request, await _playlistOf(entry));
      case _File():
        await _serveFile(request, entry);
    }
  }

  /// The playlist of [media], made once. A failure is not kept: the player
  /// asks again, and upstream may answer then.
  Future<String?> _playlistOf(_Media media) {
    final made = media.text;
    if (made != null) return made;
    final making = _mediaPlaylist(media);
    media.text = making;
    unawaited(
      making.then((text) {
        if (text == null && identical(media.text, making)) media.text = null;
      }),
    );
    return making;
  }

  Future<void> _sendPlaylist(HttpRequest request, String? text) async {
    final response = request.response;
    try {
      if (text == null) {
        response.statusCode = HttpStatus.badGateway;
      } else {
        final bytes = utf8.encode(text);
        response
          ..headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          )
          ..contentLength = bytes.length;
        if (request.method != 'HEAD') response.add(bytes);
      }
      await response.close();
    } on Object {
      // The player closed the connection.
    }
  }

  /// The playlist of one file: its header, then each fragment as a range
  /// of bytes. Null when the list of fragments cannot be had.
  ///
  /// The file's header and the list sit next to each other at its start,
  /// and are read in one request, which the player's request for the
  /// header is then answered from.
  Future<String?> _mediaPlaylist(_Media media) async {
    final track = media.track;
    try {
      final file = _entries[media.file];
      if (file is! _File) return null;
      final prepared = _prepared.remove(track.url);
      if (prepared != null && file.aheadAt(0) == null) {
        file.ahead.add(prepared);
        if (await prepared.bytes == null) file.ahead.remove(prepared);
      }
      final status = await _readAhead(file, [(0, track.indexEnd)]);
      if (status != HttpStatus.partialContent) {
        _refused(file, 0, status);
        return null;
      }
      final head = file.aheadAt(track.indexStart);
      final bytes = await head?.bytes;
      if (head == null || bytes == null) return null;
      final fragments = fragmentsOf(
        Uint8List.sublistView(
          bytes,
          track.indexStart - head.start,
          track.indexEnd - head.start + 1,
        ),
        // What the list counts from: the byte after it.
        anchor: track.indexEnd + 1,
      );
      if (fragments == null) return null;
      file.fragments = fragments;
      final from = media.readFrom;
      if (from != null) unawaited(_readAhead(file, _startOf(fragments, from)));
      return _playlistText(
        fragments,
        initLength: track.initEnd + 1,
        file: _name(media.file),
      );
    } on Object {
      return null;
    }
  }

  /// The byte ranges of the fragments that play from [from] on, for
  /// [readAheadTime] and at most [readAheadBytes].
  static List<(int, int)> _startOf(
    List<ChunkedFragment> fragments,
    Duration from,
  ) {
    final wanted = from.inMicroseconds / 1e6;
    final ranges = <(int, int)>[];
    var at = 0.0;
    var seconds = 0.0;
    var bytes = 0;
    for (final fragment in fragments) {
      final end = at + fragment.seconds;
      at = end;
      if (end <= wanted) continue;
      ranges.add((fragment.offset, fragment.offset + fragment.size - 1));
      seconds += fragment.seconds;
      bytes += fragment.size;
      if (seconds * Duration.microsecondsPerSecond >=
              readAheadTime.inMicroseconds ||
          bytes >= readAheadBytes) {
        break;
      }
    }
    return ranges;
  }

  /// Reads the byte [ranges] of [file] from upstream, one after the other
  /// and each in pieces of at most [chunkSize], ahead of the player's
  /// requests for them, which are answered from memory; a request that
  /// comes while a piece is on its way waits for it. Answers the status of
  /// the first piece that failed, or `206` when none did. What failed is
  /// read again when the player asks for it.
  Future<int> _readAhead(_File file, List<(int, int)> ranges) async {
    final pieces = [
      for (final (from, to) in ranges)
        for (var at = from; at <= to; at += chunkSize)
          if (file.aheadAt(at) == null) _Ahead(at, min(at + chunkSize - 1, to)),
    ];
    file.ahead.addAll(pieces);
    _aheadFiles
      ..remove(file)
      ..add(file);
    _trimAhead();
    var status = HttpStatus.partialContent;
    for (final piece in pieces) {
      if (status == HttpStatus.partialContent && file.ahead.contains(piece)) {
        status = await _fill(file.url, piece);
      } else {
        piece.complete(null);
      }
      if (status != HttpStatus.partialContent) file.ahead.remove(piece);
    }
    return status;
  }

  /// Reads [piece] of the file at [url] from upstream. Answers the status
  /// upstream answered with, `502` when the connection failed.
  Future<int> _fill(String url, _Ahead piece) async {
    Uint8List? bytes;
    var status = HttpStatus.badGateway;
    try {
      final upstream = await _get(url, piece.start, piece.end);
      status = upstream.statusCode;
      if (status == HttpStatus.partialContent) {
        final read = BytesBuilder(copy: false);
        await upstream.forEach(read.add);
        if (read.length == piece.length) {
          bytes = read.takeBytes();
        } else {
          status = HttpStatus.badGateway;
        }
      } else {
        await upstream.drain<void>();
      }
    } on Object {
      status = HttpStatus.badGateway;
    }
    piece.complete(bytes);
    return status;
  }

  /// Forgets what was read ahead of the least recent files while there is
  /// too much of it.
  void _trimAhead() {
    int total() => _aheadFiles.fold(0, (sum, file) => sum + file.aheadBytes);
    while (_aheadFiles.length > 1 && total() > _maxAheadBytes) {
      final oldest = _aheadFiles.first;
      _aheadFiles.remove(oldest);
      oldest.ahead.clear();
    }
  }

  /// An HLS playlist of the fragments listed in [index], a `sidx` box that
  /// ends right before the byte [anchor] of [file]. Null when [index] is
  /// not such a list, or one of further lists.
  static String? mediaPlaylist(
    Uint8List index, {
    required int anchor,
    required int initLength,
    required String file,
  }) {
    final fragments = fragmentsOf(index, anchor: anchor);
    if (fragments == null) return null;
    return _playlistText(fragments, initLength: initLength, file: file);
  }

  /// The fragments listed in [index], a `sidx` box that ends right before
  /// the byte [anchor] of its file: where each starts in the file, how many
  /// bytes it has and how many seconds it lasts. Null when [index] is not
  /// such a list, or one of further lists.
  static List<ChunkedFragment>? fragmentsOf(
    Uint8List index, {
    required int anchor,
  }) {
    final data = ByteData.sublistView(index);
    if (data.lengthInBytes < 32) return null;
    if (String.fromCharCodes(index, 4, 8) != 'sidx') return null;
    final version = data.getUint8(8);
    final timescale = data.getUint32(16);
    if (timescale == 0) return null;
    // Earliest time and first offset: 32 bits each in version 0, else 64.
    final int firstOffset;
    int at;
    if (version == 0) {
      firstOffset = data.getUint32(24);
      at = 28;
    } else {
      if (data.lengthInBytes < 40) return null;
      firstOffset = data.getUint64(28);
      at = 36;
    }
    final count = data.getUint16(at + 2);
    at += 4;
    if (count == 0 || data.lengthInBytes < at + count * 12) return null;

    final fragments = <ChunkedFragment>[];
    var offset = anchor + firstOffset;
    for (var i = 0; i < count; i++, at += 12) {
      final reference = data.getUint32(at);
      // The top bit: this entry points to another list, not to a fragment.
      if (reference & 0x80000000 != 0) return null;
      final size = reference & 0x7fffffff;
      fragments.add((
        offset: offset,
        size: size,
        seconds: data.getUint32(at + 4) / timescale,
      ));
      offset += size;
    }
    return fragments;
  }

  static String _playlistText(
    List<ChunkedFragment> fragments, {
    required int initLength,
    required String file,
  }) {
    var longest = 0.0;
    for (final fragment in fragments) {
      if (fragment.seconds > longest) longest = fragment.seconds;
    }
    return [
      '#EXTM3U',
      '#EXT-X-VERSION:7',
      '#EXT-X-TARGETDURATION:${longest.ceil()}',
      '#EXT-X-MEDIA-SEQUENCE:0',
      '#EXT-X-PLAYLIST-TYPE:VOD',
      '#EXT-X-INDEPENDENT-SEGMENTS',
      '#EXT-X-MAP:URI="$file",BYTERANGE="$initLength@0"',
      for (final fragment in fragments) ...[
        '#EXTINF:${fragment.seconds.toStringAsFixed(5)},',
        '#EXT-X-BYTERANGE:${fragment.size}@${fragment.offset}',
        file,
      ],
      '#EXT-X-ENDLIST',
      '',
    ].join('\n');
  }

  Future<void> _serveFile(HttpRequest request, _File file) async {
    final response = request.response;
    final url = file.url;
    final total = file.length ??= await _length(url);
    if (total == null) {
      response.statusCode = HttpStatus.badGateway;
      await response.close();
      return;
    }

    final range = _parseRange(request.headers.value(HttpHeaders.rangeHeader));
    final start = range?.$1 ?? 0;
    final end = (range?.$2 ?? total - 1).clamp(start, total - 1);
    if (start >= total) {
      response
        ..statusCode = HttpStatus.requestedRangeNotSatisfiable
        ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      await response.close();
      return;
    }

    void describe() {
      response
        ..statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent
        ..contentLength = end - start + 1
        ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..headers.contentType = _mime(url);
      if (range != null) {
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$total',
        );
      }
    }

    if (request.method == 'HEAD') {
      describe();
      await response.close();
      return;
    }

    // Known to be refused: upstream is not asked again and again.
    final refused = file.refused;
    if (refused != null && end >= refused.$1) {
      _refused(file, refused.$1, refused.$2);
      await Future<void>.delayed(refusalHold);
      try {
        response.statusCode = refused.$2;
        await response.close();
      } on Object {
        // Already gone.
      }
      return;
    }

    var answered = false;
    try {
      var from = start;
      while (from <= end) {
        // Read ahead: answered from memory.
        final piece = file.aheadAt(from);
        final bytes = await piece?.bytes;
        if (piece != null && bytes != null) {
          if (!answered) {
            describe();
            answered = true;
          }
          final to = min(end, piece.end);
          response.add(
            Uint8List.sublistView(
              bytes,
              from - piece.start,
              to - piece.start + 1,
            ),
          );
          from = to + 1;
          continue;
        }
        // Up to what was read ahead, if that comes sooner.
        var to = min(from + chunkSize - 1, end);
        final next = file.aheadAfter(from);
        if (next != null && next.start <= to) to = next.start - 1;
        final upstream = await _get(url, from, to);
        if (upstream.statusCode != HttpStatus.partialContent &&
            upstream.statusCode != HttpStatus.ok) {
          await upstream.drain<void>();
          final status = upstream.statusCode;
          if (_isRefusal(status)) {
            final known = file.refused;
            if (known == null || from < known.$1) file.refused = (from, status);
            _refused(file, from, status);
            await Future<void>.delayed(refusalHold);
          }
          if (!answered) {
            // Nothing was promised: the player is told what upstream said.
            response.statusCode = status;
            await response.close();
            return;
          }
          throw HttpException('upstream $status');
        }
        if (!answered) {
          describe();
          answered = true;
        }
        var taken = 0;
        await response.addStream(
          upstream.map((data) {
            taken += data.length;
            return data;
          }),
        );
        // The player drops connections all the time (a probe answered, a
        // seek, a video scrolled away). A dropped one stops taking data
        // without an error; nothing more is fetched for it.
        if (taken < to - from + 1) break;
        from = to + 1;
      }
      await response.close();
    } on Object {
      // The player closed the connection or upstream failed half-way: the
      // player reconnects with a new range when it still needs data.
      try {
        if (!answered) response.statusCode = HttpStatus.badGateway;
        await response.close();
      } on Object {
        // Already gone.
      }
    }
  }

  /// Not a failure of the server or of the connection: asking again will
  /// not help.
  static bool _isRefusal(int status) =>
      status == HttpStatus.forbidden ||
      status == HttpStatus.notFound ||
      status == HttpStatus.gone;

  /// Reports that upstream refused the bytes of [file] from [offset] on.
  void _refused(_File file, int offset, int status) {
    if (!_isRefusal(status)) return;
    onRefused?.call((
      url: file.url,
      status: status,
      until: file.timeOf(offset),
    ));
  }

  /// The size of the stream: the `clen` query parameter when present, else
  /// the total from a one-byte range request.
  Future<int?> _length(String url) async {
    final clen = int.tryParse(Uri.parse(url).queryParameters['clen'] ?? '');
    if (clen != null && clen > 0) return clen;
    try {
      final response = await _get(url, 0, 0);
      await response.drain<void>();
      final header = response.headers.value(HttpHeaders.contentRangeHeader);
      return int.tryParse(header?.split('/').last ?? '');
    } on Object {
      return null;
    }
  }

  Future<HttpClientResponse> _get(String url, int from, int to) async {
    if (upstreamDelay > Duration.zero) {
      await Future<void>.delayed(upstreamDelay);
    }
    final request = await _client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-$to');
    return request.close();
  }

  /// `bytes=a-b` / `bytes=a-` → (a, b?). The players send no suffix ranges.
  static (int, int?)? _parseRange(String? header) {
    final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(header ?? '');
    if (match == null) return null;
    return (int.parse(match.group(1)!), int.tryParse(match.group(2)!));
  }
}

/// A [ChunkProxy] that lives in an isolate of its own, so that the bytes of
/// a video never pass through the isolate that draws the interface.
class ChunkProxyHost {
  ChunkProxyHost._();

  /// The proxy every player shares.
  static final ChunkProxyHost instance = ChunkProxyHost._();

  Future<SendPort>? _port;
  final Map<int, Completer<String>> _waiting = {};
  int _nextRequest = 0;

  /// Used when the isolate cannot be started.
  ChunkProxy? _local;

  final StreamController<ChunkRefusal> _refusals = StreamController.broadcast();

  /// Every file upstream refused to hand out; see [ChunkProxy.onRefused].
  Stream<ChunkRefusal> get refusals => _refusals.stream;

  /// Stands in for the proxy being refused the file at [url].
  @visibleForTesting
  void reportRefusal(String url, int status, {Duration? until}) =>
      _refusals.add((url: url, status: status, until: until));

  /// Added before every request the proxy makes upstream, to stand in for
  /// a slow network. Set before the proxy first starts.
  @visibleForTesting
  static Duration debugUpstreamDelay = Duration.zero;

  ChunkProxy _newLocal() =>
      ChunkProxy(onRefused: _refusals.add, upstreamDelay: debugUpstreamDelay);

  /// Starts the proxy ahead of the first video that needs it. Never throws.
  Future<void> warmUp() async {
    try {
      await _ask(true, (proxy) async {
        await proxy.start();
        return '';
      });
    } on Object {
      // The first video will say what is wrong.
    }
  }

  /// The local URL that the player opens instead of [url].
  Future<String> wrap(String url) => _ask(url, (proxy) => proxy.wrap(url));

  /// Reads the beginnings of [tracks] ahead of a [playlist] with them; see
  /// [ChunkProxy.prepare]. Never throws.
  Future<void> prepare(List<ChunkedTrack> tracks) async {
    try {
      await _ask(tracks, (proxy) => proxy.prepare(tracks).then((_) => ''));
    } on Object {
      // The playlist reads them itself.
    }
  }

  /// The local URL of an HLS stream of [videos] with [audio]; see
  /// [ChunkProxy.playlist].
  Future<String> playlist({
    required List<ChunkedTrack> videos,
    required ChunkedTrack audio,
    Duration start = Duration.zero,
  }) => _ask((
    videos,
    audio,
    start.inMicroseconds,
  ), (proxy) => proxy.playlist(videos: videos, audio: audio, start: start));

  Future<String> _ask(
    Object message,
    Future<String> Function(ChunkProxy proxy) locally,
  ) async {
    final local = _local;
    if (local != null) return locally(local);
    final SendPort port;
    try {
      port = await (_port ??= _spawn());
    } on Object {
      _port = null;
      return locally(_local ??= _newLocal());
    }
    final request = _nextRequest++;
    final completer = _waiting[request] = Completer<String>();
    port.send((request, message));
    return completer.future;
  }

  Future<SendPort> _spawn() async {
    final answers = ReceivePort();
    final ready = Completer<SendPort>();
    answers.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is (String, int, int?)) {
        final (url, status, until) = message;
        _refusals.add((
          url: url,
          status: status,
          until: until == null ? null : Duration(microseconds: until),
        ));
      } else if (message is (int, String?, String?)) {
        final (request, url, error) = message;
        final completer = _waiting.remove(request);
        if (url != null) {
          completer?.complete(url);
        } else {
          completer?.completeError(StateError(error ?? 'chunk proxy failed'));
        }
      }
    });
    await Isolate.spawn(_run, (
      answers.sendPort,
      debugUpstreamDelay.inMicroseconds,
    ), debugName: 'native_player chunk proxy');
    return ready.future.timeout(const Duration(seconds: 5));
  }

  static void _run((SendPort, int) setup) {
    final (answers, delay) = setup;
    final proxy = ChunkProxy(
      onRefused: (refusal) => answers.send((
        refusal.url,
        refusal.status,
        refusal.until?.inMicroseconds,
      )),
      upstreamDelay: Duration(microseconds: delay),
    );
    final requests = ReceivePort();
    answers.send(requests.sendPort);
    requests.listen((message) async {
      if (message is! (int, Object)) return;
      final (request, what) = message;
      try {
        final url = switch (what) {
          true => await proxy.start().then((_) => ''),
          String() => await proxy.wrap(what),
          List<ChunkedTrack> tracks =>
            await proxy.prepare(tracks).then((_) => ''),
          (List<ChunkedTrack> videos, ChunkedTrack audio, int start) =>
            await proxy.playlist(
              videos: videos,
              audio: audio,
              start: Duration(microseconds: start),
            ),
          _ => throw ArgumentError.value(what),
        };
        answers.send((request, url, null));
      } on Object catch (error) {
        answers.send((request, null, '$error'));
      }
    });
  }
}

/// What a local URL stands for.
sealed class _Entry {}

/// A file upstream, served in ranges.
class _File extends _Entry {
  _File(this.url);

  final String url;
  int? length;

  /// The fragments the file is cut into, once its playlist was made.
  List<ChunkedFragment>? fragments;

  /// From which byte on upstream refuses to hand the file out, and with
  /// which status.
  (int, int)? refused;

  /// Pieces read ahead of the player, or on their way.
  final List<_Ahead> ahead = [];

  int get aheadBytes => ahead.fold(0, (sum, piece) => sum + piece.length);

  /// The piece read ahead with the byte at [offset].
  _Ahead? aheadAt(int offset) {
    for (final piece in ahead) {
      if (piece.start <= offset && offset <= piece.end) return piece;
    }
    return null;
  }

  /// The first piece read ahead that starts after [offset].
  _Ahead? aheadAfter(int offset) {
    _Ahead? first;
    for (final piece in ahead) {
      if (piece.start > offset &&
          (first == null || piece.start < first.start)) {
        first = piece;
      }
    }
    return first;
  }

  /// The time at which the fragment with the byte at [offset] starts. Null
  /// when the fragments are not known.
  Duration? timeOf(int offset) {
    final fragments = this.fragments;
    if (fragments == null) return null;
    var seconds = 0.0;
    for (final fragment in fragments) {
      if (offset < fragment.offset + fragment.size) break;
      seconds += fragment.seconds;
    }
    return Duration(microseconds: (seconds * 1e6).round());
  }
}

/// Bytes from [start] to [end] of a file, read ahead of the player.
class _Ahead {
  _Ahead(this.start, this.end);

  final int start;
  final int end;
  final Completer<Uint8List?> _read = Completer();

  int get length => end - start + 1;

  /// The bytes, or null when they could not be read.
  Future<Uint8List?> get bytes => _read.future;

  void complete(Uint8List? bytes) => _read.complete(bytes);
}

/// The playlist of one file's fragments, made when first asked for.
class _Media extends _Entry {
  _Media(this.track, this.file, {this.readFrom});

  final ChunkedTrack track;

  /// The entry the fragments are read from.
  final int file;

  /// Where the fragments are read ahead from, once they are known; null
  /// for none.
  final Duration? readFrom;
  Future<String?>? text;
}

/// The playlist that lists the videos and the sound.
class _Master extends _Entry {
  _Master(this.text);

  final String text;
}
